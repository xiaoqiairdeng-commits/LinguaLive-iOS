import SwiftUI
import UIKit

struct ConverseView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var session: SessionController

    var body: some View {
        VStack(spacing: 0) {
            topControls
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 10)

            if session.converseSplitMode {
                splitScreenBody
                    .padding(.horizontal, 14)
            } else {
                chatFeedBody
            }

            VStack(spacing: 10) {
                if session.isRecordingConverse {
                    RecordingStatusPill(
                        statusText: session.statusText,
                        audioLevel: session.audioLevel,
                        speechSeconds: session.speechSeconds,
                        isSpeaking: session.isSpeakingDetected
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if session.isLocalMode {
                    localDualMicDock
                } else {
                    MicControlDock(
                        isRecording: session.isRecordingConverse,
                        idleTitle: "开始双向对话",
                        onToggle: { session.toggleRecording(for: "converse") },
                        onFlush: { session.forceFlushCurrentSpeech() }
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
    }

    private var topControls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Text("中文 ↔")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Theme.textSecondary)
                    .padding(.leading, 8)

                ForEach(ForeignLang.allCases) { lang in
                    Button {
                        session.converseForeignLang = lang
                        session.converseAutoFollowed = false
                    } label: {
                        Text(lang.title)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(session.converseForeignLang == lang ? .white : Theme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(session.converseForeignLang == lang ? Theme.accent : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 13)

            Spacer(minLength: 4)

            Button {
                session.converseSplitMode.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "rectangle.split.1x2")
                        .font(.caption)
                    Text("分屏")
                        .font(.caption.weight(.medium))
                }
                .foregroundColor(session.converseSplitMode ? Theme.accentCyan : Theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 12)
            }
            .buttonStyle(.plain)

            Button {
                session.converseAutoSpeak.toggle()
                session.showToast(session.converseAutoSpeak ? "已开启自动播报" : "已关闭自动播报")
            } label: {
                Image(systemName: session.converseAutoSpeak ? "speaker.wave.2.fill" : "speaker.slash")
                    .font(.caption)
                    .foregroundColor(session.converseAutoSpeak ? Theme.accentCyan : Theme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 12)
            }
            .buttonStyle(.plain)
        }
    }

    private var chatFeedBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if session.converseItems.isEmpty {
                    emptyConversePlaceholder
                        .padding(.top, 70)
                        .padding(.horizontal, 28)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(session.converseItems) { item in
                            converseBubble(item)
                                .id(item.id)
                        }
                        Color.clear.frame(height: 12).id("converse_bottom")
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 16)
                }
            }
            .onChange(of: session.converseItems.count) { _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("converse_bottom", anchor: .bottom)
                }
            }
        }
    }

    private func converseBubble(_ item: TranslationItem) -> some View {
        let isMine = item.sourceLang == "ZH"
        return HStack {
            if isMine { Spacer(minLength: 24) }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(isMine ? "我 · 中文" : "对方 · \(TranslationItem.langLabel(item.sourceLang))")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(isMine ? Theme.accent : Theme.accentCyan)
                    Spacer()
                    if let sec = item.elapsedSec {
                        Text("\(sec)s")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(Theme.textMuted)
                    }
                    if item.pending {
                        ProgressView().scaleEffect(0.7).tint(Theme.accentCyan)
                    }
                }

                Text(item.sourceText)
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
                    .textSelection(.enabled)

                if !item.primaryTranslation.isEmpty {
                    Text(item.primaryTranslation)
                        .font(.title3.weight(.semibold))
                        .foregroundColor(Theme.textPrimary)
                        .textSelection(.enabled)
                }

                if !item.pending && ((item.ruStress?.isEmpty == false) || (item.notes?.isEmpty == false)) {
                    VStack(alignment: .leading, spacing: 4) {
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
                                .textSelection(.enabled)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.chipBg))
                }

                if !item.pending {
                    HStack(spacing: 14) {
                        Button {
                            session.speak(text: item.primaryTranslation, lang: item.primaryTarget)
                        } label: {
                            Label("朗读", systemImage: "speaker.wave.2")
                                .font(.caption)
                                .foregroundColor(Theme.textSecondary)
                        }
                        Button {
                            UIPasteboard.general.string = "\(item.sourceText)\n\(item.primaryTranslation)"
                            session.showToast("已复制")
                        } label: {
                            Label("复制", systemImage: "doc.on.doc")
                                .font(.caption)
                                .foregroundColor(Theme.textSecondary)
                        }
                        Button {
                            Task { @MainActor in
                                await session.refineItem(item, mode: "converse")
                            }
                        } label: {
                            let busy = session.refiningItemId == item.id
                            HStack(spacing: 3) {
                                if busy {
                                    ProgressView().scaleEffect(0.65).tint(Theme.accent)
                                } else {
                                    Image(systemName: "sparkles").font(.caption)
                                }
                                Text(busy ? "精修中" : "精修").font(.caption)
                            }
                            .foregroundColor(Theme.accent)
                        }
                        .disabled(session.refiningItemId == item.id)
                        Spacer()
                        Button {
                            let added = store.toggleFavorite(item)
                            session.showToast(added ? "已收藏" : "已取消收藏")
                        } label: {
                            let fav = store.isFavorite(item)
                            Image(systemName: fav ? "star.fill" : "star")
                                .font(.subheadline)
                                .foregroundColor(fav ? .yellow : Theme.textMuted)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        isMine
                            ? Theme.accent.opacity(store.hasCustomBackground ? 0.34 : (store.isLightTheme ? 0.12 : 0.20))
                            : (store.hasCustomBackground ? Color(hex: 0x141824).opacity(0.72) : Theme.surface)
                    )
                    .shadow(color: store.isLightTheme ? Color.black.opacity(0.04) : .clear, radius: 6, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isMine ? Theme.accent.opacity(0.42) : Theme.border, lineWidth: 1)
            )

            if !isMine { Spacer(minLength: 24) }
        }
    }

    private var splitScreenBody: some View {
        let latest = session.converseItems.last(where: { !$0.primaryTranslation.isEmpty || !$0.pending })
        let topPrimary: String
        let topSub: String
        let bottomPrimary: String
        let bottomSub: String

        if let latest = latest {
            if latest.sourceLang == "ZH" {
                topPrimary = latest.primaryTranslation
                topSub = latest.sourceText
                bottomPrimary = latest.sourceText
                bottomSub = latest.primaryTranslation
            } else {
                topPrimary = latest.sourceText
                topSub = latest.primaryTranslation
                bottomPrimary = latest.primaryTranslation
                bottomSub = latest.sourceText
            }
        } else {
            topPrimary = "等待对方或你说话..."
            topSub = ""
            bottomPrimary = "点击下方按钮开始面对面翻译"
            bottomSub = ""
        }

        return VStack(spacing: 12) {
            splitPanel(
                title: "对方视角 · \(session.converseForeignLang.title)",
                primary: topPrimary,
                sub: topSub,
                rotated: true
            )

            splitPanel(
                title: "我的视角 · 中文",
                primary: bottomPrimary,
                sub: bottomSub,
                rotated: false
            )
        }
        .frame(maxHeight: .infinity)
    }

    private func splitPanel(title: String, primary: String, sub: String, rotated: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(rotated ? Theme.accentCyan : Theme.accent)
                Spacer()
            }
            Spacer(minLength: 4)
            Text(primary)
                .font(.title2.weight(.bold))
                .foregroundColor(Theme.textPrimary)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
            if !sub.isEmpty {
                Text(sub)
                    .font(.subheadline)
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(3)
            }
            Spacer(minLength: 4)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 20)
        .rotationEffect(.degrees(rotated ? 180 : 0))
    }

    private var localDualMicDock: some View {
        let foreignSide: LocalListenLang = session.converseForeignLang == .en ? .en : .ru
        let foreignActive = session.isRecordingConverse && session.localListenLang == foreignSide
        let zhActive = session.isRecordingConverse && session.localListenLang == .zh

        return HStack(spacing: 10) {
            Button {
                session.toggleLocalConverseSide(foreignSide)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: foreignActive ? "stop.fill" : "mic.fill")
                        .font(.subheadline.weight(.bold))
                    Text(foreignActive ? "停止收音" : "听\(session.converseForeignLang.title)")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(foreignActive ? Theme.danger : Theme.accentCyan)
                )
            }
            .buttonStyle(.plain)

            Button {
                session.toggleLocalConverseSide(.zh)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: zhActive ? "stop.fill" : "mic.fill")
                        .font(.subheadline.weight(.bold))
                    Text(zhActive ? "停止收音" : "我说中文")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(zhActive ? Theme.danger : Theme.accent)
                )
            }
            .buttonStyle(.plain)

            if session.isRecordingConverse {
                Button {
                    session.forceFlushCurrentSpeech()
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 16))
                        Text("切句").font(.caption2.weight(.medium))
                    }
                    .foregroundColor(Theme.textPrimary)
                    .frame(width: 54, height: 52)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Theme.surfaceElevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(Theme.border, lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var emptyConversePlaceholder: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Theme.accentCyan.opacity(0.14))
                    .frame(width: 72, height: 72)
                Image(systemName: "person.2.wave.2")
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.accentCyan, Theme.accent)
            }

            Text("面对面双向自动同传")
                .font(.title3.weight(.bold))
                .foregroundColor(Theme.textPrimary)

            Text("手机放在两人中间，谁说话就自动识别语种并翻译播报。对方说俄语或英语时，会自动跟随切换你的中文输出语种。")
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
        }
    }
}
