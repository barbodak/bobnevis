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
    /// Where the Telegram bot badge is drawn; animated from the row to the header and back.
    @State private var heroFlight = HeroFlight()
    @State private var heroSeenOpen: Bool?

    private var telegramOpen: Bool { app.project(with: app.selectedProjectID)?.kind == .telegram }

    var body: some View {
        @Bindable var app = app
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Group {
                // Opening the Telegram bot turns the sidebar into its chat list.
                if let feed = app.project(with: app.selectedProjectID), feed.kind == .telegram {
                    TelegramChatSidebar(project: feed)
                        .transition(.identity)
                } else {
                    SidebarView(selection: $app.selectedProjectID)
                        .transition(.identity)
                }
            }
            // The bot badge flies between the two sidebars (drawn above both).
            .coordinateSpace(name: BotHeroKey.space)
            .onPreferenceChange(BotHeroKey.self) { frames in
                guard let target = frames[telegramOpen ? "header" : "row"] else { return }
                let toggled = heroSeenOpen.map { $0 != telegramOpen } ?? false
                heroSeenOpen = telegramOpen
                heroFlight.retarget(to: target, fly: toggled)
                if toggled {
                    app.botHeroFlying = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + HeroFlight.duration) {
                        if !heroFlight.isFlying(at: Date()) { app.botHeroFlying = false }
                    }
                }
            }
            .overlay {
                // Only drawn during the flight; otherwise the row/header show their own badge.
                TimelineView(.animation(paused: !heroFlight.isFlying(at: Date()))) { context in
                    if heroFlight.isFlying(at: context.date) {
                        BotHeroOverlay(rect: heroFlight.rect(at: context.date), open: telegramOpen)
                    }
                }
                .environment(\.layoutDirection, .leftToRight) // frames are measured left-to-right
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.72), value: telegramOpen)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            let project = app.project(with: app.selectedProjectID)
            if let person = app.people.person(app.selectedPersonID) {
                PersonView(person: person).id(person.id)
            } else if project == nil || (project?.kind == .telegram && app.selectedTelegramChat == nil) {
                // One persistent stage, so Nevi animates between home and the bot.
                WelcomeView(telegram: project?.kind == .telegram,
                            hasChats: project.map { !TelegramChat.list(in: $0).isEmpty } ?? true)
            } else if let project {
                Group {
                    if project.kind == .telegram {
                        TelegramFeedView(project: project)
                    } else {
                        ProjectView(project: project)
                    }
                }
                .id(project.id)
            }
        }
        .background(Theme.background)
    }
}

/// Shown when no project is selected.
/// The snowy home scene. Also shown when the Telegram bot is open with no chat picked:
/// Nevi stays on stage and pulls a Telegram phone out of its pocket (and puts it back).
struct WelcomeView: View {
    @Environment(AppModel.self) private var app
    var telegram = false
    var hasChats = true

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            LivelyMascot(mood: .idle, pocket: true, usingPhone: telegram)
                .frame(width: 130, height: 130)
            ZStack {
                if telegram {
                    VStack(spacing: 6) {
                        Text(hasChats ? "Pick a chat" : "No messages yet")
                            .font(Theme.Fonts.display(22))
                            .foregroundStyle(Theme.ink)
                        Text(hasChats ? "Choose a group or a person to read the history of their transcribed voice notes."
                                      : "Send or forward a voice note to the bot, or add it to a group. Transcripts show up here, grouped by chat.")
                            .font(Theme.Fonts.body)
                            .foregroundStyle(Theme.inkSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                    }
                    .transition(.toyPop)
                } else {
                    VStack(spacing: Theme.Spacing.l) {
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
                    .transition(.toyPop)
                }
            }
            .frame(minHeight: 150, alignment: .top)
            .animation(.spring(response: 0.42, dampingFraction: 0.68), value: telegram)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ZStack { Theme.background; SnowFall() } }
        .dropDestination(for: URL.self) { urls, _ in
            guard !telegram else { return false }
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

/// Hand-driven flight of the Telegram bot badge between the sidebar row and the chat-list
/// header (frame by frame, so it never snaps when the sidebars swap).
struct HeroFlight {
    var from: CGRect?
    var to: CGRect?
    var start = Date.distantPast
    static let duration = 0.6

    mutating func retarget(to target: CGRect, fly: Bool) {
        if fly, let current = rect(at: Date()) {
            from = current
            start = Date()
        } else if !isFlying(at: Date()) {
            from = target
        }
        to = target
    }

    func isFlying(at date: Date) -> Bool { date.timeIntervalSince(start) < Self.duration }

    func rect(at date: Date) -> CGRect? {
        guard let to else { return nil }
        guard let from else { return to }
        let t = min(1, max(0, date.timeIntervalSince(start) / Self.duration))
        // Springy ease-out with a tiny overshoot.
        let k = 1 - pow(1 - t, 3) + sin(t * .pi) * 0.06 * (1 - t)
        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * CGFloat(k) }
        return CGRect(x: lerp(from.minX, to.minX), y: lerp(from.minY, to.minY),
                      width: lerp(from.width, to.width), height: lerp(from.height, to.height))
    }
}
