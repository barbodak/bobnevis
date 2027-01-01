import Foundation

/// Cleans up raw speech-to-text output for Persian.
///
/// - Arabic Yeh/Kaf (ي ك) → Persian (ی ک), Arabic digits → Persian digits (optional)
/// - Zero-width non-joiner (نیم‌فاصله) after the prefixes «می» / «نمی» and before
///   common suffixes («ها», «های», «ام», «ای», «تر», «ترین») when they were written
///   detached with a space
/// - Collapses whitespace, removes spaces before punctuation
/// - Optionally wraps Latin runs in Unicode first-strong isolates so mixed
///   Farsi/English text keeps English words where they were spoken.
public struct PersianNormalizer: Sendable {
    public struct Options: Sendable, Equatable {
        public var fixCharacters = true
        public var fixHalfSpaces = true
        public var persianDigits = false
        public var isolateLatinRuns = false

        public init(fixCharacters: Bool = true, fixHalfSpaces: Bool = true,
                    persianDigits: Bool = false, isolateLatinRuns: Bool = false) {
            self.fixCharacters = fixCharacters
            self.fixHalfSpaces = fixHalfSpaces
            self.persianDigits = persianDigits
            self.isolateLatinRuns = isolateLatinRuns
        }
    }

    public static let zwnj = "\u{200C}"
    static let fsi = "\u{2068}"  // first strong isolate
    static let pdi = "\u{2069}"  // pop directional isolate

    public var options: Options

    public init(options: Options = Options()) {
        self.options = options
    }

    public func normalize(_ input: String) -> String {
        var text = input
        if options.fixCharacters {
            text = Self.fixCharacters(text)
        }
        text = Self.fixSpacing(text)
        if options.fixHalfSpaces {
            text = Self.fixHalfSpaces(text)
        }
        if options.persianDigits {
            text = Self.toPersianDigits(text)
        }
        if options.isolateLatinRuns, Self.containsPersian(text) {
            text = Self.isolateLatinRuns(text)
        }
        return text
    }

    /// Preserve timing and speaker metadata when cleaning text for playback and subtitles.
    public func normalize(_ segment: TranscriptSegment) -> TranscriptSegment {
        var result = segment
        result.text = normalize(segment.text)
        if let words = segment.words {
            result.words = words.map {
                TranscriptWord(start: $0.start, end: $0.end, text: normalize($0.text))
            }
        }
        return result
    }

    // MARK: - Steps

    static let characterMap: [Character: Character] = [
        "ي": "ی", "ى": "ی", "ك": "ک", "ۀ": "هٔ", "ە": "ه",
    ]

    static func fixCharacters(_ s: String) -> String {
        String(s.map { characterMap[$0] ?? $0 })
            .replacingOccurrences(of: "\u{0640}", with: "") // tatweel
    }

    static func fixSpacing(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        // No space before punctuation, Persian or Latin.
        t = t.replacingOccurrences(of: " +([،؛؟.!?:,;])", with: "$1", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func fixHalfSpaces(_ s: String) -> String {
        var t = s
        // Prefixes: «می خواهم» → «می‌خواهم», «نمی شود» → «نمی‌شود».
        t = t.replacingOccurrences(
            of: "(^|[\\s\\u200C«(\"'])(ن?می) +(?=[\\u0600-\\u06FF])",
            with: "$1$2\(zwnj)", options: .regularExpression)
        // Suffixes: «کتاب ها» → «کتاب‌ها», «بزرگ تر» → «بزرگ‌تر».
        t = t.replacingOccurrences(
            of: "([\\u0600-\\u06FF]) +(ها|های|هایی|هایم|هایت|هایش|تر|ترین)(?=$|[\\s\\u200C،؛؟.!?:)»\"'])",
            with: "$1\(zwnj)$2", options: .regularExpression)
        // Collapse duplicated/adjacent joiners and joiner+space.
        t = t.replacingOccurrences(of: "\u{200C}+", with: zwnj, options: .regularExpression)
        t = t.replacingOccurrences(of: " ?\u{200C} ?", with: zwnj, options: .regularExpression)
        return t
    }

    static func toPersianDigits(_ s: String) -> String {
        let latin = Array("0123456789"), arabic = Array("٠١٢٣٤٥٦٧٨٩"), persian = Array("۰۱۲۳۴۵۶۷۸۹")
        return String(s.map { c in
            if let i = latin.firstIndex(of: c) { return persian[i] }
            if let i = arabic.firstIndex(of: c) { return persian[i] }
            return c
        })
    }

    public static func containsPersian(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0xFB50...0xFEFF).contains($0.value) }
    }

    /// Wraps each run of Latin words (including inner spaces, digits, dots and
    /// hyphens, e.g. "Claude Code", "Xcode 16.2") in FSI…PDI. Trailing punctuation
    /// stays outside the isolate.
    static func isolateLatinRuns(_ s: String) -> String {
        let pattern = "[A-Za-z][A-Za-z0-9]*(?:[ .\\-_/+#][A-Za-z0-9]+)*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            result += fsi + ns.substring(with: match.range) + pdi
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    /// Removes bidi control characters we may have inserted (for plain-text targets).
    public static func stripBidiControls(_ s: String) -> String {
        s.replacingOccurrences(of: "[\\u2066-\\u2069\\u200E\\u200F]", with: "", options: .regularExpression)
    }
}
