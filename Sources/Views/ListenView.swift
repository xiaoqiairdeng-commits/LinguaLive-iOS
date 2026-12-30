import SwiftUI
import UIKit

struct ListenView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var session: SessionController

    var body: some View {
        VStack(spacing: 0) {
            modeBar
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 10)

            ScrollViewReader { proxy in
                ScrollView {
                    if session.listenItems.isEmpty {
                        emptyPlaceholder
                            .padding(.top, 70)
                            .padding(.horizontal, 28)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(session.listenItems) { item in
                                SubtitleCardView(
                                    item: item,
                                    hasCustomBg: store.hasCustomBackground,
                                    isFavorite: store.isFavorite(item),
                                    isRefining: session.refiningItemId == item.id,
                                    onSpeak: {
                                        session.speak(text: item.primaryTranslation, lang: item.primaryTarget)
                                    },
                                    onCopy: {
                                        UIPasteboard.general.string = "\(item.sourceText)\n\(item.primaryTranslation)"
                                        session.showToast("已复制")
                                    },
                                    onToggleFavorite: {
                                        let added = store.toggleFavorite(item)
                                        session.showToast(added ? "已收藏" : "已取消收藏")
                                    },
                                    onRefine: {
                                        Task { @MainActor in
                                            await session.refineItem(item, mode: "listen")
                                        }
                                    }
                                )
                                .id(item.id)
                            }
                            Color.clear.frame(height: 12).id("listen_bottom")
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 16)
                    }
                }
                .onChange(of: session.listenItems.count) { _ in
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("listen_bottom", anchor: .bottom)
                    }
                }
                .onChange(of: session.listenItems.last?.primaryTranslation ?? "") { _ in
                    proxy.scrollTo("listen_bottom", anchor: .bottom)
                }
            }

            VStack(spacing: 10) {
                if session.isLocalMode {
                    localLangStrip
                }

                if session.isRecordingListen {
                    RecordingStatusPill(
                        statusText: session.statusText,
                        audioLevel: session.audioLevel,
                        speechSeconds: session.speechSeconds,
                        isSpeaking: session.isSpeakingDetected
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                MicControlDock(
                    isRecording: session.isRecordingListen,
                    idleTitle: session.isLocalMode ? "开始本地极速听译" : "开始同声听译",
                    onToggle: { session.toggleRecording(for: "listen") },
                    onFlush: { session.forceFlushCurrentSpeech() }
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
    }

    private var modeBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(TargetMode.primaryCases) { mode in
                    Button {
                        session.listenTargetMode = mode
                    } label: {
                        Text(mode.shortTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(session.listenTargetMode == mode ? .white : Theme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(session.listenTargetMode == mode ? Theme.accent : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 13)

            Spacer(minLength: 4)

            Button {
                session.listenAutoSpeak.toggle()
                session.showToast(session.listenAutoSpeak ? "已开启自动播报" : "已关闭自动播报")
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: session.listenAutoSpeak ? "speaker.wave.2.fill" : "speaker.slash")
                        .font(.caption)
                    Text("播报")
                        .font(.caption.weight(.medium))
                }
                .foregroundColor(session.listenAutoSpeak ? Theme.accentCyan : Theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 12)
            }
            .buttonStyle(.plain)
        }
    }

    private var localLangStrip: some View {
        HStack(spacing: 6) {
            Text("当前听音")
                .font(.caption2.weight(.medium))
                .foregroundColor(Theme.textMuted)
                .padding(.leading, 4)

            ForEach(LocalListenLang.allCases) { lang in
                let active = session.localListenLang == lang
                Button {
                    session.setLocalListenLang(lang)
                } label: {
                    Text(lang.shortBadge)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(active ? .white : Theme.textSecondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(active ? Theme.success : Theme.chipBg)
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill((session.isLocalMode ? Theme.success : Theme.accent).opacity(0.14))
                    .frame(width: 72, height: 72)
                Image(systemName: session.isLocalMode ? "bolt.circle.fill" : "waveform.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(session.isLocalMode ? Theme.success : Theme.accentCyan, Theme.accent)
            }

            Text(session.isLocalMode ? "本地极速离线同传" : "全自动中 · 俄 · 英同声传译")
                .font(.title3.weight(.bold))
                .foregroundColor(Theme.textPrimary)

            Text(
                session.isLocalMode
                    ? "直接调用 iPhone 本地离线语言包，约 0.2 秒极速出字、断网免 VPN。在下方选择当前听俄语、英语或中文，遇到难句可点卡片「精修」调用云端润色。"
                    : "中文自动译为所选目标语言；听到俄语或英语一律精准译为简体中文，支持中俄英混说与实时流式出字。"
            )
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
        }
    }
}
