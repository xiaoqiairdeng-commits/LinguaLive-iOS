import Foundation
import Speech
import AVFoundation
import UIKit

enum LocalSpeechError: LocalizedError {
    case micPermissionDenied
    case speechPermissionDenied
    case recognizerUnavailable(String)
    case engineStartFailed(String)

    var errorDescription: String? {
        switch self {
        case .micPermissionDenied:
            return "麦克风权限未开启，请在 iPhone 设置 → LinguaLive 中允许使用麦克风。"
        case .speechPermissionDenied:
            return "语音识别权限未开启，请在 iPhone 设置 → LinguaLive 中允许「语音识别」。"
        case .recognizerUnavailable(let lang):
            return "当前设备暂不支持 \(lang) 语音识别，请在 iPhone 设置 → 通用 → 键盘中开启「启用听写」。"
        case .engineStartFailed(let msg):
            return "本地收音启动失败：\(msg)"
        }
    }
}

/// On-device low-latency speech recognizer using Apple's Speech framework.
/// Prefers on-device offline models whenever downloaded on iPhone for near-zero latency.
@MainActor
final class LocalSpeechRecognizer {
    var onInterim: ((String, LocalListenLang) -> Void)?
    var onFinalSentence: ((String, LocalListenLang) -> Void)?
    var onLevel: ((Float, Bool, Double) -> Void)?
    var onStateChange: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private var engine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var currentLang: LocalListenLang = .ru
    private var silenceFinalizeMs: Double = 850

    private var isRunning = false
    private var isPaused = false
    private var lastTranscript = ""
    private var speechStartTs: Date?
    private var silenceTimer: Timer?
    private var restartTimer: Timer?
    private var lastUiLevelTs: TimeInterval = 0
    private var generation = 0

    func updateSilenceMs(_ ms: Double) {
        // Give SFSpeechRecognizer a comfortable breath window (min 650ms) so words finish cleanly
        silenceFinalizeMs = max(650, ms + 320)
    }

    func start(lang: LocalListenLang) async throws {
        let micOk = await requestMicPermission()
        guard micOk else { throw LocalSpeechError.micPermissionDenied }

        let speechOk = await requestSpeechPermission()
        guard speechOk else { throw LocalSpeechError.speechPermissionDenied }

        stopInternal(notifyIdle: false)

        currentLang = lang
        isRunning = true
        isPaused = false

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP]
            )
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            isRunning = false
            throw LocalSpeechError.engineStartFailed(error.localizedDescription)
        }

        UIApplication.shared.isIdleTimerDisabled = true
        try startRecognitionCycle()
        onStateChange?("listening")
    }

    func switchLanguage(_ newLang: LocalListenLang) {
        guard newLang != currentLang else { return }
        if !lastTranscript.isEmpty {
            commitCurrentSentence(restartAfter: false)
        }
        currentLang = newLang
        if isRunning && !isPaused {
            tearDownCycleOnly()
            do {
                try startRecognitionCycle()
                onStateChange?("listening")
            } catch {
                onError?(error.localizedDescription)
            }
        }
    }

    func setPaused(_ paused: Bool) {
        guard isRunning, isPaused != paused else { return }
        isPaused = paused
        if paused {
            tearDownCycleOnly()
        } else {
            do {
                try startRecognitionCycle()
                onStateChange?("listening")
            } catch {
                onError?(error.localizedDescription)
            }
        }
    }

    func flushNow() {
        guard isRunning else { return }
        commitCurrentSentence(restartAfter: true)
    }

    func stop() {
        if isRunning && !lastTranscript.isEmpty {
            commitCurrentSentence(restartAfter: false)
        }
        stopInternal(notifyIdle: true)
    }

    private func stopInternal(notifyIdle: Bool) {
        isRunning = false
        isPaused = false
        tearDownCycleOnly()
        UIApplication.shared.isIdleTimerDisabled = false
        if notifyIdle {
            onStateChange?("idle")
        }
    }

    private func tearDownCycleOnly() {
        generation += 1
        silenceTimer?.invalidate()
        silenceTimer = nil
        restartTimer?.invalidate()
        restartTimer = nil
        lastTranscript = ""
        speechStartTs = nil

        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil

        if let engine = engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
    }

    private func startRecognitionCycle() throws {
        guard isRunning, !isPaused else { return }

        tearDownCycleOnly()
        let activeGen = generation
        let lang = currentLang

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: lang.localeIdentifier)),
              recognizer.isAvailable else {
            throw LocalSpeechError.recognizerUnavailable(lang.shortBadge)
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if #available(iOS 16.0, *) {
            request.addsPunctuation = true
        }
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw LocalSpeechError.engineStartFailed("未检测到可用麦克风输入")
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, weak request] buffer, _ in
            request?.append(buffer)
            guard let channelData = buffer.floatChannelData else { return }
            let count = Int(buffer.frameLength)
            guard count > 0 else { return }
            let ptr = channelData[0]
            var sum: Float = 0
            let step = max(1, count / 128)
            var samplesChecked = 0
            var i = 0
            while i < count {
                let s = ptr[i]
                sum += s * s
                samplesChecked += 1
                i += step
            }
            let rms = sqrt(sum / Float(max(1, samplesChecked)))
            let now = ProcessInfo.processInfo.systemUptime
            Task { @MainActor [weak self] in
                guard let self = self, self.isRunning, !self.isPaused else { return }
                if now - self.lastUiLevelTs >= 0.08 {
                    self.lastUiLevelTs = now
                    let elapsed = self.speechStartTs.map { Date().timeIntervalSince($0) } ?? 0
                    self.onLevel?(rms, !self.lastTranscript.isEmpty, elapsed)
                }
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw LocalSpeechError.engineStartFailed(error.localizedDescription)
        }

        self.engine = audioEngine
        self.recognitionRequest = request

        self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self = self, self.generation == activeGen, self.isRunning, !self.isPaused else { return }

                if let result = result {
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        if self.speechStartTs == nil {
                            self.speechStartTs = Date()
                            self.onStateChange?("speaking")
                        }
                        self.lastTranscript = text
                        self.onInterim?(text, lang)
                        self.scheduleSilenceFinalize(forGeneration: activeGen)
                    }

                    if result.isFinal {
                        self.commitCurrentSentence(restartAfter: true)
                        return
                    }
                }

                if let error = error {
                    // Normal cancellation or silence timeout: flush any buffered words and quietly cycle
                    let nsErr = error as NSError
                    let hasBuffered = !self.lastTranscript.isEmpty
                    if hasBuffered {
                        self.commitCurrentSentence(restartAfter: true)
                    } else if nsErr.code == 1110 || nsErr.code == 216 || nsErr.code == 203 || nsErr.code == 301 {
                        self.scheduleRestart(delay: 0.25)
                    } else {
                        // Retry once automatically unless permission/availability failed permanently
                        self.scheduleRestart(delay: 0.45)
                    }
                }
            }
        }
    }

    private func scheduleSilenceFinalize(forGeneration gen: Int) {
        silenceTimer?.invalidate()
        let interval = silenceFinalizeMs / 1000.0
        silenceTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.generation == gen, self.isRunning, !self.isPaused else { return }
                self.commitCurrentSentence(restartAfter: true)
            }
        }
    }

    private func commitCurrentSentence(restartAfter: Bool) {
        silenceTimer?.invalidate()
        silenceTimer = nil
        let text = lastTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let lang = currentLang
        lastTranscript = ""
        speechStartTs = nil

        if !text.isEmpty {
            onFinalSentence?(text, lang)
        }

        if restartAfter && isRunning && !isPaused {
            tearDownCycleOnly()
            onStateChange?("listening")
            scheduleRestart(delay: 0.14)
        }
    }

    private func scheduleRestart(delay: Double) {
        restartTimer?.invalidate()
        restartTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRunning, !self.isPaused else { return }
                do {
                    try self.startRecognitionCycle()
                } catch {
                    self.onError?(error.localizedDescription)
                }
            }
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
            return await withCheckedContinuation { cont in
                session.requestRecordPermission { ok in cont.resume(returning: ok) }
            }
        @unknown default:
            return false
        }
    }

    private func requestSpeechPermission() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { status in
                    cont.resume(returning: status == .authorized)
                }
            }
        @unknown default:
            return false
        }
    }
}
