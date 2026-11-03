import BobnevisStorage
import AppKit
import CoreText
import SwiftData
import SwiftUI

@main
struct BobnevisApp: App {
    init() { Prefs.applyAppLanguage() }

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage(Prefs.Key.showInMenuBar) private var showInMenuBar = true

    var body: some Scene {
        Window("Bobnevis", id: "main") {
            RootView()
                .environment(\.layoutDirection, Prefs.uiLayoutDirection)
                .environment(\.locale, Prefs.uiLocale)
                .environment(delegate.app)
                .modelContainer(delegate.app.container)
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 1100, height: 760)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { AppCommands(app: delegate.app) }

        Window("Intro", id: "intro") {
            IntroWindow()
                .environment(\.locale, Prefs.uiLocale)
                .environment(delegate.app)
                .modelContainer(delegate.app.container)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 760, height: 620)
        .defaultPosition(.center)

        Settings {
            SettingsView()
                .environment(\.layoutDirection, Prefs.uiLayoutDirection)
                .environment(\.locale, Prefs.uiLocale)
                .environment(delegate.app)
                .modelContainer(delegate.app.container)
        }

        MenuBarExtra(isInserted: $showInMenuBar) {
            MenuBarMenu()
                .environment(delegate.app)
        } label: {
            MenuBarIcon()
                .environment(delegate.app)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let app: AppModel

    override init() {
        Prefs.applyAppLanguage()
        FontRegistry.registerBundledFonts()
        app = AppModel()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.applyAppearance()
        app.dictation.install()
        app.loadSelectedModel()
        app.telegram.startIfEnabled()
        AudioLibrary.collectGarbage(context: app.context)
        AudioLibrary.forgetMissing(context: app.context)
        // Older versions scattered Telegram transcripts across regular projects.
        app.migrateLegacyTelegramEntries(pairedNames: Set(app.telegram.pairedUsers.map(\.name)),
                                         botName: app.telegram.botUsername.map { "@\($0)" },
                                         pairedIDs: Dictionary(app.telegram.pairedUsers.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a }))
        app.speakers.autoDetect()
        #if DEBUG
        DebugTools.applyLaunchOptions(app: app)
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false // keep running in the menu bar for the dictation hotkey
    }
}

enum FontRegistry {
    static func registerBundledFonts() {
        let urls = ["ttf", "otf"].flatMap { ext in
            (Bundle.main.urls(forResourcesWithExtension: ext, subdirectory: nil) ?? [])
                + (Bundle.main.urls(forResourcesWithExtension: ext, subdirectory: "Fonts") ?? [])
        }
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

struct AppCommands: Commands {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Project") { app.createProject() }
                .keyboardShortcut("n")
        }
        CommandMenu("Dictation") {
            Button("Start or Stop Dictation") { app.dictation.toggle() }
        }
        CommandGroup(after: .help) {
            Button("Show the Intro") { openWindow(id: "intro") }
        }
    }
}
