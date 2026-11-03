import AppKit
import CoreGraphics
import Foundation

/// Single-modifier dictation trigger (Right ⌥, Fn/🌐, Right ⌘) via a CGEventTap.
/// Carbon hotkeys (KeyboardShortcuts) can't do these.
///
/// - Quick tap (released < `holdThreshold`, no other key): `onToggle`.
/// - Hold (≥ `holdThreshold`): `onHoldStart`, then `onHoldEnd` on release.
/// - Pressing any other key while the modifier is down means it's being used as a normal
///   modifier (e.g. ⌥→), so nothing fires; a hold already started is cancelled via `onCancel`.
///
/// Requires the Accessibility permission (same as typing).
@MainActor
public final class ModifierHotkey {
    public enum Key: String, CaseIterable, Identifiable, Sendable {
        case rightOption, fn, rightCommand
        public var id: String { rawValue }
        public var displayName: String {
            switch self {
            case .rightOption: return "Right ⌥ Option"
            case .fn: return "Fn / 🌐"
            case .rightCommand: return "Right ⌘ Command"
            }
        }
        public var publicKeyCode: Int64 { keyCode }
        var keyCode: Int64 {
            switch self {
            case .rightOption: return 61
            case .fn: return 63
            case .rightCommand: return 54
            }
        }
        /// Device-specific flag bit for the right-hand key (from IOLLEvent.h), or the Fn mask.
        var flagBit: UInt64 {
            switch self {
            case .rightOption: return 0x40       // NX_DEVICERALTKEYMASK
            case .fn: return CGEventFlags.maskSecondaryFn.rawValue
            case .rightCommand: return 0x10      // NX_DEVICERCMDKEYMASK
            }
        }
    }

    public var key: Key
    public var holdThreshold: TimeInterval = 0.3
    public var onToggle: (() -> Void)?
    public var onHoldStart: (() -> Void)?
    public var onHoldEnd: (() -> Void)?
    public var onCancel: (() -> Void)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var isDown = false
    private var usedAsModifier = false
    private var holdStarted = false
    private var holdTimer: Timer?
    private var wakeObserver: NSObjectProtocol?

    public init(key: Key) {
        self.key = key
    }

    public var isRunning: Bool { tap != nil }

    @discardableResult
    public func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<ModifierHotkey>.fromOpaque(refcon).takeUnretainedValue()
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                let flags = event.flags.rawValue
                MainActor.assumeIsolated { monitor.handle(type: type, keyCode: keyCode, flags: flags) }
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon)
        else { return false }
        self.tap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        // The system can disable taps (timeouts, sleep); re-enable on wake.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let tap = self?.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            }
        }
        return true
    }

    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        tap = nil
        runLoopSource = nil
        wakeObserver = nil
        reset()
    }

    private func reset() {
        holdTimer?.invalidate()
        holdTimer = nil
        isDown = false
        usedAsModifier = false
        holdStarted = false
    }

    private func handle(type: CGEventType, keyCode: Int64, flags: UInt64) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .keyDown:
            guard isDown else { return }
            usedAsModifier = true
            holdTimer?.invalidate()
            if holdStarted {
                holdStarted = false
                onCancel?()
            }
        case .flagsChanged:
            guard keyCode == key.keyCode else {
                // Another modifier changed while ours is down: it's a combo.
                if isDown { usedAsModifier = true; holdTimer?.invalidate() }
                return
            }
            let pressed = flags & key.flagBit != 0
            if pressed, !isDown {
                isDown = true
                usedAsModifier = false
                holdStarted = false
                holdTimer = Timer.scheduledTimer(withTimeInterval: holdThreshold, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.isDown, !self.usedAsModifier else { return }
                        self.holdStarted = true
                        self.onHoldStart?()
                    }
                }
            } else if !pressed, isDown {
                holdTimer?.invalidate()
                let wasHold = holdStarted
                let wasCombo = usedAsModifier
                reset()
                if wasHold { onHoldEnd?() } else if !wasCombo { onToggle?() }
            }
        default:
            break
        }
    }
}
