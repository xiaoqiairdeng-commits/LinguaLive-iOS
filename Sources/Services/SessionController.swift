import Foundation
import SwiftUI
import UIKit

@MainActor
final class SessionController: ObservableObject {
    let store: AppStore
    let localEngine = LocalTranslationEngine()

    // Listen view state — default `.ru` means: ZH -> RU, RU/EN -> ZH
    @Published var listenTargetMode: TargetMode = .ru
    @Published var listenAutoSpeak: Bool = false
    @Published var listenItems: [TranslationItem] = []

    // Converse view state
    @Published var converseForeignLang: ForeignLang = .ru
    @Published var converseAutoFollowed: Bool = false
    @Published var converseSplitMode: Bool = false
    @Published var converseAutoSpeak: Bool = true
    @Published var converseItems: [TranslationItem] = []

    // Text view state
    @Published var textInput: String = ""
    @Published var textTargetMode: TargetMode = .ru
    @Published var textDetailed: Bool = false
    @Published var textTranslating: Bool = false
    @Published var lastTextResult: TranslationItem?

    // Local engine listening language
    @Published var localListenLang: LocalListenLang = .ru

    // Per-card refinement tracking
    @Published var refiningItemId: String? = nil

    // Recording & live feedback state
    @Published var activeMode: String? = nil // "listen" | "converse"
    @Published var isSpeakingDetected: Bool = false
    @Published var audioLevel: Float = 0
    @Published var speechSeconds: Double = 0
    @Published var statusText: String = ""
    @Published var toastMessage: String? = nil

    private let cloudRecorder = SmartAudioRecorder()
    private let localSpeech = LocalSpeechRecognizer()
    private let tts = TTSManager()
    private var toastTask: Task<Void, Never>?
    private var activeLocalDraftId: String? = nil

    init(store: AppStore) {
        self.store = store
        self.converseForeignLang = store.settings.defaultForeign
        self.listenTargetMode = store.settings.defaultForeign == .en ? .en : .ru
        self.textTargetMode = self.listenTargetMode
        self.localListenLang = store.settings.defaultForeign == .en ? .en : .ru

        syncRecorderConfig()
        setupCloudRecorderCallbacks()
        setupLocalSpeechCallbacks()

        tts.onSpeakingStateChanged = { [weak self] speaking in
            Task { @MainActor [weak self] in
                guard let self = self, self.activeMode != nil else { return }
                if self.isLocalMode {
                    self.localSpeech.setPaused(speaking)
                } else {
                    self.cloudRecorder.setPaused(speaking)
                }
                if speaking {
                    self.statusText = "正在语音播报..."
                } else {
                    self.statusText = self.idleListeningStatus(for: self.activeMode ?? "listen")
                }
            }
        }
    }

    var isLocalMode: Bool {
        store.settings.engineMode == .local
    }

    var isRecordingListen: Bool { activeMode == "listen" }
    var isRecordingConverse: Bool { activeMode == "converse" }

    func setEngineMode(_ mode: EngineMode) {
        guard store.settings.engineMode != mode else { return }
        if activeMode != nil {
            stopRecording()
        }
        if mode == .local && !LocalTranslationEngine.isSupportedOnDevice {
            showToast("本地离线翻译包需要 iOS 18 及以上系统", seconds: 3.0)
            return
        }
        store.settings.engineMode = mode
        store.save()
        impactHaptic(.light)
        showToast(mode == .local ? "已切至本地极速模式 · 离线秒译" : "已切至云端 AI 模式 · 全自动混说")
    }

    func setLocalListenLang(_ lang: LocalListenLang) {
        localListenLang = lang
        if activeMode != nil && isLocalMode {
            activeLocalDraftId = nil
            localSpeech.switchLanguage(lang)
            statusText = idleListeningStatus(for: activeMode ?? "listen")
        }
    }

    func cycleLocalListenLang() {
        let all: [LocalListenLang] = [.ru, .en, .zh]
        let idx = all.firstIndex(of: localListenLang) ?? 0
        setLocalListenLang(all[(idx + 1) % all.count])
    }

    func syncRecorderConfig() {
        let s = store.settings
        cloudRecorder.updateConfig(
            RecorderConfig(
                vadThreshold: Float(s.vadThreshold),
                silenceMs: s.silenceMs,
                maxChunkSec: s.maxChunkSec
            )
        )
        localSpeech.updateSilenceMs(s.silenceMs)
    }

    func showToast(_ message: String, seconds: Double = 2.4) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled {
                toastMessage = nil
            }
        }
    }

    func toggleRecording(for mode: String) {
        if activeMode == mode {
            stopRecording()
            return
        }
        Task {
            await startRecording(for: mode)
        }
    }

    /// Face-to-face dual button helper for Local mode: tap either "听俄/英" or "我说中文".
    func toggleLocalConverseSide(_ lang: LocalListenLang) {
        if activeMode == "converse" && isLocalMode {
            if localListenLang == lang {
                stopRecording()
            } else {
                impactHaptic(.light)
                setLocalListenLang(lang)
            }
            return
        }
        localListenLang = lang
        Task {
            await startRecording(for: "converse")
        }
    }

    func startRecording(for mode: String) async {
        if activeMode != nil {
            stopRecording()
        }

        syncRecorderConfig()

        if isLocalMode {
            guard LocalTranslationEngine.isSupportedOnDevice else {
                showToast("本地离线翻译需要 iOS 18+，请切回云端模式", seconds: 3.2)
                return
            }
            activeMode = mode
            activeLocalDraftId = nil
            statusText = "正在开启本地极速收音..."
            impactHaptic(.medium)
            do {
                try await localSpeech.start(lang: localListenLang)
            } catch {
                activeMode = nil
                statusText = ""
                showToast(error.localizedDescription, seconds: 3.6)
            }
            return
        }

        // Cloud Gemini audio mode
        let profile = store.activeProfile
        let resolvedKey = store.effectiveApiKey(for: profile)
        if resolvedKey.isEmpty {
            showToast("请先在「设置」页填入 API Key，或切至本地极速模式", seconds: 3.2)
            return
        }
        if !profile.supportsAudio {
            showToast("当前模型仅支持文本，请顶部切换为 Gemini 原生音频模型", seconds: 3.5)
            return
        }

        TranslationAPI.prewarmConnection(profile: profile)
        activeMode = mode
        statusText = "正在开启麦克风..."
        impactHaptic(.medium)

        do {
            try await cloudRecorder.start()
        } catch {
            activeMode = nil
            statusText = ""
            showToast(error.localizedDescription, seconds: 3.6)
        }
    }

    func stopRecording() {
        tts.stopAll()
        if isLocalMode {
            localSpeech.stop()
        } else {
            cloudRecorder.stop()
        }
        if activeMode != nil {
            impactHaptic(.light)
        }
        activeLocalDraftId = nil
        activeMode = nil
        statusText = ""
        audioLevel = 0
        speechSeconds = 0
        isSpeakingDetected = false
    }

    func forceFlushCurrentSpeech() {
        guard activeMode != nil else { return }
        impactHaptic(.light)
        if isLocalMode {
            localSpeech.flushNow()
        } else {
            cloudRecorder.flushNow(keepTailOverlap: false)
        }
    }

    func speak(text: String, lang: String) {
        tts.speakImmediately(text: text, lang: lang, speed: store.settings.ttsSpeed)
    }

    func clearCurrentTab(_ tab: AppTab) {
        switch tab {
        case .listen:
            listenItems.removeAll()
            activeLocalDraftId = nil
            showToast("已清空听译记录")
        case .converse:
            converseItems.removeAll()
            activeLocalDraftId = nil
            showToast("已清空对话记录")
        case .text:
            textInput = ""
            lastTextResult = nil
        case .settings:
            break
        }
    }

    func exportText(for tab: AppTab) -> String? {
        let list = tab == .converse ? converseItems : listenItems
        let valid = list.filter { !$0.pending && !$0.sourceText.isEmpty }
        guard !valid.isEmpty else { return nil }
        return valid.map { item in
            "[\(item.sourceLang) -> \(item.primaryTarget)]\n\(item.sourceText)\n\(item.primaryTranslation)"
        }.joined(separator: "\n\n")
    }

    func refineItem(_ item: TranslationItem, mode: String) async {
        guard refiningItemId == nil else { return }
        let profile = store.activeProfile
        let resolvedKey = store.effectiveApiKey(for: profile)
        guard !resolvedKey.isEmpty else {
            showToast("精修需要云端模型，请先在「设置」填入 Google API Key", seconds: 3.2)
            return
        }

        refiningItemId = item.id
        defer { refiningItemId = nil }

        let list = mode == "converse" ? converseItems : listenItems
        let idx = list.firstIndex(where: { $0.id == item.id }) ?? list.count
        let priorContext = Array(list.prefix(idx).filter { !$0.pending }.suffix(3))

        let started = Date()
        do {
            let res = try await TranslationAPI.refineSubtitle(
                profile: profile,
                resolvedApiKey: resolvedKey,
                settings: store.settings,
                item: item,
                context: priorContext
            )
            let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))
            var updated = item
            updated.elapsedSec = elapsed
            if !res.primaryTranslation.isEmpty {
                updated.primaryTranslation = res.primaryTranslation
            }
            if !res.primaryTarget.isEmpty {
                updated.primaryTarget = res.primaryTarget
            }
            if let s = res.ruStress, !s.isEmpty { updated.ruStress = s }
            if let n = res.notes, !n.isEmpty { updated.notes = n }
            if let ex = res.examples, !ex.isEmpty { updated.examples = ex }
            replaceItem(updated, mode: mode)
            store.addHistory(updated)
            showToast("云端精修完成 · \(elapsed)s")
        } catch {
            showToast(TranslationAPI.friendlyError(error), seconds: 3.4)
        }
    }

    func translateInputText() async {
        let trimmed = textInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast("请先输入需要翻译的内容")
            return
        }

        // Fast pure offline local path when in Local mode and Detailed mode is off
        if isLocalMode && !textDetailed {
            textTranslating = true
            let started = Date()
            defer { textTranslating = false }

            let srcCode = LocalTranslationEngine.detectLanguageCode(for: trimmed)
            do {
                let primaryTarget = resolveLocalTarget(sourceLang: srcCode, mode: "text", targetMode: textTargetMode)
                var zhOut: String?
                var ruOut: String?
                var enOut: String?

                let primaryTranslation: String
                if textTargetMode == .trilingual {
                    zhOut = srcCode == "ZH" ? trimmed : (try await localEngine.translate(text: trimmed, from: srcCode, to: "ZH"))
                    ruOut = srcCode == "RU" ? trimmed : (try await localEngine.translate(text: trimmed, from: srcCode, to: "RU"))
                    enOut = srcCode == "EN" ? trimmed : (try await localEngine.translate(text: trimmed, from: srcCode, to: "EN"))
                    if primaryTarget == "ZH" {
                        primaryTranslation = zhOut ?? trimmed
                    } else if primaryTarget == "RU" {
                        primaryTranslation = ruOut ?? trimmed
                    } else {
                        primaryTranslation = enOut ?? trimmed
                    }
                } else {
                    primaryTranslation = try await localEngine.translate(text: trimmed, from: srcCode, to: primaryTarget)
                }

                let elapsed = String(format: "%.2f", Date().timeIntervalSince(started))
                let item = TranslationItem(
                    id: "ltxt_\(UUID().uuidString.prefix(8))",
                    createdAt: Date(),
                    mode: "text",
                    pending: false,
                    elapsedSec: elapsed,
                    sourceLang: srcCode,
                    sourceText: trimmed,
                    primaryTarget: primaryTarget,
                    primaryTranslation: primaryTranslation,
                    zh: zhOut,
                    ru: ruOut,
                    en: enOut,
                    ruStress: nil,
                    notes: nil,
                    examples: nil
                )
                lastTextResult = item
                store.addHistory(item)
            } catch {
                showToast(error.localizedDescription, seconds: 3.6)
            }
            return
        }

        // Cloud AI path (also used when Detailed Russian grammar/stress mode is enabled)
        let profile = store.activeProfile
        let resolvedKey = store.effectiveApiKey(for: profile)
        if resolvedKey.isEmpty {
            showToast("请先在「设置」页填入 API Key，或关闭精翻使用本地模式", seconds: 3.2)
            return
        }

        textTranslating = true
        let started = Date()
        defer { textTranslating = false }

        do {
            let res = try await TranslationAPI.translate(
                profile: profile,
                resolvedApiKey: resolvedKey,
                settings: store.settings,
                mode: "text",
                targetMode: textTargetMode,
                lastForeignLang: store.settings.defaultForeign,
                detailed: textDetailed,
                audioBase64: nil,
                text: trimmed,
                context: []
            )
            let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))
            if res.empty {
                showToast("未识别到可翻译内容")
                return
            }
            let item = TranslationItem(
                id: "txt_\(UUID().uuidString.prefix(8))",
                createdAt: Date(),
                mode: "text",
                pending: false,
                elapsedSec: elapsed,
                sourceLang: res.sourceLang,
                sourceText: res.sourceText.isEmpty ? trimmed : res.sourceText,
                primaryTarget: res.primaryTarget,
                primaryTranslation: res.primaryTranslation,
                zh: res.zh,
                ru: res.ru,
                en: res.en,
                ruStress: res.ruStress,
                notes: res.notes,
                examples: res.examples
            )
            lastTextResult = item
            store.addHistory(item)
        } catch {
            showToast(TranslationAPI.friendlyError(error), seconds: 3.8)
        }
    }

    // MARK: - Setup Callbacks

    private func idleListeningStatus(for mode: String) -> String {
        if isLocalMode {
            return "本地极速 · 正在\(localListenLang.shortBadge)..."
        }
        return mode == "listen"
            ? "正在聆听 · 中 / 俄 / 英"
            : "双向监听中，直接说话即可..."
    }

    private func setupCloudRecorderCallbacks() {
        cloudRecorder.onLevel = { [weak self] rms, speaking, sec in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isLocalMode else { return }
                self.audioLevel = rms
                self.isSpeakingDetected = speaking
                self.speechSeconds = sec
                if speaking {
                    self.statusText = self.activeMode == "listen"
                        ? "检测到说话，实时收音中..."
                        : "正在收音，停顿后自动翻译..."
                }
            }
        }

        cloudRecorder.onStateChange = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isLocalMode else { return }
                switch state {
                case "listening":
                    self.isSpeakingDetected = false
                    self.statusText = self.idleListeningStatus(for: self.activeMode ?? "listen")
                case "speaking":
                    self.isSpeakingDetected = true
                    self.statusText = "检测到人声..."
                case "idle":
                    self.isSpeakingDetected = false
                    self.audioLevel = 0
                    self.speechSeconds = 0
                default:
                    break
                }
            }
        }

        cloudRecorder.onChunk = { [weak self] base64, mimeType, _ in
            Task { @MainActor [weak self] in
                guard let self = self, let mode = self.activeMode, !self.isLocalMode else { return }
                await self.handleCloudAudioChunk(mode: mode, audioBase64: base64, audioMimeType: mimeType)
            }
        }
    }

    private func setupLocalSpeechCallbacks() {
        localSpeech.onLevel = { [weak self] rms, speaking, sec in
            guard let self = self, self.isLocalMode else { return }
            self.audioLevel = rms
            self.isSpeakingDetected = speaking
            self.speechSeconds = sec
        }

        localSpeech.onStateChange = { [weak self] state in
            guard let self = self, self.isLocalMode else { return }
            switch state {
            case "listening":
                self.isSpeakingDetected = false
                self.statusText = self.idleListeningStatus(for: self.activeMode ?? "listen")
            case "speaking":
                self.isSpeakingDetected = true
                self.statusText = "本地识别中 · \(self.localListenLang.shortBadge)..."
            case "idle":
                self.isSpeakingDetected = false
                self.audioLevel = 0
                self.speechSeconds = 0
            default:
                break
            }
        }

        localSpeech.onError = { [weak self] msg in
            guard let self = self else { return }
            self.showToast(msg, seconds: 3.6)
            self.stopRecording()
        }

        localSpeech.onInterim = { [weak self] partialText, spokenLang in
            guard let self = self, let mode = self.activeMode, self.isLocalMode else { return }
            self.updateLocalInterimCard(mode: mode, text: partialText, spokenLang: spokenLang)
        }

        localSpeech.onFinalSentence = { [weak self] finalText, spokenLang in
            guard let self = self, let mode = self.activeMode, self.isLocalMode else { return }
            let draftId = self.activeLocalDraftId
            self.activeLocalDraftId = nil
            Task { @MainActor [weak self] in
                await self?.handleLocalFinalSentence(mode: mode, existingId: draftId, text: finalText, spokenLang: spokenLang)
            }
        }
    }

    // MARK: - Local Offline Translation Pipeline

    private func resolveLocalTarget(sourceLang: String, mode: String, targetMode: TargetMode) -> String {
        let src = sourceLang.uppercased()
        if src == "RU" || src == "EN" {
            return "ZH"
        }
        // Source is Chinese -> translate into chosen target language
        if mode == "converse" {
            return converseForeignLang.rawValue
        }
        switch targetMode {
        case .ru: return "RU"
        case .en: return "EN"
        case .zh: return "ZH"
        case .trilingual, .auto: return store.settings.defaultForeign.rawValue
        }
    }

    private func updateLocalInterimCard(mode: String, text: String, spokenLang: LocalListenLang) {
        let srcCode = spokenLang.rawValue
        let targetCode = resolveLocalTarget(sourceLang: srcCode, mode: mode, targetMode: listenTargetMode)

        if let existingId = activeLocalDraftId {
            if mode == "listen", let idx = listenItems.firstIndex(where: { $0.id == existingId }) {
                listenItems[idx].sourceLang = srcCode
                listenItems[idx].primaryTarget = targetCode
                listenItems[idx].sourceText = text
                return
            }
            if mode == "converse", let idx = converseItems.firstIndex(where: { $0.id == existingId }) {
                converseItems[idx].sourceLang = srcCode
                converseItems[idx].primaryTarget = targetCode
                converseItems[idx].sourceText = text
                return
            }
        }

        let newId = "loc_\(UUID().uuidString.prefix(8))"
        activeLocalDraftId = newId
        var item = TranslationItem.placeholder(id: newId, mode: mode, fallbackText: text)
        item.sourceLang = srcCode
        item.primaryTarget = targetCode
        if mode == "listen" {
            listenItems.append(item)
        } else {
            converseItems.append(item)
        }
    }

    private func handleLocalFinalSentence(mode: String, existingId: String?, text: String, spokenLang: LocalListenLang) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            if let existingId = existingId { removeItem(id: existingId, mode: mode) }
            return
        }

        let itemId = existingId ?? "loc_\(UUID().uuidString.prefix(8))"
        let srcCode = spokenLang.rawValue
        let targetModeForView = mode == "listen" ? listenTargetMode : .auto
        let targetCode = resolveLocalTarget(sourceLang: srcCode, mode: mode, targetMode: targetModeForView)

        if existingId == nil {
            var item = TranslationItem.placeholder(id: itemId, mode: mode, fallbackText: trimmed)
            item.sourceLang = srcCode
            item.primaryTarget = targetCode
            if mode == "listen" { listenItems.append(item) } else { converseItems.append(item) }
        }

        let started = Date()
        do {
            var zhOut: String?
            var ruOut: String?
            var enOut: String?
            let translated: String

            if mode == "listen" && listenTargetMode == .trilingual {
                zhOut = srcCode == "ZH" ? trimmed : (try await localEngine.translate(text: trimmed, from: srcCode, to: "ZH"))
                ruOut = srcCode == "RU" ? trimmed : (try await localEngine.translate(text: trimmed, from: srcCode, to: "RU"))
                enOut = srcCode == "EN" ? trimmed : (try await localEngine.translate(text: trimmed, from: srcCode, to: "EN"))
                translated = targetCode == "ZH" ? (zhOut ?? trimmed) : (targetCode == "RU" ? (ruOut ?? trimmed) : (enOut ?? trimmed))
            } else {
                translated = try await localEngine.translate(text: trimmed, from: srcCode, to: targetCode)
            }

            let elapsed = String(format: "%.2f", Date().timeIntervalSince(started))
            let entry = TranslationItem(
                id: itemId,
                createdAt: Date(),
                mode: mode,
                pending: false,
                elapsedSec: elapsed,
                sourceLang: srcCode,
                sourceText: trimmed,
                primaryTarget: targetCode,
                primaryTranslation: translated,
                zh: zhOut,
                ru: ruOut,
                en: enOut,
                ruStress: nil,
                notes: nil,
                examples: nil
            )

            replaceItem(entry, mode: mode)
            store.addHistory(entry)

            if mode == "converse" && converseAutoSpeak && !translated.isEmpty {
                tts.enqueue(text: translated, lang: targetCode, speed: store.settings.ttsSpeed)
            } else if mode == "listen" && listenAutoSpeak && !translated.isEmpty {
                tts.enqueue(text: translated, lang: targetCode, speed: store.settings.ttsSpeed)
            }
        } catch {
            removeItem(id: itemId, mode: mode)
            showToast(error.localizedDescription, seconds: 3.6)
        }
    }

    // MARK: - Cloud Gemini Audio Pipeline

    private func handleCloudAudioChunk(mode: String, audioBase64: String, audioMimeType: String) async {
        let placeholderId = "p_\(UUID().uuidString.prefix(8))"
        let placeholder = TranslationItem.placeholder(id: placeholderId, mode: mode, fallbackText: nil)

        if mode == "listen" {
            listenItems.append(placeholder)
        } else {
            converseItems.append(placeholder)
        }

        let currentList = mode == "listen" ? listenItems : converseItems
        let context = currentList.filter { !$0.pending && !$0.sourceText.isEmpty }.suffix(3)

        let profile = store.activeProfile
        let resolvedKey = store.effectiveApiKey(for: profile)

        let started = Date()
        do {
            let res = try await TranslationAPI.translate(
                profile: profile,
                resolvedApiKey: resolvedKey,
                settings: store.settings,
                mode: mode,
                targetMode: mode == "listen" ? listenTargetMode : .auto,
                lastForeignLang: converseForeignLang,
                detailed: false,
                audioBase64: audioBase64,
                audioMimeType: audioMimeType,
                text: nil,
                context: Array(context),
                onPartial: { [weak self] partial in
                    Task { @MainActor [weak self] in
                        self?.applyPartial(partial, id: placeholderId, mode: mode)
                    }
                }
            )
            let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))

            if res.empty || (res.sourceText.isEmpty && res.primaryTranslation.isEmpty) {
                removeItem(id: placeholderId, mode: mode)
                return
            }

            let entry = TranslationItem(
                id: placeholderId,
                createdAt: Date(),
                mode: mode,
                pending: false,
                elapsedSec: elapsed,
                sourceLang: res.sourceLang,
                sourceText: res.sourceText,
                primaryTarget: res.primaryTarget,
                primaryTranslation: res.primaryTranslation,
                zh: res.zh,
                ru: res.ru,
                en: res.en,
                ruStress: res.ruStress,
                notes: res.notes,
                examples: res.examples
            )

            replaceItem(entry, mode: mode)
            store.addHistory(entry)

            if mode == "converse" {
                if entry.sourceLang == "RU" {
                    converseForeignLang = .ru
                    converseAutoFollowed = true
                } else if entry.sourceLang == "EN" {
                    converseForeignLang = .en
                    converseAutoFollowed = true
                }
                if converseAutoSpeak && !entry.primaryTranslation.isEmpty {
                    tts.enqueue(text: entry.primaryTranslation, lang: entry.primaryTarget, speed: store.settings.ttsSpeed)
                }
            } else if mode == "listen" {
                if listenAutoSpeak && !entry.primaryTranslation.isEmpty {
                    tts.enqueue(text: entry.primaryTranslation, lang: entry.primaryTarget, speed: store.settings.ttsSpeed)
                }
            }
        } catch {
            removeItem(id: placeholderId, mode: mode)
            showToast(TranslationAPI.friendlyError(error), seconds: 3.6)
        }
    }

    private func applyPartial(_ partial: PartialTranslation, id: String, mode: String) {
        if mode == "listen" {
            guard let idx = listenItems.firstIndex(where: { $0.id == id && $0.pending }) else { return }
            if let sl = partial.sourceLang { listenItems[idx].sourceLang = sl.uppercased() }
            if let s = partial.sourceText { listenItems[idx].sourceText = s }
            if let tl = partial.primaryTarget { listenItems[idx].primaryTarget = tl.uppercased() }
            if let t = partial.primaryTranslation { listenItems[idx].primaryTranslation = t }
        } else {
            guard let idx = converseItems.firstIndex(where: { $0.id == id && $0.pending }) else { return }
            if let sl = partial.sourceLang { converseItems[idx].sourceLang = sl.uppercased() }
            if let s = partial.sourceText { converseItems[idx].sourceText = s }
            if let tl = partial.primaryTarget { converseItems[idx].primaryTarget = tl.uppercased() }
            if let t = partial.primaryTranslation { converseItems[idx].primaryTranslation = t }
        }
    }

    private func replaceItem(_ item: TranslationItem, mode: String) {
        if mode == "listen" {
            if let idx = listenItems.firstIndex(where: { $0.id == item.id }) {
                listenItems[idx] = item
            }
        } else {
            if let idx = converseItems.firstIndex(where: { $0.id == item.id }) {
                converseItems[idx] = item
            }
        }
    }

    private func removeItem(id: String, mode: String) {
        if mode == "listen" {
            listenItems.removeAll { $0.id == id }
        } else {
            converseItems.removeAll { $0.id == id }
        }
    }

    private func impactHaptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        let gen = UIImpactFeedbackGenerator(style: style)
        gen.impactOccurred()
    }
}
