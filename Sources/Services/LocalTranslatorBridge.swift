import Foundation
import SwiftUI
import NaturalLanguage
#if canImport(Translation)
import Translation
#endif

enum LocalPackStatus: String {
    case unknown
    case installed
    case notDownloaded
    case unsupported

    var label: String {
        switch self {
        case .unknown: return "检测中"
        case .installed: return "已下载"
        case .notDownloaded: return "未下载"
        case .unsupported: return "需 iOS 18+"
        }
    }
}

enum LocalTranslateError: LocalizedError {
    case requiresIOS18
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .requiresIOS18:
            return "本地离线语言包需要 iOS 18 及以上系统，请切回云端 AI 模式。"
        case .failed(let msg):
            return "本地翻译失败：\(msg)"
        }
    }
}

/// Bridges SwiftUI's iOS 18+ TranslationSession into clean async/await calls.
@MainActor
final class LocalTranslationEngine: ObservableObject {
    struct Job {
        let id: UUID
        let text: String? // nil triggers prepareTranslation() to download offline language pack
        let sourceId: String
        let targetId: String
        let continuation: CheckedContinuation<String, Error>
    }

    @Published var ruZhStatus: LocalPackStatus = .unknown
    @Published var enZhStatus: LocalPackStatus = .unknown

    @Published fileprivate var activeSourceId: String = "ru"
    @Published fileprivate var activeTargetId: String = "zh-Hans"
    @Published fileprivate var triggerToken: UUID = UUID()

    private var pendingJobs: [Job] = []
    private var batchRunning = false

    static var isSupportedOnDevice: Bool {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            return true
        }
        #endif
        return false
    }

    static func appleIdentifier(for code: String) -> String {
        switch code.uppercased() {
        case "ZH": return "zh-Hans"
        case "RU": return "ru"
        case "EN": return "en"
        default: return "zh-Hans"
        }
    }

    /// Fast zero-latency offline language detector for short & long phrases.
    static func detectLanguageCode(for text: String) -> String {
        var hasCyrillic = false
        var hasCJK = false
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x0400...0x04FF).contains(v) || (0x0500...0x052F).contains(v) {
                hasCyrillic = true
            } else if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                hasCJK = true
            }
        }
        if hasCyrillic && !hasCJK { return "RU" }
        if hasCJK && !hasCyrillic { return "ZH" }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        if let dominant = recognizer.dominantLanguage {
            switch dominant {
            case .russian: return "RU"
            case .simplifiedChinese, .traditionalChinese: return "ZH"
            case .english: return "EN"
            default: break
            }
        }
        if hasCyrillic { return "RU" }
        if hasCJK { return "ZH" }
        return "EN"
    }

    func refreshPackStatuses() async {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            let availability = LanguageAvailability()
            let zh = Locale.Language(identifier: "zh-Hans")
            let ru = Locale.Language(identifier: "ru")
            let en = Locale.Language(identifier: "en")

            let ruStatus = await availability.status(from: ru, to: zh)
            let enStatus = await availability.status(from: en, to: zh)

            ruZhStatus = mapAvailability(ruStatus)
            enZhStatus = mapAvailability(enStatus)
            return
        }
        #endif
        ruZhStatus = .unsupported
        enZhStatus = .unsupported
    }

    #if canImport(Translation)
    @available(iOS 18.0, *)
    private func mapAvailability(_ status: LanguageAvailability.Status) -> LocalPackStatus {
        switch status {
        case .installed: return .installed
        case .supported: return .notDownloaded
        case .unsupported: return .unsupported
        @unknown default: return .unknown
        }
    }
    #endif

    func translate(text: String, from sourceCode: String, to targetCode: String) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let srcId = Self.appleIdentifier(for: sourceCode)
        let tgtId = Self.appleIdentifier(for: targetCode)
        if srcId == tgtId { return trimmed }

        guard Self.isSupportedOnDevice else {
            throw LocalTranslateError.requiresIOS18
        }

        return try await enqueueJob(text: trimmed, sourceId: srcId, targetId: tgtId)
    }

    func downloadLanguagePack(from sourceCode: String, to targetCode: String) async throws {
        guard Self.isSupportedOnDevice else {
            throw LocalTranslateError.requiresIOS18
        }
        let srcId = Self.appleIdentifier(for: sourceCode)
        let tgtId = Self.appleIdentifier(for: targetCode)
        _ = try await enqueueJob(text: nil, sourceId: srcId, targetId: tgtId)
        await refreshPackStatuses()
    }

    private func enqueueJob(text: String?, sourceId: String, targetId: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let job = Job(
                id: UUID(),
                text: text,
                sourceId: sourceId,
                targetId: targetId,
                continuation: continuation
            )
            pendingJobs.append(job)
            kickNextBatchIfNeeded()
        }
    }

    private func kickNextBatchIfNeeded() {
        guard !batchRunning, let next = pendingJobs.first else { return }
        batchRunning = true
        activeSourceId = next.sourceId
        activeTargetId = next.targetId
        triggerToken = UUID()
    }

    fileprivate func takeMatchingJobs(sourceId: String, targetId: String) -> [Job] {
        var matched: [Job] = []
        var remaining: [Job] = []
        for job in pendingJobs {
            if job.sourceId == sourceId && job.targetId == targetId {
                matched.append(job)
            } else {
                remaining.append(job)
            }
        }
        pendingJobs = remaining
        return matched
    }

    fileprivate func finishBatchAndKickNext() {
        batchRunning = false
        kickNextBatchIfNeeded()
    }
}

// MARK: - SwiftUI Bridge Modifier

extension View {
    @ViewBuilder
    func attachLocalTranslationEngine(_ engine: LocalTranslationEngine) -> some View {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            self.modifier(LocalTranslationBridgeModifier(engine: engine))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if canImport(Translation)
@available(iOS 18.0, *)
private struct LocalTranslationBridgeModifier: ViewModifier {
    @ObservedObject var engine: LocalTranslationEngine
    @State private var configuration: TranslationSession.Configuration?
    @State private var currentSrcId: String = "ru"
    @State private var currentTgtId: String = "zh-Hans"

    func body(content: Content) -> some View {
        content
            .onChange(of: engine.triggerToken) { _ in
                let srcId = engine.activeSourceId
                let tgtId = engine.activeTargetId
                let pairChanged = (configuration == nil) || (currentSrcId != srcId) || (currentTgtId != tgtId)

                currentSrcId = srcId
                currentTgtId = tgtId

                if pairChanged {
                    let srcLang = Locale.Language(identifier: srcId)
                    let tgtLang = Locale.Language(identifier: tgtId)
                    configuration = TranslationSession.Configuration(source: srcLang, target: tgtLang)
                } else {
                    configuration?.invalidate()
                }
            }
            .translationTask(configuration) { session in
                let srcId = await MainActor.run { currentSrcId }
                let tgtId = await MainActor.run { currentTgtId }
                let jobs = await MainActor.run {
                    engine.takeMatchingJobs(sourceId: srcId, targetId: tgtId)
                }

                for job in jobs {
                    do {
                        if let text = job.text {
                            let response = try await session.translate(text)
                            job.continuation.resume(returning: response.targetText)
                        } else {
                            try await session.prepareTranslation()
                            job.continuation.resume(returning: "")
                        }
                    } catch {
                        job.continuation.resume(throwing: LocalTranslateError.failed(error.localizedDescription))
                    }
                }

                await MainActor.run {
                    engine.finishBatchAndKickNext()
                }
            }
    }
}
#endif
