import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @AppStorage(Prefs.Key.onboardingDone) private var onboardingDone = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if onboardingDone {
                MainView()
                    .environment(\.layoutDirection, Prefs.isFarsiUI ? .rightToLeft : .leftToRight)
            } else {
                IntroTour(mode: .firstRun) { onboardingDone = true }
                    .modifier(HiddenToolbarBackground())
                    .environment(\.layoutDirection, Prefs.isFarsiUI ? .rightToLeft : .leftToRight)
            }
        }
        .background(Theme.background)
        .tint(Theme.accent)
        .onChange(of: app.models.installedIDs) { _, _ in app.loadSelectedModel() }
        .onChange(of: app.models.selectedModelID) { _, _ in app.loadSelectedModel() }
        .onReceive(NotificationCenter.default.publisher(for: .bobnevisOpenIntro)) { _ in openWindow(id: "intro") }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var app
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    /// The Telegram bot's sidebar row flies up into the chat list's header.
    @Namespace private var heroNS

    var body: some View {
        @Bindable var app = app
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Group {
                // Opening the Telegram bot turns the sidebar into its chat list.
                if let feed = app.project(with: app.selectedProjectID), feed.kind == .telegram {
                    TelegramChatSidebar(project: feed, heroNS: heroNS)
                        .transition(.identity)
                } else {
                    SidebarView(selection: $app.selectedProjectID, heroNS: heroNS)
                        .transition(.identity)
                }
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.78), value: app.project(with: app.selectedProjectID)?.kind == .telegram)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            if let project = app.project(with: app.selectedProjectID) {
                Group {
                    if project.kind == .telegram {
                        TelegramFeedView(project: project)
                    } else {
                        ProjectView(project: project)
                    }
                }
                .id(project.id)
            } else {
                WelcomeView()
            }
        }
        .background(Theme.background)
    }
}

/// Shown when no project is selected.
struct WelcomeView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            LivelyMascot(mood: .idle)
                .frame(width: 130, height: 130)
            VStack(spacing: 6) {
                Text("Hi! Drop a voice file or start talking.")
                    .font(Theme.Fonts.display(22))
                    .foregroundStyle(Theme.ink)
                Text("Everything is transcribed on your Mac. Audio is never uploaded or saved.")
                    .font(Theme.Fonts.body)
                    .foregroundStyle(Theme.inkSecondary)
                    .multilineTextAlignment(.center)
            }
            Button {
                app.createProject()
            } label: {
                Label("New project", systemImage: "plus")
            }
            .buttonStyle(.clay(.primary, size: .large))
            DictationTip()
                .padding(.top, Theme.Spacing.s)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ZStack { Theme.background; SnowFall() } }
        .dropDestination(for: URL.self) { urls, _ in
            let project = app.createProject()
            app.queue.add(urls, to: project)
            return true
        }
    }
}

/// "Press ⌥Space anywhere to dictate" hint.
struct DictationTip: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("Dictate into any app with")
            ShortcutKeyCaps()
            if let key = ModifierHotkey.Key(rawValue: UserDefaults.standard.string(forKey: Prefs.Key.modifierTrigger) ?? "") {
                Text("or")
                KeyCap(label: String(localized: String.LocalizationValue(key.displayName)))
            }
            Text(Prefs.holdToTalk ? "(tap, or hold to talk)" : "")
        }
        .font(Theme.Fonts.ui(12))
        .foregroundStyle(Theme.inkTertiary)
    }
}

import BobnevisDictation
import KeyboardShortcuts
struct ShortcutKeyCaps: View {
    var body: some View {
        if let shortcut = KeyboardShortcuts.getShortcut(for: .toggleDictation) {
            KeyCap(label: shortcut.description)
        } else {
            KeyCap(label: String(localized: "not set"))
        }
    }
}

/// Lets the window background run under the title bar (macOS 15+).
struct HiddenToolbarBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .ignoresSafeArea(.container, edges: .top)
        } else {
            content
        }
    }
}
