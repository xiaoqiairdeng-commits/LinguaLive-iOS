import Foundation
import AVFoundation

final class TTSManager: NSObject, AVSpeechSynthesizerDelegate {
    private struct UtteranceJob {
        let text: String
        let lang: String
        let speed: Double
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var queue: [UtteranceJob] = []
    private var activeSpeaking = false
    private var resumeWorkItem: DispatchWorkItem?

    var onSpeakingStateChanged: ((Bool) -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func enqueue(text: String, lang: String, speed: Double) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        DispatchQueue.main.async {
            self.resumeWorkItem?.cancel()
            self.queue.append(UtteranceJob(text: trimmed, lang: lang, speed: speed))
            if !self.activeSpeaking {
                self.playNextOnMain()
            }
        }
    }

    func speakImmediately(text: String, lang: String, speed: Double) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        DispatchQueue.main.async {
            self.resumeWorkItem?.cancel()
            self.queue.removeAll()
            if self.synthesizer.isSpeaking {
                self.synthesizer.stopSpeaking(at: .immediate)
            }
            self.activeSpeaking = false
            self.queue.append(UtteranceJob(text: trimmed, lang: lang, speed: speed))
            self.playNextOnMain()
        }
    }

    func stopAll() {
        DispatchQueue.main.async {
            self.resumeWorkItem?.cancel()
            self.queue.removeAll()
            if self.synthesizer.isSpeaking {
                self.synthesizer.stopSpeaking(at: .immediate)
            }
            if self.activeSpeaking {
                self.activeSpeaking = false
                self.onSpeakingStateChanged?(false)
            }
        }
    }

    private func playNextOnMain() {
        guard !queue.isEmpty else {
            // Brief cooldown prevents speaker tail echo from re-triggering microphone
            let work = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                if self.queue.isEmpty && !self.synthesizer.isSpeaking {
                    self.activeSpeaking = false
                    self.onSpeakingStateChanged?(false)
                }
            }
            resumeWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
            return
        }

        let job = queue.removeFirst()
        if !activeSpeaking {
            activeSpeaking = true
            onSpeakingStateChanged?(true)
        }

        let bcp47 = mapLangCode(job.lang)
        let utterance = AVSpeechUtterance(string: job.text)
        utterance.voice = bestVoice(for: bcp47)

        let baseRate = Float(AVSpeechUtteranceDefaultSpeechRate)
        let scaled = baseRate * Float(job.speed)
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, scaled))
        utterance.volume = 1.0

        synthesizer.speak(utterance)
    }

    private func mapLangCode(_ code: String) -> String {
        switch code.uppercased() {
        case "ZH": return "zh-CN"
        case "RU": return "ru-RU"
        case "EN": return "en-US"
        default: return "zh-CN"
        }
    }

    private func bestVoice(for bcp47: String) -> AVSpeechSynthesisVoice? {
        let prefix = String(bcp47.prefix(2)).lowercased()
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix(prefix)
        }
        if let premium = candidates.first(where: { $0.language == bcp47 && $0.quality == .enhanced }) {
            return premium
        }
        if let exact = candidates.first(where: { $0.language == bcp47 }) {
            return exact
        }
        return candidates.first ?? AVSpeechSynthesisVoice(language: bcp47)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.playNextOnMain()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            if self.queue.isEmpty && !synthesizer.isSpeaking {
                self.activeSpeaking = false
                self.onSpeakingStateChanged?(false)
            }
        }
    }
}
