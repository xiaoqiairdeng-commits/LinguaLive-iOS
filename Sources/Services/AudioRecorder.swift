import Foundation
import AVFoundation
import UIKit

struct RecorderConfig {
    var vadThreshold: Float
    var silenceMs: Double
    var maxChunkSec: Double
}

enum RecorderError: LocalizedError {
    case permissionDenied
    case invalidInputFormat
    case engineFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "麦克风权限未开启，请在 iPhone 设置 → LinguaLive 中允许使用麦克风。"
        case .invalidInputFormat:
            return "未检测到可用麦克风输入，请检查设备或耳机连接。"
        case .engineFailed(let msg):
            return "录音启动失败：\(msg)"
        }
    }
}

final class SmartAudioRecorder {
    var onChunk: ((String, String, Double) -> Void)? // (base64, mimeType, durationSec)
    var onLevel: ((Float, Bool, Double) -> Void)?
    var onStateChange: ((String) -> Void)?
    var onError: ((String) -> Void)?

    // 24kHz preserves Russian high-frequency sibilants (ш/щ/ж/ц/ч/с/з) clearly
    // while 48kbps AAC keeps 5 seconds of audio at only ~30KB!
    private let targetSampleRate: Double = 24000.0
    private let maxPreRollSamples: Int = Int(24000.0 * 0.35)
    private let processQueue = DispatchQueue(label: "com.personal.lingualive.audio.vad")

    private var engine: AVAudioEngine?
    private var interruptionObserver: NSObjectProtocol?

    // All properties below are accessed exclusively on processQueue
    private var config = RecorderConfig(vadThreshold: 0.018, silenceMs: 450, maxChunkSec: 5.0)
    private var running = false
    private var paused = false
    private var preRoll: [[Float]] = []
    private var preRollSamples = 0
    private var speechChunks: [[Float]] = []
    private var speechSamples = 0
    private var speechPeakRms: Float = 0
    private var voicedFrames = 0
    private var isSpeaking = false
    private var onsetFrames = 0
    private var silenceStartTs: TimeInterval = 0
    private var lastUiLevelTs: TimeInterval = 0
    private var noiseFloor: Float = 0.006

    deinit {
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func updateConfig(_ newConfig: RecorderConfig) {
        processQueue.async {
            self.config = newConfig
        }
    }

    func start() async throws {
        let granted = await requestMicPermission()
        guard granted else {
            throw RecorderError.permissionDenied
        }

        cleanupEngineOnly()

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP]
            )
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            throw RecorderError.engineFailed(error.localizedDescription)
        }

        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw RecorderError.invalidInputFormat
        }

        processQueue.sync {
            self.resetBuffersLocked()
            self.preRoll.removeAll()
            self.preRollSamples = 0
            self.noiseFloor = 0.006
            self.running = true
            self.paused = false
        }

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
            guard let self = self,
                  let channelData = buffer.floatChannelData else { return }
            let frameLength = Int(buffer.frameLength)
            guard frameLength > 0 else { return }
            let samples = Array(UnsafeBufferPointer(start: channelData[0], count: frameLength))
            let rate = buffer.format.sampleRate
            self.processQueue.async {
                self.processAudioLocked(samples, inputRate: rate)
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            processQueue.sync { self.running = false }
            throw RecorderError.engineFailed(error.localizedDescription)
        }

        self.engine = audioEngine
        observeInterruptions()

        await MainActor.run {
            UIApplication.shared.isIdleTimerDisabled = true
            self.onStateChange?("listening")
        }
    }

    func setPaused(_ isPaused: Bool) {
        processQueue.async {
            self.paused = isPaused
            if isPaused {
                self.resetBuffersLocked()
            }
        }
    }

    func flushNow(keepTailOverlap: Bool = false) {
        processQueue.async {
            self.flushLocked(keepTailOverlap: keepTailOverlap)
        }
    }

    private func cleanupEngineOnly() {
        processQueue.sync {
            self.running = false
            self.paused = false
            self.resetBuffersLocked()
            self.preRoll.removeAll()
            self.preRollSamples = 0
        }
        if let engine = engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
            interruptionObserver = nil
        }
    }

    func stop() {
        processQueue.sync {
            if self.running && Double(self.speechSamples) / self.targetSampleRate >= 0.4 {
                self.flushLocked(keepTailOverlap: false)
            }
            self.running = false
            self.paused = false
            self.resetBuffersLocked()
            self.preRoll.removeAll()
            self.preRollSamples = 0
        }

        if let engine = engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }

        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
            interruptionObserver = nil
        }

        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = false
            self.onStateChange?("idle")
        }
    }

    private func requestMicPermission() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await withCheckedContinuation { continuation in
                session.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        @unknown default:
            return false
        }
    }

    private func observeInterruptions() {
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self = self,
                  let info = notification.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

            if type == .began {
                self.setPaused(true)
            } else if type == .ended {
                let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                if options.contains(.shouldResume) {
                    try? AVAudioSession.sharedInstance().setActive(true)
                    try? self.engine?.start()
                    self.setPaused(false)
                }
            }
        }
    }

    private func processAudioLocked(_ rawSamples: [Float], inputRate: Double) {
        guard running, !paused else { return }

        let resampled = resample(rawSamples, inputRate: inputRate, targetRate: targetSampleRate)
        guard !resampled.isEmpty else { return }

        var sumSquares: Float = 0
        var zeroCrossings = 0
        var prev = resampled[0]
        for i in 0..<resampled.count {
            let s = resampled[i]
            sumSquares += s * s
            if (prev >= 0 && s < 0) || (prev < 0 && s >= 0) {
                zeroCrossings += 1
            }
            prev = s
        }
        let rms = sqrt(sumSquares / Float(resampled.count))
        let zcr = Float(zeroCrossings) / Float(max(1, resampled.count - 1))

        let cfg = self.config
        let effectiveThreshold = max(cfg.vadThreshold, noiseFloor * 2.1)
        let now = ProcessInfo.processInfo.systemUptime

        // Human speech (vowels + Russian/English sibilants) sits within zcr 0.008...0.48;
        // pure low-frequency rumble or sharp metallic clicks fall outside or lack duration.
        let looksLikeSpeech = rms >= effectiveThreshold && zcr >= 0.008 && zcr <= 0.48

        let speechSecNow = Double(speechSamples) / targetSampleRate
        let speakingFlag = isSpeaking
        if now - lastUiLevelTs >= 0.075 {
            lastUiLevelTs = now
            DispatchQueue.main.async { [weak self] in
                self?.onLevel?(rms, speakingFlag, speechSecNow)
            }
        }

        if looksLikeSpeech {
            onsetFrames += 1
            if !isSpeaking {
                pushPreRollLocked(resampled)
                if onsetFrames >= 2 {
                    isSpeaking = true
                    silenceStartTs = 0
                    for chunk in preRoll {
                        speechChunks.append(chunk)
                        speechSamples += chunk.count
                    }
                    preRoll.removeAll()
                    preRollSamples = 0
                    speechPeakRms = rms
                    voicedFrames = 2
                    DispatchQueue.main.async { [weak self] in
                        self?.onStateChange?("speaking")
                    }
                }
            } else {
                speechChunks.append(resampled)
                speechSamples += resampled.count
                voicedFrames += 1
                if rms > speechPeakRms { speechPeakRms = rms }
                silenceStartTs = 0
            }
        } else {
            onsetFrames = 0
            if isSpeaking {
                speechChunks.append(resampled)
                speechSamples += resampled.count
                if silenceStartTs == 0 {
                    silenceStartTs = now
                }
                let currentSec = Double(speechSamples) / targetSampleRate
                let silenceElapsedMs = (now - silenceStartTs) * 1000.0
                let neededSilenceMs = currentSec >= max(2.8, cfg.maxChunkSec - 1.5) ? 140.0 : cfg.silenceMs
                if silenceElapsedMs >= neededSilenceMs {
                    flushLocked(keepTailOverlap: false)
                }
            } else {
                noiseFloor = noiseFloor * 0.94 + rms * 0.06
                pushPreRollLocked(resampled)
            }
        }

        if isSpeaking && (Double(speechSamples) / targetSampleRate) >= (cfg.maxChunkSec + 0.8) {
            flushLocked(keepTailOverlap: true)
        }
    }

    private func pushPreRollLocked(_ chunk: [Float]) {
        preRoll.append(chunk)
        preRollSamples += chunk.count
        while preRollSamples > maxPreRollSamples && preRoll.count > 1 {
            let dropped = preRoll.removeFirst()
            preRollSamples -= dropped.count
        }
    }

    private func resetBuffersLocked() {
        speechChunks.removeAll()
        speechSamples = 0
        speechPeakRms = 0
        voicedFrames = 0
        isSpeaking = false
        onsetFrames = 0
        silenceStartTs = 0
    }

    private func flushLocked(keepTailOverlap: Bool) {
        guard !speechChunks.isEmpty else { return }

        let durationSec = Double(speechSamples) / targetSampleRate
        let peakRms = speechPeakRms
        let voiced = voicedFrames
        let chunks = speechChunks
        let totalLen = speechSamples

        let tailChunks: [[Float]] = keepTailOverlap ? Array(chunks.suffix(3)) : []
        resetBuffersLocked()
        for tc in tailChunks {
            pushPreRollLocked(tc)
        }

        // Ignore ultra-short clicks, keyboard taps, or quiet noise bursts
        if durationSec < 0.38 || peakRms < 0.009 || voiced < 3 {
            if running {
                DispatchQueue.main.async { [weak self] in
                    self?.onStateChange?("listening")
                }
            }
            return
        }

        var merged = [Float]()
        merged.reserveCapacity(totalLen)
        for c in chunks {
            merged.append(contentsOf: c)
        }

        let encoded = encodeCompressedAudioBase64(merged, sampleRate: targetSampleRate)
        let stillRunning = running
        DispatchQueue.main.async { [weak self] in
            if stillRunning {
                self?.onStateChange?("listening")
            }
            self?.onChunk?(encoded.base64, encoded.mimeType, durationSec)
        }
    }

    private func resample(_ samples: [Float], inputRate: Double, targetRate: Double) -> [Float] {
        if abs(inputRate - targetRate) < 1.0 {
            return samples
        }
        let ratio = inputRate / targetRate
        let outCount = max(1, Int((Double(samples.count) / ratio).rounded()))
        var out = [Float](repeating: 0, count: outCount)

        if inputRate > targetRate {
            var srcOffset = 0
            for i in 0..<outCount {
                let nextOffset = min(samples.count, Int((Double(i + 1) * ratio).rounded()))
                if nextOffset > srcOffset {
                    var accum: Float = 0
                    for j in srcOffset..<nextOffset {
                        accum += samples[j]
                    }
                    out[i] = accum / Float(nextOffset - srcOffset)
                } else if srcOffset < samples.count {
                    out[i] = samples[srcOffset]
                }
                srcOffset = nextOffset
            }
        } else {
            for i in 0..<outCount {
                let pos = Double(i) * ratio
                let idx = Int(pos)
                let frac = Float(pos - Double(idx))
                if idx + 1 < samples.count {
                    out[i] = samples[idx] * (1 - frac) + samples[idx + 1] * frac
                } else if idx < samples.count {
                    out[i] = samples[idx]
                }
            }
        }
        return out
    }

    private func normalizeSpeech(_ samples: [Float]) -> [Float] {
        var peak: Float = 0
        for s in samples {
            let a = abs(s)
            if a > peak { peak = a }
        }
        if peak < 0.008 || peak >= 0.72 {
            return samples
        }
        let gain = min(6.5, 0.76 / peak)
        return samples.map { max(-1.0, min(1.0, $0 * gain)) }
    }

    private func encodeCompressedAudioBase64(_ samples: [Float], sampleRate: Double) -> (base64: String, mimeType: String) {
        let normalized = normalizeSpeech(samples)
        if let aac = encodeAACBase64(normalized, sampleRate: sampleRate) {
            return (aac, "audio/mp4")
        }
        return (encodeWavBase64(normalized, sampleRate: Int(sampleRate)), "audio/wav")
    }

    private func encodeAACBase64(_ normalized: [Float], sampleRate: Double) -> String? {
        guard let pcmFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ) else { return nil }

        let frameCount = AVAudioFrameCount(normalized.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: frameCount),
              let channelPtr = buffer.floatChannelData?[0] else { return nil }

        buffer.frameLength = frameCount
        for i in 0..<normalized.count {
            channelPtr[i] = normalized[i]
        }

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ll_\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        // 48kbps @ 24kHz AAC-LC: crystal-clear Russian consonants & small (~30KB / 5s)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 48000
        ]

        do {
            do {
                let audioFile = try AVAudioFile(
                    forWriting: tmpURL,
                    settings: settings,
                    commonFormat: .pcmFormatFloat32,
                    interleaved: false
                )
                try audioFile.write(from: buffer)
            }
            let data = try Data(contentsOf: tmpURL)
            guard data.count > 128 else { return nil }
            return data.base64EncodedString()
        } catch {
            return nil
        }
    }

    private func encodeWavBase64(_ normalized: [Float], sampleRate: Int) -> String {
        let numSamples = normalized.count
        let dataBytes = UInt32(numSamples * 2)
        let riffSize = UInt32(36) + dataBytes

        var data = Data(capacity: 44 + Int(dataBytes))
        data.append(contentsOf: "RIFF".utf8)
        appendLE(riffSize, to: &data)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(UInt32(sampleRate), to: &data)
        appendLE(UInt32(sampleRate * 2), to: &data)
        appendLE(UInt16(2), to: &data)
        appendLE(UInt16(16), to: &data)
        data.append(contentsOf: "data".utf8)
        appendLE(dataBytes, to: &data)

        for sample in normalized {
            let clamped = max(-1.0, min(1.0, sample))
            let intVal = clamped < 0 ? Int16(clamped * 32768.0) : Int16(clamped * 32767.0)
            appendLE(intVal, to: &data)
        }
        return data.base64EncodedString()
    }

    private func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { buffer in
            data.append(contentsOf: buffer)
        }
    }
}
