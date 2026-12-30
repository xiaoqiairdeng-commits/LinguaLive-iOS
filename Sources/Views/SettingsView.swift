import SwiftUI
import PhotosUI
import UIKit

private struct EditingProfileTarget: Identifiable {
    let id = UUID()
    let profile: ModelProfile
    let isNew: Bool
}

struct SettingsView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var session: SessionController

    @State private var editingTarget: EditingProfileTarget?
    @State private var testingProfileId: String?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var recordTab: Int = 0 // 0 = favorites, 1 = history

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                LocalPacksCardView(store: store, session: session, localEngine: session.localEngine)
                modelsSection
                smartRecognitionSection
                backgroundSection
                audioAndSpeechSection
                localRecordsSection
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .task {
            await session.localEngine.refreshPackStatuses()
        }
        .sheet(item: $editingTarget) { target in
            ProfileEditorSheet(
                draft: target.profile,
                isNew: target.isNew,
                canDelete: store.profiles.count > 1,
                sharedGeminiKey: store.effectiveApiKey(for: target.profile),
                onSave: { updated in
                    store.upsertProfile(updated)
                    session.showToast("已保存 \(updated.name)")
                },
                onDelete: target.isNew ? nil : {
                    store.deleteProfile(target.profile.id)
                    session.showToast("已删除方案")
                }
            )
        }
        .onChange(of: selectedPhotoItem) { newItem in
            guard let newItem = newItem else { return }
            Task { @MainActor in
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    let ok = store.saveCustomBackground(data: data)
                    session.showToast(ok ? "已更换聊天背景" : "图片加载失败")
                }
                selectedPhotoItem = nil
            }
        }
    }

    // MARK: - Models Section

    private var modelsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("模型与 API 配置")
                    .font(.headline)
                    .foregroundColor(Theme.textPrimary)
                Spacer()
                Button {
                    let newProfile = ModelProfile(
                        id: "custom_\(UUID().uuidString.prefix(6))",
                        name: "自定义 Gemini",
                        provider: .gemini,
                        model: "gemini-3.5-flash-lite",
                        baseUrl: "",
                        apiKey: "",
                        thinkingLevel: .off,
                        supportsAudio: true
                    )
                    editingTarget = EditingProfileTarget(profile: newProfile, isNew: true)
                } label: {
                    Label("新增", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Theme.accentCyan)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.accentCyan.opacity(0.14)))
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 10) {
                ForEach(store.profiles) { profile in
                    profileRow(profile)
                }
            }
        }
        .padding(14)
        .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 18)
    }

    private func profileRow(_ profile: ModelProfile) -> some View {
        let isActive = profile.id == store.activeProfileId
        let ownHasKey = !profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let effectiveHasKey = !store.effectiveApiKey(for: profile).isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    store.selectProfile(profile.id)
                    session.showToast("已切换至 \(profile.name)")
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(isActive ? Theme.accent : Theme.textMuted)
                            .font(.body)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(profile.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(Theme.textPrimary)

                                Text(profile.supportsAudio ? "原生音频" : "仅文本")
                                    .font(.caption2)
                                    .foregroundColor(profile.supportsAudio ? Theme.accentCyan : Theme.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.chipBg))
                            }

                            Text("\(profile.provider.title) · \(profile.model)")
                                .font(.caption2)
                                .foregroundColor(Theme.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                Text(ownHasKey ? "API Key 已配置" : (effectiveHasKey ? "已自动共享 Gemini Key" : "未填 API Key"))
                    .font(.caption2)
                    .foregroundColor(effectiveHasKey ? Theme.success : Theme.danger)

                Spacer()

                Button {
                    testProfile(profile)
                } label: {
                    if testingProfileId == profile.id {
                        ProgressView()
                            .scaleEffect(0.75)
                            .tint(Theme.accentCyan)
                    } else {
                        Text("测速")
                            .font(.caption.weight(.medium))
                            .foregroundColor(Theme.accentCyan)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Theme.accentCyan.opacity(0.12)))
                .buttonStyle(.plain)
                .disabled(testingProfileId != nil)

                Button {
                    editingTarget = EditingProfileTarget(profile: profile, isNew: false)
                } label: {
                    Text("配置")
                        .font(.caption.weight(.medium))
                        .foregroundColor(Theme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.chipBg))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isActive ? Theme.accent.opacity(0.12) : Theme.chipBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isActive ? Theme.accent.opacity(0.55) : Theme.border, lineWidth: 1)
        )
    }

    private func testProfile(_ profile: ModelProfile) {
        testingProfileId = profile.id
        let key = store.effectiveApiKey(for: profile)
        Task { @MainActor in
            let res = await TranslationAPI.testConnection(profile: profile, resolvedApiKey: key)
            testingProfileId = nil
            if res.ok {
                session.showToast("\(profile.name) 连通 · \(res.latencyMs)ms", seconds: 3.0)
            } else {
                session.showToast(res.error ?? "连接失败", seconds: 3.6)
            }
        }
    }

    // MARK: - Smart Recognition & Auto-Fallback Section

    private var smartRecognitionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("智能识别与稳定性")
                .font(.headline)
                .foregroundColor(Theme.textPrimary)

            HStack {
                Text("翻译场景")
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { store.settings.scenario },
                    set: { store.settings.scenario = $0; store.save() }
                )) {
                    ForEach(TranslationScenario.allCases) { sc in
                        Text(sc.title).tag(sc)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("专属术语词表")
                    .font(.caption.weight(.medium))
                    .foregroundColor(Theme.textSecondary)
                TextField("填写常用专业词、人名或俄语专有名词，逗号分隔", text: Binding(
                    get: { store.settings.glossary },
                    set: { store.settings.glossary = $0; store.save() }
                ))
                .font(.subheadline)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.chipBg))
            }

            Toggle(isOn: Binding(
                get: { store.settings.autoFallback },
                set: { store.settings.autoFallback = $0; store.save() }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("繁忙自动切换备用模型")
                        .font(.subheadline)
                        .foregroundColor(Theme.textPrimary)
                    Text("遇 503 或限流时自动切至稳定模型无感重试")
                        .font(.caption2)
                        .foregroundColor(Theme.textMuted)
                }
            }
            .tint(Theme.accent)
        }
        .padding(14)
        .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 18)
    }

    // MARK: - Background Section

    private var backgroundSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("聊天背景")
                    .font(.headline)
                    .foregroundColor(Theme.textPrimary)
                Spacer()
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Label("从相册选图", systemImage: "photo.on.rectangle.angled")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Theme.accentCyan)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.accentCyan.opacity(0.14)))
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(ChatBackgroundType.allCases) { bg in
                        if bg != .custom || store.customBackgroundImage != nil {
                            bgSwatchButton(bg)
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            if store.customBackgroundImage != nil {
                Button(role: .destructive) {
                    store.removeCustomBackground()
                    session.showToast("已移除自定义照片")
                } label: {
                    Text("移除相册背景照片")
                        .font(.caption)
                        .foregroundColor(Theme.danger)
                }
                .buttonStyle(.plain)
            }

            if store.hasCustomBackground {
                VStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("背景压暗")
                                .font(.caption)
                                .foregroundColor(Theme.textSecondary)
                            Spacer()
                            Text("\(Int(store.settings.bgDim * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(Theme.textPrimary)
                        }
                        Slider(value: Binding(
                            get: { store.settings.bgDim },
                            set: { store.settings.bgDim = $0; store.save() }
                        ), in: 0.15...0.85)
                        .tint(Theme.accent)
                    }

                    if store.settings.bgType == .custom {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("照片模糊度")
                                    .font(.caption)
                                    .foregroundColor(Theme.textSecondary)
                                Spacer()
                                Text("\(Int(store.settings.bgBlur))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(Theme.textPrimary)
                            }
                            Slider(value: Binding(
                                get: { store.settings.bgBlur },
                                set: { store.settings.bgBlur = $0; store.save() }
                            ), in: 0...16)
                            .tint(Theme.accentCyan)
                        }
                    }
                }
            }
        }
        .padding(14)
        .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 18)
    }

    private func bgSwatchButton(_ bg: ChatBackgroundType) -> some View {
        let selected = store.settings.bgType == bg
        return Button {
            store.settings.bgType = bg
            store.save()
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    swatchPreview(bg)
                        .frame(width: 54, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(selected ? Theme.accentCyan : Theme.border, lineWidth: selected ? 2 : 1)
                        )
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(bg == .white ? Theme.accent : Theme.accentCyan)
                            .background(Circle().fill(bg == .white ? Color.white : Color.black.opacity(0.5)))
                    }
                }
                Text(bg.title)
                    .font(.caption2)
                    .foregroundColor(selected ? Theme.textPrimary : Theme.textSecondary)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func swatchPreview(_ bg: ChatBackgroundType) -> some View {
        switch bg {
        case .none:
            Color(hex: 0x0B0D12)
        case .white:
            LinearGradient(colors: [Color(hex: 0xFFFFFF), Color(hex: 0xEEF2F8)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .aurora:
            LinearGradient(colors: [Color(hex: 0x131A3A), Color(hex: 0x1F184A), Color(hex: 0x0B2B3C)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .sunset:
            LinearGradient(colors: [Color(hex: 0x2B1628), Color(hex: 0x3E1E2B), Color(hex: 0x1C1726)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .forest:
            LinearGradient(colors: [Color(hex: 0x0D2421), Color(hex: 0x112B2B), Color(hex: 0x0B151A)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .rose:
            LinearGradient(colors: [Color(hex: 0x2A1424), Color(hex: 0x1E1436), Color(hex: 0x0F1221)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .custom:
            if let img = store.customBackgroundImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.gray.opacity(0.3)
            }
        }
    }

    // MARK: - Audio & Speech Section

    private var audioAndSpeechSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("收音与播报参数")
                .font(.headline)
                .foregroundColor(Theme.textPrimary)

            HStack {
                Text("中文默认译为")
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { store.settings.defaultForeign },
                    set: {
                        store.settings.defaultForeign = $0
                        session.converseForeignLang = $0
                        store.save()
                    }
                )) {
                    ForEach(ForeignLang.allCases) { lang in
                        Text(lang.title).tag(lang)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
            }

            sliderRow(
                title: "停顿断句时长",
                valueText: "\(Int(store.settings.silenceMs)) ms",
                value: Binding(
                    get: { store.settings.silenceMs },
                    set: { store.settings.silenceMs = $0; store.save(); session.syncRecorderConfig() }
                ),
                range: 250...1500,
                step: 50
            )

            sliderRow(
                title: "单段最长时长",
                valueText: "\(Int(store.settings.maxChunkSec)) 秒",
                value: Binding(
                    get: { store.settings.maxChunkSec },
                    set: { store.settings.maxChunkSec = $0; store.save(); session.syncRecorderConfig() }
                ),
                range: 3...14,
                step: 1
            )

            sliderRow(
                title: "拾音门限 · 数值越小越灵敏",
                valueText: String(format: "%.3f", store.settings.vadThreshold),
                value: Binding(
                    get: { store.settings.vadThreshold },
                    set: { store.settings.vadThreshold = $0; store.save(); session.syncRecorderConfig() }
                ),
                range: 0.008...0.045,
                step: 0.002
            )

            sliderRow(
                title: "朗读语速",
                valueText: String(format: "%.1fx", store.settings.ttsSpeed),
                value: Binding(
                    get: { store.settings.ttsSpeed },
                    set: { store.settings.ttsSpeed = $0; store.save() }
                ),
                range: 0.7...1.4,
                step: 0.1
            )
        }
        .padding(14)
        .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 18)
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(Theme.textPrimary)
            }
            Slider(value: value, in: range, step: step)
                .tint(Theme.accent)
        }
    }

    // MARK: - Local Records Section

    private var localRecordsSection: some View {
        let list = recordTab == 0 ? store.favorites : store.history

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("本地记录")
                    .font(.headline)
                    .foregroundColor(Theme.textPrimary)
                Spacer()
                if !list.isEmpty {
                    Button {
                        if recordTab == 0 {
                            store.clearFavorites()
                            session.showToast("已清空收藏")
                        } else {
                            store.clearHistory()
                            session.showToast("已清空历史")
                        }
                    } label: {
                        Text("清空")
                            .font(.caption)
                            .foregroundColor(Theme.danger)
                    }
                    .buttonStyle(.plain)
                }
            }

            Picker("", selection: $recordTab) {
                Text("收藏 \(store.favorites.count)").tag(0)
                Text("历史 \(store.history.count)").tag(1)
            }
            .pickerStyle(.segmented)

            if list.isEmpty {
                Text(recordTab == 0 ? "暂无收藏的句子" : "暂无本地翻译历史")
                    .font(.caption)
                    .foregroundColor(Theme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(list.prefix(40)) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.sourceText)
                                .font(.caption)
                                .foregroundColor(Theme.textSecondary)
                                .lineLimit(2)
                            Text(item.primaryTranslation)
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(Theme.textPrimary)
                                .lineLimit(3)
                            HStack(spacing: 14) {
                                Button {
                                    session.speak(text: item.primaryTranslation, lang: item.primaryTarget)
                                } label: {
                                    Image(systemName: "speaker.wave.2")
                                        .font(.caption)
                                        .foregroundColor(Theme.textSecondary)
                                }
                                Button {
                                    UIPasteboard.general.string = "\(item.sourceText)\n\(item.primaryTranslation)"
                                    session.showToast("已复制")
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.caption)
                                        .foregroundColor(Theme.textSecondary)
                                }
                                Spacer()
                                Button {
                                    _ = store.toggleFavorite(item)
                                } label: {
                                    let fav = store.isFavorite(item)
                                    Image(systemName: fav ? "star.fill" : "star")
                                        .font(.caption)
                                        .foregroundColor(fav ? .yellow : Theme.textMuted)
                                }
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                        }
                        .padding(11)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Theme.chipBg)
                        )
                    }
                }
            }
        }
        .padding(14)
        .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 18)
    }
}

// MARK: - Observed Local Packs Card

private struct LocalPacksCardView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var session: SessionController
    @ObservedObject var localEngine: LocalTranslationEngine
    @State private var downloadingKey: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("双引擎与本地语言包")
                    .font(.headline)
                    .foregroundColor(Theme.textPrimary)
                Spacer()
                Button {
                    Task { @MainActor in
                        await localEngine.refreshPackStatuses()
                        session.showToast("已刷新离线语言包状态")
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Theme.accentCyan)
                        .padding(6)
                        .background(Circle().fill(Theme.chipBg))
                }
                .buttonStyle(.plain)
            }

            HStack {
                Text("默认引擎")
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { store.settings.engineMode },
                    set: { session.setEngineMode($0) }
                )) {
                    ForEach(EngineMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            packRow(
                title: "俄语 ↔ 中文 离线包",
                status: localEngine.ruZhStatus,
                key: "RU",
                from: "RU",
                to: "ZH"
            )

            packRow(
                title: "英语 ↔ 中文 离线包",
                status: localEngine.enZhStatus,
                key: "EN",
                from: "EN",
                to: "ZH"
            )

            Text("本地极速模式直接调用 iPhone 官方离线语言包，断网免 VPN 约 0.2 秒出字幕；云端 AI 模式支持中俄英全自动混说与专业术语识别。")
                .font(.caption2)
                .foregroundColor(Theme.textMuted)
                .lineSpacing(2)
        }
        .padding(14)
        .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 18)
    }

    private func packRow(title: String, status: LocalPackStatus, key: String, from: String, to: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(Theme.textPrimary)
                Text(status == .installed ? "离线可用 · 无需网络" : status.label)
                    .font(.caption2)
                    .foregroundColor(status == .installed ? Theme.success : Theme.textSecondary)
            }

            Spacer()

            if status == .installed {
                Label("已就绪", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Theme.success)
            } else if status == .unsupported {
                Text("需 iOS 18+")
                    .font(.caption2)
                    .foregroundColor(Theme.textMuted)
            } else {
                Button {
                    downloadingKey = key
                    Task { @MainActor in
                        do {
                            try await localEngine.downloadLanguagePack(from: from, to: to)
                            session.showToast("已请求下载 \(title)")
                        } catch {
                            session.showToast(error.localizedDescription, seconds: 3.4)
                        }
                        downloadingKey = nil
                    }
                } label: {
                    if downloadingKey == key {
                        ProgressView().scaleEffect(0.75).tint(.white)
                    } else {
                        Text("下载语言包")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Theme.accent))
                .buttonStyle(.plain)
                .disabled(downloadingKey != nil)
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.chipBg))
    }
}
