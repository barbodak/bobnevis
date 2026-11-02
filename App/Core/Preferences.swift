import BobnevisCore
import Foundation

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
            Key.saveDictations: true,
            Key.playSounds: true,
            Key.modifierTrigger: "rightOption",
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
