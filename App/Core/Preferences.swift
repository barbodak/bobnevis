import BobnevisCore
import AppKit
import Foundation
import SwiftUI

/// UserDefaults keys and defaults. Views use @AppStorage(Prefs.Key.x); services
/// read through the static accessors.
enum Prefs {
    enum Key {
        static let language = "language"
        static let silenceTimeout = "silenceTimeout"          // seconds, 0 = off
        static let fixHalfSpaces = "fixHalfSpaces"
        static let persianDigits = "persianDigits"
        static let typeTentative = "typeTentative"            // type words before they're confirmed
        static let holdToTalk = "holdToTalk"
        static let onboardingDone = "onboardingDone"
        static let showInMenuBar = "showInMenuBar"
        static let saveDictations = "saveDictations"
        static let playSounds = "playSounds"
        /// "none" or a ModifierHotkey.Key raw value (rightOption, fn, rightCommand).
        static let modifierTrigger = "modifierTrigger"
        static let transcriptTypeface = "transcriptTypeface"
        static let transcriptWeight = "transcriptWeight"
        static let transcriptSize = "transcriptSize"
        static let appLanguage = "appLanguage"            // "fa" or "en"
        static let appearance = "appearance"              // system / light / dark
        static let autoSaveSubtitles = "autoSaveSubtitles"
        static let recordingSource = "recordingSource"    // mic / system / both
        /// System audio from one app only (its bundle ID; empty = everything the Mac plays).
        static let recordingAppBundleID = "recordingAppBundleID"
        static let recordingAppName = "recordingAppName"
        /// Transcribe while recording in projects (off: record now, transcribe when it ends).
        static let liveTranscription = "liveTranscription"
        static let titlePrompt = "titlePrompt"
    }

    /// Applies the UI language before any localized string is loaded (called first thing
    /// at launch). Farsi is the default; the layout follows (right-to-left).
    static func applyAppLanguage() {
        let lang = UserDefaults.standard.string(forKey: Key.appLanguage) ?? "fa"
        let d = UserDefaults.standard
        d.set([lang], forKey: "AppleLanguages")
        // Normal Mac layout (sidebar left, standard controls) in both languages; only
        // Persian text itself is right-to-left. Farsi uses Iranian formatting.
        d.removeObject(forKey: "AppleTextDirection")
        d.removeObject(forKey: "NSForceRightToLeftWritingDirection")
        if lang == "fa" {
            d.set("fa_IR", forKey: "AppleLocale")
        } else {
            d.removeObject(forKey: "AppleLocale")
        }
    }

    static var uiLocale: Locale { isFarsiUI ? Locale(identifier: "fa_IR") : Locale.current }
    static var uiLayoutDirection: LayoutDirection { .leftToRight }

    /// "system", "light" or "dark".
    static func applyAppearance() {
        switch UserDefaults.standard.string(forKey: Key.appearance) ?? "system" {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    static var isFarsiUI: Bool {
        (UserDefaults.standard.string(forKey: Key.appLanguage) ?? "fa") == "fa"
    }

    static func register() {
        UserDefaults.standard.register(defaults: [
            Key.language: SpokenLanguage.persian.rawValue,
            Key.silenceTimeout: 0.0,
            Key.fixHalfSpaces: true,
            Key.persianDigits: true,
            Key.typeTentative: true,
            Key.holdToTalk: true,
            Key.onboardingDone: false,
            Key.showInMenuBar: true,
            Key.liveTranscription: false,
            Key.saveDictations: true,
            Key.playSounds: true,
            Key.modifierTrigger: "none",
            Key.transcriptTypeface: "vazirmatn",
            Key.transcriptWeight: "light",
            Key.transcriptSize: 17.0,
        ])
    }

    private static var d: UserDefaults { .standard }

    static var language: SpokenLanguage {
        SpokenLanguage(rawValue: d.string(forKey: Key.language) ?? "") ?? .persian
    }

    static var silenceTimeout: TimeInterval? {
        let v = d.double(forKey: Key.silenceTimeout)
        return v > 0 ? v : nil
    }

    static var typeTentative: Bool { d.bool(forKey: Key.typeTentative) }
    static var holdToTalk: Bool { d.bool(forKey: Key.holdToTalk) }
    static var saveDictations: Bool { d.bool(forKey: Key.saveDictations) }

    static func normalizer(isolateLatin: Bool) -> PersianNormalizer {
        PersianNormalizer(options: .init(
            fixCharacters: true,
            fixHalfSpaces: d.bool(forKey: Key.fixHalfSpaces),
            persianDigits: d.bool(forKey: Key.persianDigits),
            isolateLatinRuns: isolateLatin))
    }
}
