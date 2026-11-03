import BobnevisCore
import Foundation

/// Accuracy benchmark: word and character error rate against reference transcripts
/// (FLEURS-style TSV: id \t file.wav \t raw text \t normalized text …).
enum Bench {
    struct Sample {
        let file: URL
        let reference: String
    }

    static func loadSamples(tsv: URL, wavDir: URL, limit: Int) throws -> [Sample] {
        let text = try String(contentsOf: tsv, encoding: .utf8)
        var samples: [Sample] = []
        for line in text.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 3 else { continue }
            let file = wavDir.appendingPathComponent(String(cols[1]))
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            samples.append(Sample(file: file, reference: String(cols[2])))
            if samples.count >= limit { break }
        }
        return samples
    }

    /// Normalization for scoring only: Persian letters, no punctuation, ZWNJ → space,
    /// Persian digits, collapsed spaces. Keeps the comparison about words, not style.
    static func scoringForm(_ s: String) -> String {
        var t = PersianNormalizer(options: .init(fixCharacters: true, fixHalfSpaces: false, persianDigits: true)).normalize(s)
        t = t.replacingOccurrences(of: "[\\u200C\\u200F\\u200E]", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "[\\p{P}\\p{S}]", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "[\\u064B-\\u065F\\u0670]", with: "", options: .regularExpression) // diacritics
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func editDistance<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0 ... b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1 ... a.count {
            cur[0] = i
            for j in 1 ... b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }

    static func run(engine: TranscriptionEngine, samples: [Sample], label: String, outDir: URL) async throws {
        var wordErrors = 0, words = 0, charErrors = 0, chars = 0
        var audioSeconds = 0.0, computeSeconds = 0.0
        var lines: [String] = []
        for (i, sample) in samples.enumerated() {
            let audio = try await AudioDecoder.decode(url: sample.file)
            let t0 = Date()
            let transcript = ProcessInfo.processInfo.environment["BOBNEVIS_CHUNKED"] == "1"
                ? try await engine.transcribeChunked(samples: audio, language: .persian, progress: nil)
                : try await engine.transcribe(samples: audio, language: .persian, progress: nil)
            computeSeconds += Date().timeIntervalSince(t0)
            audioSeconds += AudioDecoder.duration(ofSamples: audio.count)

            let ref = scoringForm(sample.reference)
            let hyp = scoringForm(transcript.text)
            let rw = ref.split(separator: " ").map(String.init)
            let hw = hyp.split(separator: " ").map(String.init)
            let we = editDistance(rw, hw)
            let rc = Array(ref.replacingOccurrences(of: " ", with: ""))
            let hc = Array(hyp.replacingOccurrences(of: " ", with: ""))
            let ce = editDistance(rc, hc)
            wordErrors += we; words += rw.count
            charErrors += ce; chars += rc.count
            let entry: [String: Any] = ["file": sample.file.lastPathComponent, "ref": sample.reference,
                                        "hyp": transcript.text, "wer": rw.isEmpty ? 0 : Double(we) / Double(rw.count)]
            if let data = try? JSONSerialization.data(withJSONObject: entry), let s = String(data: data, encoding: .utf8) {
                lines.append(s)
            }
            if (i + 1) % 10 == 0 {
                FileHandle.standardError.write(Data(String(format: "  %d/%d  WER %.1f%%\n", i + 1, samples.count,
                                                           100 * Double(wordErrors) / Double(max(words, 1))).utf8))
            }
        }
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let safe = label.replacingOccurrences(of: "/", with: "_")
        try lines.joined(separator: "\n").write(to: outDir.appendingPathComponent("\(safe).jsonl"), atomically: true, encoding: .utf8)
        let summary = String(format: "%@: n=%d  WER %.2f%%  CER %.2f%%  audio %.0fs  compute %.0fs  speed %.1fx realtime",
                             label, samples.count,
                             100 * Double(wordErrors) / Double(max(words, 1)),
                             100 * Double(charErrors) / Double(max(chars, 1)),
                             audioSeconds, computeSeconds, audioSeconds / max(computeSeconds, 0.001))
        print(summary)
        let summaryFile = outDir.appendingPathComponent("summary.txt")
        let existing = (try? String(contentsOf: summaryFile, encoding: .utf8)) ?? ""
        try (existing + summary + "\n").write(to: summaryFile, atomically: true, encoding: .utf8)
    }
}
