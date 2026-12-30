import SwiftUI
import UIKit

// MARK: - Theme Palette (Adaptive Light / Dark)

enum Theme {
    private static func adaptive(light: UInt, dark: UInt, lightAlpha: CGFloat = 1.0, darkAlpha: CGFloat = 1.0) -> Color {
        Color(UIColor { trait in
            let hex = trait.userInterfaceStyle == .light ? light : dark
            let alpha = trait.userInterfaceStyle == .light ? lightAlpha : darkAlpha
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        })
    }

    static let bg = adaptive(light: 0xF5F7FB, dark: 0x0B0D12)
    static let barBg = adaptive(light: 0xFFFFFF, dark: 0x0E111A)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x141824)
    static let surfaceElevated = adaptive(light: 0xEDF1F8, dark: 0x1B2133)
    static let chipBg = adaptive(light: 0x0F172A, dark: 0xFFFFFF, lightAlpha: 0.06, darkAlpha: 0.08)
    static let border = adaptive(light: 0x0F172A, dark: 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.09)
    static let accent = adaptive(light: 0x4F67E8, dark: 0x6E85F7)
    static let accentCyan = adaptive(light: 0x0A99B8, dark: 0x38D9F5)
    static let danger = Color(hex: 0xE5485B)
    static let success = adaptive(light: 0x16A36E, dark: 0x35C98B)
    static let textPrimary = adaptive(light: 0x111827, dark: 0xF3F5FA)
    static let textSecondary = adaptive(light: 0x4B5563, dark: 0x99A3B8)
    static let textMuted = adaptive(light: 0x8A94A6, dark: 0x6C768C)
}

extension Color {
    init(hex: UInt, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

// MARK: - Custom Chat Background Layer

struct ChatBackgroundView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        ZStack {
            Theme.bg

            switch store.settings.bgType {
            case .none:
                EmptyView()
            case .white:
                LinearGradient(
                    colors: [Color(hex: 0xFFFFFF), Color(hex: 0xF4F6FB)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            case .aurora:
                LinearGradient(
                    colors: [Color(hex: 0x131A3A), Color(hex: 0x1F184A), Color(hex: 0x0B2B3C)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            case .sunset:
                LinearGradient(
                    colors: [Color(hex: 0x2B1628), Color(hex: 0x3E1E2B), Color(hex: 0x1C1726)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            case .forest:
                LinearGradient(
                    colors: [Color(hex: 0x0D2421), Color(hex: 0x112B2B), Color(hex: 0x0B151A)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            case .rose:
                LinearGradient(
                    colors: [Color(hex: 0x2A1424), Color(hex: 0x1E1436), Color(hex: 0x0F1221)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            case .custom:
                if let uiImage = store.customBackgroundImage {
                    GeometryReader { geo in
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .blur(radius: store.settings.bgBlur)
                    }
                }
            }

            if store.hasCustomBackground {
                Color.black.opacity(store.settings.bgDim)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Glass Card Modifier

struct GlassCardModifier: ViewModifier {
    var hasCustomBg: Bool
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(hasCustomBg ? Color(hex: 0x141824).opacity(0.68) : Theme.surface)
                    .shadow(color: hasCustomBg ? .clear : Color.black.opacity(0.045), radius: 8, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
    }
}

extension View {
    func glassCard(hasCustomBg: Bool, cornerRadius: CGFloat = 16) -> some View {
        modifier(GlassCardModifier(hasCustomBg: hasCustomBg, cornerRadius: cornerRadius))
    }
}

// MARK: - Live Audio Wave Bars

struct AudioWaveBars: View {
    let level: Float
    let active: Bool

    private let multipliers: [CGFloat] = [0.55, 0.9, 1.0, 0.78, 0.5]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<multipliers.count, id: \.self) { idx in
                let norm = CGFloat(min(1.0, level * 16.0))
                let height = active ? max(4, 5 + norm * 17 * multipliers[idx]) : 4
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Theme.accent, Theme.accentCyan],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                    )
                    .frame(width: 3, height: height)
            }
        }
        .frame(height: 22)
        .animation(.easeOut(duration: 0.1), value: level)
    }
}

// MARK: - Recording Control Dock

struct RecordingStatusPill: View {
    let statusText: String
    let audioLevel: Float
    let speechSeconds: Double
    let isSpeaking: Bool

    var body: some View {
        HStack(spacing: 10) {
            AudioWaveBars(level: audioLevel, active: true)
            Text(statusText)
                .font(.caption)
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(String(format: "%.1fs", speechSeconds))
                .font(.caption2.monospacedDigit())
                .foregroundColor(isSpeaking ? Theme.accentCyan : Theme.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Theme.chipBg))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            Capsule()
                .fill(Theme.surface.opacity(0.95))
                .overlay(Capsule().stroke(Theme.accent.opacity(0.4), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.08), radius: 8, y: 2)
        )
    }
}

struct MicControlDock: View {
    let isRecording: Bool
    let idleTitle: String
    let onToggle: () -> Void
    let onFlush: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onToggle) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 34, height: 34)
                        Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                    }
                    Text(isRecording ? "停止收音" : idleTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(
                            isRecording
                                ? LinearGradient(colors: [Theme.danger, Color(hex: 0xC9354B)], startPoint: .leading, endPoint: .trailing)
                                : LinearGradient(colors: [Theme.accent, Color(hex: 0x4E65E0)], startPoint: .leading, endPoint: .trailing)
                        )
                        .shadow(color: (isRecording ? Theme.danger : Theme.accent).opacity(0.35), radius: 12, y: 5)
                )
            }
            .buttonStyle(.plain)

            if isRecording {
                Button(action: onFlush) {
                    VStack(spacing: 2) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 18))
                        Text("切句")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundColor(Theme.textPrimary)
                    .frame(width: 62, height: 52)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Theme.surfaceElevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .stroke(Theme.border, lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: isRecording)
    }
}

// MARK: - Translation Card

struct SubtitleCardView: View {
    let item: TranslationItem
    let hasCustomBg: Bool
    let isFavorite: Bool
    var isRefining: Bool = false
    let onSpeak: () -> Void
    let onCopy: () -> Void
    let onToggleFavorite: () -> Void
    var onRefine: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(TranslationItem.langLabel(item.sourceLang))
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(Theme.accentCyan)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.accentCyan.opacity(0.14)))

                if !item.primaryTarget.isEmpty {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Theme.textMuted)
                    Text(TranslationItem.langLabel(item.primaryTarget))
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(Theme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Theme.accent.opacity(0.16)))
                }

                Spacer()

                if let sec = item.elapsedSec {
                    Text("\(sec)s")
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(Theme.textMuted)
                }

                if item.pending {
                    ProgressView()
                        .scaleEffect(0.75)
                        .tint(Theme.accentCyan)
                }
            }

            if !item.sourceText.isEmpty {
                Text(item.sourceText)
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
                    .textSelection(.enabled)
            }

            if !item.primaryTranslation.isEmpty {
                Text(item.primaryTranslation)
                    .font(.title3.weight(.semibold))
                    .foregroundColor(Theme.textPrimary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }

            if !item.pending && hasTrilingualExtra {
                Divider().background(Theme.border)
                VStack(alignment: .leading, spacing: 6) {
                    if let zh = item.zh, zh != item.primaryTranslation {
                        trilingualRow(tag: "中", text: zh)
                    }
                    if let ru = item.ru, ru != item.primaryTranslation {
                        trilingualRow(tag: "俄", text: ru)
                    }
                    if let en = item.en, en != item.primaryTranslation {
                        trilingualRow(tag: "英", text: en)
                    }
                }
            }

            if !item.pending && ((item.ruStress?.isEmpty == false) || (item.notes?.isEmpty == false)) {
                VStack(alignment: .leading, spacing: 5) {
                    if let stress = item.ruStress, !stress.isEmpty {
                        Text(stress)
                            .font(.caption.weight(.medium))
                            .foregroundColor(Theme.accentCyan)
                            .textSelection(.enabled)
                    }
                    if let notes = item.notes, !notes.isEmpty {
                        Text(notes)
                            .font(.caption)
                            .foregroundColor(Theme.textSecondary)
                            .lineSpacing(2)
                            .textSelection(.enabled)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.chipBg))
            }

            if !item.pending {
                HStack(spacing: 14) {
                    Button(action: onSpeak) {
                        Label("朗读", systemImage: "speaker.wave.2")
                            .font(.caption)
                            .foregroundColor(Theme.textSecondary)
                    }
                    Button(action: onCopy) {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.caption)
                            .foregroundColor(Theme.textSecondary)
                    }
                    if let onRefine = onRefine {
                        Button(action: onRefine) {
                            HStack(spacing: 4) {
                                if isRefining {
                                    ProgressView().scaleEffect(0.65).tint(Theme.accent)
                                } else {
                                    Image(systemName: "sparkles")
                                        .font(.caption)
                                }
                                Text(isRefining ? "精修中" : "精修")
                                    .font(.caption)
                            }
                            .foregroundColor(Theme.accent)
                        }
                        .disabled(isRefining)
                    }
                    Spacer()
                    Button(action: onToggleFavorite) {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .font(.subheadline)
                            .foregroundColor(isFavorite ? .yellow : Theme.textMuted)
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .padding(14)
        .glassCard(hasCustomBg: hasCustomBg)
    }

    private var hasTrilingualExtra: Bool {
        let extras = [item.zh, item.ru, item.en].compactMap { $0 }.filter { !$0.isEmpty && $0 != item.primaryTranslation }
        return !extras.isEmpty
    }

    private func trilingualRow(tag: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(tag)
                .font(.caption2.weight(.bold))
                .foregroundColor(Theme.textSecondary)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.chipBg))
            Text(text)
                .font(.subheadline)
                .foregroundColor(Theme.textPrimary.opacity(0.92))
                .textSelection(.enabled)
        }
    }
}

// MARK: - Model Quick Switcher Sheet

struct ModelSwitcherSheet: View {
    @ObservedObject var store: AppStore
    @ObservedObject var session: SessionController
    let onManageTap: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("翻译引擎") {
                    Button {
                        session.setEngineMode(.local)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text("本地极速引擎")
                                        .font(.headline)
                                        .foregroundColor(Theme.textPrimary)
                                    Text("离线秒译")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundColor(Theme.success)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Theme.success.opacity(0.15)))
                                }
                                Text("苹果本地中/俄/英语言包 · 免 VPN · 0 费用 · 永不 503")
                                    .font(.caption)
                                    .foregroundColor(Theme.textSecondary)
                            }
                            Spacer()
                            if session.isLocalMode {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(Theme.success)
                                    .font(.title3)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Theme.surface)
                }

                Section("云端 AI 模型") {
                    ForEach(store.profiles) { profile in
                        Button {
                            if session.isLocalMode {
                                session.setEngineMode(.cloud)
                            }
                            store.selectProfile(profile.id)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(profile.name)
                                            .font(.headline)
                                            .foregroundColor(Theme.textPrimary)
                                        if profile.supportsAudio {
                                            Text("音频")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundColor(Theme.accentCyan)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(Theme.accentCyan.opacity(0.15)))
                                        } else {
                                            Text("文本")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundColor(Theme.textSecondary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(Theme.chipBg))
                                        }
                                    }
                                    Text("\(profile.provider.title) · \(profile.model)")
                                        .font(.caption)
                                        .foregroundColor(Theme.textSecondary)
                                    if store.effectiveApiKey(for: profile).isEmpty {
                                        Text("未填写 API Key")
                                            .font(.caption2)
                                            .foregroundColor(Theme.danger)
                                    }
                                }
                                Spacer()
                                if !session.isLocalMode && profile.id == store.activeProfileId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(Theme.accent)
                                        .font(.title3)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(Theme.surface)
                    }
                }

                Section {
                    Button {
                        dismiss()
                        onManageTap()
                    } label: {
                        Label("前往设置管理离线包与 API Key", systemImage: "slider.horizontal.3")
                            .foregroundColor(Theme.accentCyan)
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("切换引擎与模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Profile Editor Sheet

struct ProfileEditorSheet: View {
    @State var draft: ModelProfile
    let isNew: Bool
    let canDelete: Bool
    var sharedGeminiKey: String = ""
    let onSave: (ModelProfile) -> Void
    let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var showKey = false
    @State private var testing = false
    @State private var testFeedback: String?
    @State private var testSuccess = false

    private let presets: [(label: String, name: String, provider: ModelProvider, model: String, baseUrl: String, thinking: ThinkingLevel, audio: Bool)] = [
        ("3.8-flash", "Gemini 3.8 Flash", .gemini, "gemini-3.8-flash", "", .low, true),
        ("3.5-flash-lite", "Gemini 3.5 Lite", .gemini, "gemini-3.5-flash-lite", "", .off, true),
        ("2.5-flash-lite", "Gemini 2.5 Lite", .gemini, "gemini-2.5-flash-lite", "", .off, true),
        ("deepseek-chat", "DeepSeek Chat", .openai, "deepseek-chat", "https://api.deepseek.com/v1", .off, false)
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("快速预设") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(presets, id: \.label) { p in
                                Button(p.label) {
                                    draft.name = p.name
                                    draft.provider = p.provider
                                    draft.model = p.model
                                    draft.baseUrl = p.baseUrl
                                    draft.thinkingLevel = p.thinking
                                    draft.supportsAudio = p.audio
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Theme.accent.opacity(0.18)))
                                .foregroundColor(Theme.textPrimary)
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listRowBackground(Theme.surface)

                Section("基本配置") {
                    TextField("方案名称", text: $draft.name)
                    Picker("接口协议", selection: $draft.provider) {
                        ForEach(ModelProvider.allCases) { p in
                            Text(p.title).tag(p)
                        }
                    }
                    TextField("模型 ID", text: $draft.model)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    if draft.provider == .gemini {
                        Picker("思考强度", selection: $draft.thinkingLevel) {
                            ForEach(ThinkingLevel.allCases) { lvl in
                                Text(lvl.title).tag(lvl)
                            }
                        }
                    }

                    Toggle("支持原生音频输入", isOn: $draft.supportsAudio)
                }
                .listRowBackground(Theme.surface)

                Section("API 密钥与地址") {
                    HStack {
                        if showKey {
                            TextField("粘贴 API Key", text: $draft.apiKey)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                        } else {
                            SecureField("粘贴 API Key", text: $draft.apiKey)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                        }
                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                                .foregroundColor(Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }

                    TextField(
                        draft.provider == .gemini
                            ? "接口地址，留空直连 Google 官方"
                            : "接口地址，如 https://api.deepseek.com/v1",
                        text: $draft.baseUrl
                    )
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                }
                .listRowBackground(Theme.surface)

                Section {
                    Button {
                        runTest()
                    } label: {
                        HStack {
                            if testing {
                                ProgressView().tint(Theme.accentCyan)
                            } else {
                                Image(systemName: "bolt.horizontal.circle")
                            }
                            Text(testing ? "正在测试连接..." : "测试连接")
                        }
                        .foregroundColor(Theme.accentCyan)
                    }
                    .disabled(testing)

                    if let feedback = testFeedback {
                        Text(feedback)
                            .font(.caption)
                            .foregroundColor(testSuccess ? Theme.success : Theme.danger)
                    }
                }
                .listRowBackground(Theme.surface)

                if canDelete && !isNew {
                    Section {
                        Button(role: .destructive) {
                            onDelete?()
                            dismiss()
                        } label: {
                            HStack {
                                Spacer()
                                Text("删除此模型方案")
                                Spacer()
                            }
                        }
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle(isNew ? "新增模型方案" : "编辑模型方案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        var cleaned = draft
                        cleaned.name = cleaned.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        cleaned.model = cleaned.model.trimmingCharacters(in: .whitespacesAndNewlines)
                        cleaned.apiKey = cleaned.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        cleaned.baseUrl = cleaned.baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                        if cleaned.name.isEmpty { cleaned.name = cleaned.model.isEmpty ? "自定义模型" : cleaned.model }
                        onSave(cleaned)
                        dismiss()
                    }
                    .font(.body.weight(.semibold))
                }
            }
        }
    }

    private func runTest() {
        testing = true
        testFeedback = nil
        let snapshot = draft
        let ownKey = snapshot.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = !ownKey.isEmpty ? ownKey : (snapshot.provider == .gemini ? sharedGeminiKey : "")
        Task { @MainActor in
            let res = await TranslationAPI.testConnection(profile: snapshot, resolvedApiKey: resolved)
            testing = false
            testSuccess = res.ok
            if res.ok {
                testFeedback = "连接成功 · \(res.latencyMs)ms · 示例：Привет → \(res.sample)"
            } else {
                testFeedback = res.error ?? "连接失败"
            }
        }
    }
}

// MARK: - Toast Banner

struct ToastBannerView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.footnote.weight(.medium))
            .foregroundColor(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule()
                    .fill(Color(hex: 0x1E2538).opacity(0.96))
                    .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
            )
            .padding(.horizontal, 24)
    }
}
