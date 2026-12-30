import SwiftUI
import UIKit

struct TextTranslateView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var session: SessionController
    @FocusState private var inputFocused: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                topModeBar

                inputCard

                if let result = session.lastTextResult {
                    resultCard(result)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var topModeBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(TargetMode.allCases) { mode in
                    Button {
                        session.textTargetMode = mode
                    } label: {
                        Text(mode.shortTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(session.textTargetMode == mode ? .white : Theme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(session.textTargetMode == mode ? Theme.accent : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 13)

            Spacer(minLength: 4)

            Button {
                session.textDetailed.toggle()
                session.showToast(session.textDetailed ? "已开启精翻模式" : "已切回快捷模式")
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: session.textDetailed ? "sparkles" : "text.magnifyingglass")
                        .font(.caption)
                    Text("精翻")
                        .font(.caption.weight(.medium))
                }
                .foregroundColor(session.textDetailed ? Theme.accentCyan : Theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 12)
            }
            .buttonStyle(.plain)
        }
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                if session.textInput.isEmpty {
                    Text("输入中文、俄语或英语，自动识别语种并翻译...")
                        .font(.body)
                        .foregroundColor(Theme.textMuted)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $session.textInput)
                    .focused($inputFocused)
                    .font(.body)
                    .foregroundColor(Theme.textPrimary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 118, maxHeight: 190)
            }

            HStack(spacing: 10) {
                Button {
                    if let pasted = UIPasteboard.general.string, !pasted.isEmpty {
                        session.textInput = pasted
                        session.showToast("已粘贴")
                    } else {
                        session.showToast("剪贴板为空")
                    }
                } label: {
                    Label("粘贴", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.medium))
                        .foregroundColor(Theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)

                if !session.textInput.isEmpty {
                    Button {
                        session.textInput = ""
                    } label: {
                        Text("清空")
                            .font(.caption.weight(.medium))
                            .foregroundColor(Theme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    inputFocused = false
                    Task { @MainActor in
                        await session.translateInputText()
                    }
                } label: {
                    HStack(spacing: 6) {
                        if session.textTranslating {
                            ProgressView()
                                .scaleEffect(0.8)
                                .tint(.white)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.bold))
                        }
                        Text(session.textTranslating ? "翻译中" : "翻译")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(
                        Capsule()
                            .fill(LinearGradient(colors: [Theme.accent, Color(hex: 0x4E65E0)], startPoint: .leading, endPoint: .trailing))
                    )
                }
                .buttonStyle(.plain)
                .disabled(session.textTranslating)
            }
        }
        .padding(14)
        .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 18)
    }

    private func resultCard(_ item: TranslationItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(TranslationItem.langLabel(item.sourceLang))
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(Theme.accentCyan)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.accentCyan.opacity(0.15)))

                Image(systemName: "arrow.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Theme.textMuted)

                Text(TranslationItem.langLabel(item.primaryTarget))
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(Theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.accent.opacity(0.18)))

                Spacer()

                if let sec = item.elapsedSec {
                    Text("\(sec)s")
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(Theme.textMuted)
                }
            }

            Text(item.primaryTranslation)
                .font(.title3.weight(.semibold))
                .foregroundColor(Theme.textPrimary)
                .lineSpacing(4)
                .textSelection(.enabled)

            if let stress = item.ruStress, !stress.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("俄语重音标注")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(Theme.accentCyan)
                    Text(stress)
                        .font(.subheadline)
                        .foregroundColor(Theme.textPrimary)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accentCyan.opacity(0.08)))
            }

            if hasTrilingual(item) {
                Divider().background(Theme.border)
                VStack(alignment: .leading, spacing: 8) {
                    if let zh = item.zh, !zh.isEmpty {
                        langBlock(tag: "中", text: zh, lang: "ZH")
                    }
                    if let ru = item.ru, !ru.isEmpty {
                        langBlock(tag: "俄", text: ru, lang: "RU")
                    }
                    if let en = item.en, !en.isEmpty {
                        langBlock(tag: "英", text: en, lang: "EN")
                    }
                }
            }

            if let notes = item.notes, !notes.isEmpty {
                Divider().background(Theme.border)
                VStack(alignment: .leading, spacing: 4) {
                    Text("用法与语法")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Theme.accent)
                    Text(notes)
                        .font(.subheadline)
                        .foregroundColor(Theme.textSecondary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                }
            }

            if let examples = item.examples, !examples.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("实用例句")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Theme.accent)
                    ForEach(examples, id: \.self) { ex in
                        Text("• \(ex)")
                            .font(.subheadline)
                            .foregroundColor(Theme.textSecondary)
                            .textSelection(.enabled)
                    }
                }
            }

            Divider().background(Theme.border)

            HStack(spacing: 16) {
                Button {
                    session.speak(text: item.primaryTranslation, lang: item.primaryTarget)
                } label: {
                    Label("朗读", systemImage: "speaker.wave.2")
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                }

                Button {
                    UIPasteboard.general.string = item.primaryTranslation
                    session.showToast("已复制译文")
                } label: {
                    Label("复制译文", systemImage: "doc.on.doc")
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                }

                Spacer()

                Button {
                    let added = store.toggleFavorite(item)
                    session.showToast(added ? "已收藏" : "已取消收藏")
                } label: {
                    let fav = store.isFavorite(item)
                    Label(fav ? "已收藏" : "收藏", systemImage: fav ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundColor(fav ? .yellow : Theme.textSecondary)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .glassCard(hasCustomBg: store.hasCustomBackground, cornerRadius: 18)
    }

    private func hasTrilingual(_ item: TranslationItem) -> Bool {
        let count = [item.zh, item.ru, item.en].compactMap { $0 }.filter { !$0.isEmpty }.count
        return count >= 2
    }

    private func langBlock(tag: String, text: String, lang: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(tag)
                .font(.caption2.weight(.bold))
                .foregroundColor(Theme.textPrimary)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.10)))

            Text(text)
                .font(.subheadline)
                .foregroundColor(Theme.textPrimary)
                .textSelection(.enabled)

            Spacer(minLength: 4)

            Button {
                session.speak(text: text, lang: lang)
            } label: {
                Image(systemName: "speaker.wave.2")
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
            }
            .buttonStyle(.plain)
        }
    }
}
