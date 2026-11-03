import Foundation

/// Turns transcript segments into readable subtitle cues (SRT / WebVTT):
/// ≤ 42 characters per line, ≤ 2 lines, 1–6 seconds each, broken at punctuation
/// and pauses. Uses word timings when available, otherwise spreads a segment's
/// duration over its words by length.
public enum SubtitleBuilder {
    public struct Cue: Equatable, Sendable {
        public var start: TimeInterval
        public var end: TimeInterval
        public var lines: [String]
    }

    public struct Options: Sendable {
        public var maxLineLength = 42
        public var maxLines = 2
        public var maxDuration: TimeInterval = 6
        public var minDuration: TimeInterval = 1
        public init() {}
    }

    public static func cues(from segments: [TranscriptSegment], options: Options = Options()) -> [Cue] {
        let words = segments.flatMap(timedWords)
        var cues: [Cue] = []
        var current: [TranscriptWord] = []

        func flush() {
            guard let first = current.first, let last = current.last else { return }
            cues.append(Cue(start: first.start, end: last.end,
                            lines: wrap(current.map(\.text), maxLength: options.maxLineLength, maxLines: options.maxLines)))
            current.removeAll()
        }

        let maxChars = options.maxLineLength * options.maxLines
        for (i, word) in words.enumerated() {
            if let first = current.first {
                let text = (current.map(\.text) + [word.text]).joined(separator: " ")
                let gap = word.start - (current.last?.end ?? word.start)
                if text.count > maxChars || word.end - first.start > options.maxDuration || gap > 0.8 {
                    flush()
                }
            }
            current.append(word)
            // Prefer to end a cue at sentence punctuation once it has some substance.
            if let lastChar = word.text.last, ".!?؟".contains(lastChar),
               current.map(\.text).joined(separator: " ").count > 15, i < words.count - 1 {
                flush()
            }
        }
        flush()

        // Enforce minimum duration without overlapping the next cue.
        for i in cues.indices {
            let nextStart = i + 1 < cues.count ? cues[i + 1].start : .greatestFiniteMagnitude
            if cues[i].end - cues[i].start < options.minDuration {
                cues[i].end = min(cues[i].start + options.minDuration, nextStart - 0.05)
            }
            cues[i].end = max(cues[i].end, cues[i].start + 0.3)
            if i + 1 < cues.count { cues[i].end = min(cues[i].end, cues[i + 1].start) }  // never overlap
        }
        return cues
    }

    /// Words with timing: real ones if present, otherwise interpolated by character count.
    static func timedWords(_ segment: TranscriptSegment) -> [TranscriptWord] {
        if let words = segment.words, !words.isEmpty {
            return words.map { TranscriptWord(start: $0.start, end: $0.end, text: $0.text.trimmingCharacters(in: .whitespaces)) }
                .filter { !$0.text.isEmpty }
        }
        let parts = segment.text.split(separator: " ").map(String.init)
        let total = max(1, parts.reduce(0) { $0 + $1.count + 1 })
        let duration = max(0.1, segment.end - segment.start)
        var t = segment.start
        return parts.map { part in
            let d = duration * Double(part.count + 1) / Double(total)
            defer { t += d }
            return TranscriptWord(start: t, end: t + d, text: part)
        }
    }

    static func wrap(_ words: [String], maxLength: Int, maxLines: Int) -> [String] {
        let full = words.joined(separator: " ")
        if full.count <= maxLength { return [full] }
        // Two balanced lines: split at the word boundary closest to the middle.
        var best = 1, bestDiff = Int.max
        for i in 1 ..< words.count {
            let a = words[..<i].joined(separator: " ").count
            let b = words[i...].joined(separator: " ").count
            let diff = abs(a - b)
            if diff < bestDiff { bestDiff = diff; best = i }
        }
        return [words[..<best].joined(separator: " "), words[best...].joined(separator: " ")]
    }

    // MARK: - Formats

    public static func srt(_ cues: [Cue]) -> String {
        cues.enumerated().map { i, cue in
            "\(i + 1)\n\(time(cue.start, separator: ",")) --> \(time(cue.end, separator: ","))\n\(cue.lines.map(rtlFix).joined(separator: "\n"))\n"
        }.joined(separator: "\n")
    }

    public static func vtt(_ cues: [Cue]) -> String {
        "WEBVTT\n\n" + cues.map { cue in
            "\(time(cue.start, separator: ".")) --> \(time(cue.end, separator: "."))\n\(cue.lines.map(rtlFix).joined(separator: "\n"))\n"
        }.joined(separator: "\n")
    }

    static func time(_ t: TimeInterval, separator: String) -> String {
        let ms = Int((max(0, t) * 1000).rounded())
        return String(format: "%02d:%02d:%02d\(separator)%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }

    /// Persian lines: a right-to-left mark after trailing punctuation keeps it at the
    /// visual end in players that don't detect direction well.
    static func rtlFix(_ line: String) -> String {
        guard PersianNormalizer.containsPersian(line) else { return line }
        return "\u{200F}" + line + "\u{200F}"
    }
}
