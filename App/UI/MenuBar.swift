import AppKit
import KeyboardShortcuts
import SwiftUI

struct MenuBarIcon: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.dictation.isActive {
            Image(systemName: "waveform.circle.fill")
        } else {
            Image(nsImage: Self.nevi)
        }
    }

    /// Nevi's silhouette as a template image (follows the menu bar's light/dark tint).
    static let nevi: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            func oval(_ r: CGRect) { ctx.addPath(CGPath(ellipseIn: r, transform: nil)) }
            func rounded(_ r: CGRect, _ rad: CGFloat) { ctx.addPath(CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)) }
            func flipper(_ cx: CGFloat, _ angle: CGFloat) {
                ctx.saveGState(); ctx.translateBy(x: cx, y: 10.2); ctx.rotate(by: angle)
                oval(CGRect(x: -1.4, y: -3.4, width: 2.8, height: 6.8)); ctx.fillPath(); ctx.restoreGState()
            }
            ctx.setFillColor(NSColor.black.cgColor)
            flipper(3.2, 0.35); flipper(14.8, -0.35)
            oval(CGRect(x: 5.0, y: 15.3, width: 3.2, height: 1.9)); oval(CGRect(x: 9.8, y: 15.3, width: 3.2, height: 1.9)); ctx.fillPath()
            oval(CGRect(x: 3.2, y: 1.0, width: 11.6, height: 15.2)); ctx.fillPath()
            ctx.setBlendMode(.clear)
            oval(CGRect(x: 5.0, y: 6.6, width: 8.0, height: 8.8))          // belly
            oval(CGRect(x: 5.5, y: 3.0, width: 3.0, height: 3.0))          // eyes
            oval(CGRect(x: 9.5, y: 3.0, width: 3.0, height: 3.0))
            rounded(CGRect(x: 3.4, y: 8.6, width: 11.2, height: 2.8), 1.4) // gap around the scarf
            rounded(CGRect(x: 10.8, y: 9.6, width: 2.8, height: 4.8), 1.2)
            ctx.fillPath()
            ctx.setBlendMode(.normal)
            oval(CGRect(x: 6.6, y: 3.9, width: 1.5, height: 1.6)); oval(CGRect(x: 10.6, y: 3.9, width: 1.5, height: 1.6)) // pupils
            rounded(CGRect(x: 7.9, y: 6.0, width: 2.2, height: 1.3), 0.6) // beak
            rounded(CGRect(x: 3.9, y: 9.1, width: 10.2, height: 1.8), 0.9) // scarf
            rounded(CGRect(x: 11.3, y: 10.0, width: 1.8, height: 3.9), 0.8) // scarf tail
            ctx.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }()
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
            NSApp.setActivationPolicy(.regular)
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit Bobnevis") {
            AppDelegate.allowQuit = true
            NSApp.terminate(nil)
        }
            .keyboardShortcut("q")
    }
}
