import BobnevisCore
import BobnevisStorage
import AppKit
import CoreText
import SwiftData
import SwiftUI

@main
struct BobnevisApp: App {
    init() { Prefs.applyAppLanguage() }

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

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

        // Always there: closing the window keeps Bobnevis running, and this is the only way to quit.
        MenuBarExtra {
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
        if !AppModel.isScratch { app.telegram.startIfEnabled() }
        // Housekeeping that touches files on disk: only against the real library, never a scratch one.
        if !AppModel.isScratch {
            app.queue.resumeInterruptedRecordings()
            LiveRecorder.recoverInterrupted(app: app)
            AudioLibrary.collectGarbage(context: app.context)
            AudioLibrary.forgetMissing(context: app.context)
            // Older versions scattered Telegram transcripts across regular projects.
            app.migrateLegacyTelegramEntries(pairedNames: Set(app.telegram.pairedUsers.map(\.name)),
                                             botName: app.telegram.botUsername.map { "@\($0)" },
                                             pairedIDs: Dictionary(app.telegram.pairedUsers.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a }))
        }
        app.speakers.autoDetect()
        watchWindows()
        #if DEBUG
        DebugTools.applyLaunchOptions(app: app)
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        MLXBridgeEngine.terminateAllHelpers() // never leave the Python helper running
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false // keep running in the menu bar for the dictation hotkey
    }

    /// Set by "Quit Bobnevis" in the menu bar icon, the only real way out.
    static var allowQuit = false

    /// ⌘Q and the Dock's Quit just hide Bobnevis into the menu bar. Logging out,
    /// restarting and shutting down still quit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Self.allowQuit || Self.isSystemQuit { return .terminateNow }
        Self.hideToMenuBar()
        return .terminateCancel
    }

    private static var isSystemQuit: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication,
              let reason = event.attributeDescriptor(forKeyword: kAEQuitReason)?.enumCodeValue else { return false }
        return [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAERestart, kAEShowShutdownDialog, kAEShutDown]
            .map { OSType($0) }.contains(reason)
    }

    static func hideToMenuBar() {
        for window in NSApp.windows where isAppWindow(window) { window.close() }
        NSApp.setActivationPolicy(.accessory)
    }

    /// Real windows (main, settings, intro), not the menu bar or the dictation HUD.
    static func isAppWindow(_ window: NSWindow) -> Bool {
        window.isVisible && window.styleMask.contains(.titled) && !(window is NSPanel) && window.level == .normal
    }

    /// The Dock icon shows only while a window is open; otherwise Bobnevis lives in the menu bar.
    private func watchWindows() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let window = note.object as? NSWindow, window.styleMask.contains(.titled), !(window is NSPanel),
                      NSApp.activationPolicy() != .regular else { return }
                NSApp.setActivationPolicy(.regular)
            }
        }
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                MainActor.assumeIsolated {
                    if !NSApp.windows.contains(where: Self.isAppWindow) { NSApp.setActivationPolicy(.accessory) }
                }
            }
        }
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
        // ⌘Q only tucks Bobnevis into the menu bar; quitting is in the menu bar icon.
        CommandGroup(replacing: .appTermination) {
            Button("Hide to Menu Bar") { AppDelegate.hideToMenuBar() }
                .keyboardShortcut("q")
        }
        CommandGroup(after: .help) {
            Button("Show the Intro") { openWindow(id: "intro") }
        }
    }
}
