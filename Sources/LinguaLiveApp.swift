import SwiftUI
import UIKit

@main
struct LinguaLiveApp: App {
    @StateObject private var store: AppStore
    @StateObject private var session: SessionController

    @MainActor
    init() {
        let appStore = AppStore()
        _store = StateObject(wrappedValue: appStore)
        _session = StateObject(wrappedValue: SessionController(store: appStore))
    }

    var body: some Scene {
        WindowGroup {
            RootContainerView(store: store, session: session)
                .preferredColorScheme(store.isLightTheme ? .light : .dark)
        }
    }
}

struct RootContainerView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var session: SessionController

    @State private var selectedTab: AppTab = .listen
    @State private var showModelSwitcher = false

    var body: some View {
        ZStack {
            ChatBackgroundView(store: store)

            VStack(spacing: 0) {
                topHeaderBar

                Group {
                    switch selectedTab {
                    case .listen:
                        ListenView(store: store, session: session)
                    case .converse:
                        ConverseView(store: store, session: session)
                    case .text:
                        TextTranslateView(store: store, session: session)
                    case .settings:
                        SettingsView(store: store, session: session)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                bottomTabBar
            }

            if let toast = session.toastMessage {
                VStack {
                    ToastBannerView(message: toast)
                        .padding(.top, 58)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(50)
                .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: session.toastMessage)
        .attachLocalTranslationEngine(session.localEngine)
        .task {
            await session.localEngine.refreshPackStatuses()
        }
        .sheet(isPresented: $showModelSwitcher) {
            ModelSwitcherSheet(store: store, session: session) {
                selectedTab = .settings
            }
        }
        .onChange(of: selectedTab) { _ in
            if session.activeMode != nil {
                session.stopRecording()
            }
        }
    }

    private var topHeaderBar: some View {
        let profile = store.activeProfile
        let ready = session.isLocalMode || !store.effectiveApiKey(for: profile).isEmpty

        return HStack(spacing: 8) {
            Button {
                showModelSwitcher = true
            } label: {
                HStack(spacing: 6) {
                    if session.isLocalMode {
                        Image(systemName: "bolt.fill")
                            .font(.caption2)
                            .foregroundColor(Theme.success)
                    } else {
                        Circle()
                            .fill(ready ? Theme.success : Theme.danger)
                            .frame(width: 8, height: 8)
                    }
                    Text(session.isLocalMode ? "本地极速" : profile.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(Theme.textSecondary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(Theme.surfaceElevated.opacity(store.hasCustomBackground ? 0.86 : 0.96))
                        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                )
            }
            .buttonStyle(.plain)

            Button {
                session.setEngineMode(session.isLocalMode ? .cloud : .local)
            } label: {
                Text(session.isLocalMode ? "切云端" : "切本地")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(session.isLocalMode ? Theme.accent : Theme.accentCyan)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Theme.chipBg))
            }
            .buttonStyle(.plain)

            Spacer()

            if selectedTab != .settings {
                Button {
                    session.clearCurrentTab(selectedTab)
                } label: {
                    Text("清空")
                        .font(.caption.weight(.medium))
                        .foregroundColor(Theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.chipBg))
                }
                .buttonStyle(.plain)

                if selectedTab == .listen || selectedTab == .converse {
                    Button {
                        if let exported = session.exportText(for: selectedTab) {
                            UIPasteboard.general.string = exported
                            session.showToast("已复制整场双语记录")
                        } else {
                            session.showToast("当前没有可导出的记录")
                        }
                    } label: {
                        Text("导出")
                            .font(.caption.weight(.medium))
                            .foregroundColor(Theme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Theme.chipBg))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.barBg.opacity(store.hasCustomBackground ? 0.55 : 0.94))
    }

    private var bottomTabBar: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    selectedTab = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.caption2.weight(isSelected ? .semibold : .regular))
                    }
                    .foregroundColor(isSelected ? Theme.accent : Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 9)
                    .padding(.bottom, 6)
                }
                .buttonStyle(.plain)
            }
        }
        .background(
            Theme.barBg
                .opacity(store.hasCustomBackground ? 0.82 : 0.96)
                .ignoresSafeArea(edges: .bottom)
        )
        .overlay(
            Rectangle()
                .fill(Theme.border)
                .frame(height: 0.6),
            alignment: .top
        )
    }
}
