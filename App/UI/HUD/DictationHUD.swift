import AppKit
import BobnevisCore
import SwiftUI

/// Floating, non-activating panel that shows dictation status near the caret.
/// It never takes focus, so typing keeps going into the user's app.
@MainActor
final class DictationHUDController {
    private let panel: NSPanel
    private weak var controller: DictationController?

    init(controller: DictationController) {
        self.controller = controller
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 120),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: DictationHUDView(controller: controller)
            .environment(\.layoutDirection, Prefs.uiLayoutDirection)
            .environment(\.locale, Prefs.uiLocale))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
    }

    func show() {
        position()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() {
        panel.orderOut(nil)
    }

    /// Just below the text caret if the app exposes it, otherwise near the bottom of the screen.
    private func position() {
        panel.contentView?.layoutSubtreeIfNeeded()
        let size = panel.contentView?.fittingSize ?? NSSize(width: 380, height: 120)
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        var origin: NSPoint
        if let caret = FocusInspectorBridge.caretRect() {
            origin = NSPoint(x: caret.minX - 24, y: caret.minY - size.height - 10)
        } else {
            origin = NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 80)
        }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

import BobnevisDictation
enum FocusInspectorBridge {
    static func caretRect() -> CGRect? { FocusInspector.caretRect() }
}

struct DictationHUDView: View {
    let controller: DictationController?

    var body: some View {
        if let controller {
            content(controller)
                .padding(10) // room for the shadow
        }
    }

    @ViewBuilder
    private func content(_ c: DictationController) -> some View {
        HStack(alignment: .center, spacing: 12) {
            TypingNevi(mood: mood(c.phase), text: c.update.fullText)
                .frame(width: 54, height: 54)

            VStack(alignment: .leading, spacing: 4) {
                header(c)
                if !c.update.fullText.isEmpty, c.isActive {
                    preview(c.update)
                }
            }
            .frame(maxWidth: 300, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.regularMaterial)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card.opacity(0.6)))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.15), radius: 12, y: 5)
        )
        .fixedSize()
        .animation(Motion.boing, value: c.phase)
    }

    @ViewBuilder
    private func header(_ c: DictationController) -> some View {
        HStack(spacing: 8) {
            switch c.phase {
            case .preparing:
                ProgressView().controlSize(.small)
                Text("Getting ready…").foregroundStyle(Theme.inkSecondary)
            case .listening:
                LevelBars(level: c.update.level, color: Theme.recording)
                Text("Listening").foregroundStyle(Theme.ink)
                Text(c.update.elapsed.clockString).monospacedDigit().foregroundStyle(Theme.inkTertiary)
            case .finishing:
                ProgressView().controlSize(.small)
                Text("Finishing…").foregroundStyle(Theme.inkSecondary)
            case .done(let message):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                Text(message).foregroundStyle(Theme.ink).lineLimit(2)
            case .failed(let message):
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.recording)
                Text(message).foregroundStyle(Theme.ink).lineLimit(3)
            case .idle:
                EmptyView()
            }
        }
        .font(Theme.Fonts.ui(12, weight: .semibold))
    }

    private func preview(_ u: LiveUpdate) -> some View {
        (Text(u.confirmed).foregroundColor(Theme.ink)
         + Text(u.confirmed.isEmpty || u.tentative.isEmpty ? "" : " ")
         + Text(u.tentative).foregroundColor(Theme.inkTertiary))
            .font(Theme.Fonts.farsi(14))
            .lineLimit(2)
            .truncationMode(.head)
            .environment(\.layoutDirection, PersianNormalizer.containsPersian(u.fullText) ? .rightToLeft : .leftToRight)
            .frame(maxWidth: 300, alignment: .leading)
    }

    private func mood(_ phase: DictationController.Phase) -> Mascot.Mood {
        switch phase {
        case .listening: return .listening
        case .preparing, .finishing: return .thinking
        case .done: return .happy
        case .failed: return .idle
        case .idle: return .sleeping
        }
    }
}

/// Nevi at a laptop. Whenever new words arrive in the HUD, it types: a burst of key
/// taps roughly as long as the text that just appeared, then it rests and waits.
struct TypingNevi: View {
    var mood: Mascot.Mood
    var text: String
    @State private var typingUntil = Date.distantPast

    var body: some View {
        TimelineView(.animation) { context in
            let now = context.date
            let t = now.timeIntervalSinceReferenceDate
            let base = LivelyMascot.pose(t: t, mood: mood == .happy ? .idle : .idle, level: 0, hopStart: nil)
            let typing = now < typingUntil
            // Alternate flippers, ~10 key presses a second.
            let beat = t * 10
            let press = CGFloat(abs(sin((beat - floor(beat)) * .pi)))
            let left = typing && Int(beat) % 2 == 0 ? press : 0
            let right = typing && Int(beat) % 2 == 1 ? press : 0
            let bob = typing ? abs(sin(t * 10 * .pi)) * 0.6 : 0
            Mascot(mood: mood == .listening ? .idle : mood, blink: base.blink, beakOpen: typing ? 0.15 : 0,
                   lookDown: mood == .listening || typing ? 1 : 0.4,
                   laptop: true, tapLeft: left, tapRight: right)
                .scaleEffect(x: base.scaleX, y: base.scaleY, anchor: .bottom)
                .offset(y: bob)
        }
        .onChange(of: text) { old, new in
            let added = new.count - old.count
            guard added > 0 else { return }
            let now = Date()
            // About 18 characters a second, never running more than 3 s behind.
            typingUntil = min(max(typingUntil, now).addingTimeInterval(Double(added) / 18), now.addingTimeInterval(3))
        }
    }
}
