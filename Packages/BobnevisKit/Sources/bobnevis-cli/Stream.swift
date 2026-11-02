import BobnevisCore
import Foundation

/// `stream FILE`: replays a file through the live pipeline in real time and prints
/// each update with its timestamp, to measure live-dictation latency and quality.
enum StreamSim {
    static func run(engine: TranscriptionEngine, file: URL, language: SpokenLanguage, speed: Double) async throws {
        let samples = try await AudioDecoder.decode(url: file)
        let source = SimulatedAudioSource(samples: samples, speed: speed)
        let session = LiveTranscriptionSession(engine: engine, configuration: .init(language: language), source: source)
        let start = Date()
        let printer = UpdatePrinter(start: start)
        session.onUpdate = { u in printer.show(u) }
        try session.start()
        while !source.finished { try await Task.sleep(for: .milliseconds(100)) }
        let stopAt = Date()
        let final = await session.stop()
        let tail = Date().timeIntervalSince(stopAt)
        print("\nFINAL (\(String(format: "%.2f", tail))s after audio ended):\n\(PersianNormalizer().normalize(final.text))")
        print(String(format: "updates %d · first text after %.1fs · audio %.1fs",
                     printer.count, printer.firstTextAt ?? -1, AudioDecoder.duration(ofSamples: samples.count) / speed))
    }
}

final class UpdatePrinter: @unchecked Sendable {
    let start: Date
    var last = ""
    var count = 0
    var firstTextAt: Double?
    init(start: Date) { self.start = start }
    func show(_ u: LiveUpdate) {
        let text = u.fullText
        guard text != last else { return }
        last = text
        count += 1
        let t = Date().timeIntervalSince(start)
        if firstTextAt == nil, !text.isEmpty { firstTextAt = t }
        print(String(format: "[%5.1fs] ", t) + u.confirmed + (u.tentative.isEmpty ? "" : "  ⟨" + u.tentative + "⟩"))
    }
}
