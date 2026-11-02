import Foundation

/// Drops segments Whisper is known to invent on silence or music: subtitle credits,
/// "thanks for watching" outros and their Persian equivalents. These come from its
/// training data (YouTube captions), not from the audio.
public enum HallucinationFilter {
    static let patterns: [String] = [
        "زیرنویس", "زیر نویس", "ترجمه و زیرنویس", "تهیه شده توسط", "سابسکرایب", "ساب‌سکرایب",
        "کانال ما را دنبال کنید", "لایک و سابسکرایب", "ممنون که تماشا کردید", "متشکرم که تماشا کردید",
        "amara.org", "subtitles by", "thanks for watching", "thank you for watching",
    ]

    /// 1–4 characters repeated 6+ times in a row ("یدیدیدیدید…"): a decoding loop.
    static let loopRegex = try! NSRegularExpression(pattern: "(.{1,4})\\1{6,}")

    public static func isHallucination(_ text: String) -> Bool {
        let t = text.lowercased()
        if patterns.contains(where: { t.contains($0) }) { return true }
        if loopRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { return true }
        // The decoding prompt echoed back instead of transcribed speech.
        if text.contains("نگارش درست") || text.contains("علائم نگارشی") { return true }
        return false
    }

    /// Removes hallucinated segments, plus exact repeats of the previous segment
    /// (a common loop pattern).
    public static func clean(_ segments: [TranscriptSegment]) -> [TranscriptSegment] {
        var out: [TranscriptSegment] = []
        for seg in segments {
            if isHallucination(seg.text) { continue }
            if let last = out.last, last.text == seg.text, seg.text.count > 3 { continue }
            out.append(seg)
        }
        return out
    }
}
