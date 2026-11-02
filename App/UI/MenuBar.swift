import KeyboardShortcuts
import SwiftUI

struct MenuBarIcon: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Image(systemName: app.dictation.isActive ? "waveform.circle.fill" : "waveform")
    }
}

struct MenuBarMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(app.dictation.isActive ? "Stop Dictation" : "Start Dictation") {
            app.dictation.toggle()
        }
        if let shortcut = KeyboardShortcuts.getShortcut(for: .toggleDictation) {
            Text("Shortcut: \(shortcut.description)")
        }
        Divider()
        Button("Open Bobnevis") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit Bobnevis") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
