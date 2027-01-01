@testable import BobnevisCore
@testable import BobnevisDictation
import XCTest

final class PersianNormalizerTests: XCTestCase {
    let normalizer = PersianNormalizer()

    func testArabicLettersBecomePersian() {
        XCTAssertEqual(normalizer.normalize("علي كتاب"), "علی کتاب")
    }

    func testPrefixHalfSpace() {
        XCTAssertEqual(normalizer.normalize("من می خواهم"), "من می‌خواهم")
        XCTAssertEqual(normalizer.normalize("نمی شود"), "نمی‌شود")
    }

    func testSuffixHalfSpace() {
        XCTAssertEqual(normalizer.normalize("کتاب ها را"), "کتاب‌ها را")
        XCTAssertEqual(normalizer.normalize("بزرگ تر است."), "بزرگ‌تر است.")
    }

    func testDoesNotTouchStandaloneWords() {
        XCTAssertEqual(normalizer.normalize("هوا خوب است"), "هوا خوب است")
    }

    func testSpacingBeforePunctuation() {
        XCTAssertEqual(normalizer.normalize("سلام ، خوبی ؟"), "سلام، خوبی؟")
    }

    func testIsolatesLatinRuns() {
        var options = PersianNormalizer.Options()
        options.isolateLatinRuns = true
        let out = PersianNormalizer(options: options).normalize("این PDF را باز کن")
        XCTAssertEqual(out, "این \u{2068}PDF\u{2069} را باز کن")
        XCTAssertEqual(PersianNormalizer.stripBidiControls(out), "این PDF را باز کن")
    }

    func testPureEnglishGetsNoIsolates() {
        var options = PersianNormalizer.Options()
        options.isolateLatinRuns = true
        XCTAssertEqual(PersianNormalizer(options: options).normalize("Hello world"), "Hello world")
    }
}

final class TypingDiffTests: XCTestCase {
    func testAppendOnly() {
        XCTAssertEqual(TypingEdit.between(typed: "سلام", target: "سلام دنیا"), TypingEdit(deleteCount: 0, insert: " دنیا"))
    }

    func testRevisesTail() {
        XCTAssertEqual(TypingEdit.between(typed: "من می خواهم", target: "من می‌خواهم"),
                       TypingEdit(deleteCount: 6, insert: "\u{200C}خواهم"))
    }

    func testNoChange() {
        XCTAssertTrue(TypingEdit.between(typed: "abc", target: "abc").isEmpty)
    }
}

final class AudioDecoderTests: XCTestCase {
    func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    }

    func assertPlausibleSpeech(_ samples: [Float], file: StaticString = #filePath, line: UInt = #line) {
        let seconds = AudioDecoder.duration(ofSamples: samples.count)
        XCTAssertGreaterThan(seconds, 1.5, file: file, line: line)
        XCTAssertLessThan(seconds, 6, file: file, line: line)
        XCTAssertGreaterThan(samples.map(abs).max() ?? 0, 0.05, "should not be silent", file: file, line: line)
    }

    func testWav() async throws {
        assertPlausibleSpeech(try await AudioDecoder.decode(url: fixture("hello.wav")))
    }

    func testM4A() async throws {
        assertPlausibleSpeech(try await AudioDecoder.decode(url: fixture("hello.m4a")))
    }

    func testOggOpus() async throws {
        let ogg = try await AudioDecoder.decode(url: fixture("hello.ogg"))
        let wav = try await AudioDecoder.decode(url: fixture("hello.wav"))
        assertPlausibleSpeech(ogg)
        XCTAssertEqual(Double(ogg.count), Double(wav.count), accuracy: AudioDecoder.sampleRate * 0.1)
    }
}

final class HallucinationFilterTests: XCTestCase {
    func testDropsLoopsAndCredits() {
        XCTAssertTrue(HallucinationFilter.isHallucination("نیم‌یدیدیدیدیدیدیدیدیدید"))
        XCTAssertTrue(HallucinationFilter.isHallucination("زیرنویس توسط امیر"))
        XCTAssertTrue(HallucinationFilter.isHallucination("این یک متن فارسی با نگارش درست است"))
        XCTAssertFalse(HallucinationFilter.isHallucination("سلام، امروز هوا خیلی خوب است."))
        XCTAssertFalse(HallucinationFilter.isHallucination("hahaha no"))
    }

    func testKeepsGenuineRepeatButCollapsesLoops() {
        let seg = { (t: String) in TranscriptSegment(start: 0, end: 1, text: t) }
        // Said twice on purpose: keep both.
        XCTAssertEqual(HallucinationFilter.clean([seg("ممنونم"), seg("ممنونم"), seg("خداحافظ")]).count, 3)
        // Decoding loop: collapse.
        let loop = HallucinationFilter.clean([seg("ممنونم"), seg("ممنونم"), seg("ممنونم"), seg("ممنونم"), seg("خداحافظ")])
        XCTAssertEqual(loop.map(\.text), ["ممنونم", "خداحافظ"])
    }
}

final class SpeechChunkerTests: XCTestCase {
    func testCutsAtPausesUnder30Seconds() {
        // 70 s of "speech" (noise) with 0.8 s pauses every 7 s.
        let sr = 16_000
        var samples: [Float] = []
        for i in 0 ..< 10 {
            samples += (0 ..< 7 * sr).map { _ in Float.random(in: -0.3 ... 0.3) }
            if i < 9 { samples += [Float](repeating: 0, count: Int(0.8 * Double(sr))) }
        }
        let chunks = SpeechChunker.chunks(for: samples)
        XCTAssertGreaterThan(chunks.count, 2)
        XCTAssertEqual(chunks.first?.start, 0)
        XCTAssertEqual(chunks.last?.end, samples.count)
        for (a, b) in zip(chunks, chunks.dropFirst()) { XCTAssertEqual(a.end, b.start) }
        for c in chunks { XCTAssertLessThanOrEqual(Double(c.end - c.start) / Double(sr), 29.1) }
        // Cuts land in silence.
        for c in chunks.dropLast() { XCTAssertEqual(samples[c.end], 0) }
    }

    func testShortAudioIsOneChunk() {
        XCTAssertEqual(SpeechChunker.chunks(for: [Float](repeating: 0.1, count: 16_000 * 10)).count, 1)
    }
}

final class SubtitleBuilderTests: XCTestCase {
    func testCuesRespectLimits() {
        let text = (1 ... 40).map { "کلمه\($0)" }.joined(separator: " ")
        let cues = SubtitleBuilder.cues(from: [TranscriptSegment(start: 0, end: 20, text: text)])
        XCTAssertGreaterThan(cues.count, 2)
        for cue in cues {
            XCTAssertLessThanOrEqual(cue.lines.count, 2)
            XCTAssertLessThanOrEqual(cue.end - cue.start, 6.01)
            for line in cue.lines { XCTAssertLessThanOrEqual(line.count, 50) }
        }
        for (a, b) in zip(cues, cues.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start + 0.001) }
    }

    func testSRTFormat() {
        let srt = SubtitleBuilder.srt([.init(start: 1.5, end: 3.25, lines: ["Hello"])])
        XCTAssertEqual(srt, "1\n00:00:01,500 --> 00:00:03,250\nHello\n")
    }

    func testUsesWordTimings() {
        let words = [TranscriptWord(start: 0, end: 0.5, text: "سلام."), TranscriptWord(start: 5, end: 5.5, text: "خوبی؟")]
        let cues = SubtitleBuilder.cues(from: [TranscriptSegment(start: 0, end: 6, text: "سلام. خوبی؟", words: words)])
        XCTAssertEqual(cues.count, 2) // the 4.5 s pause splits them
        XCTAssertEqual(cues[1].start, 5)
    }
}

final class VideoDecodingTests: XCTestCase {
    func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    }

    func testMP4ViaAVFoundation() async throws {
        let samples = try await AudioDecoder.decode(url: fixture("hello.mp4"))
        XCTAssertGreaterThan(AudioDecoder.duration(ofSamples: samples.count), 1.5)
    }

    func testMKVViaFFmpeg() async throws {
        try XCTSkipIf(FFmpeg.path == nil, "ffmpeg not installed")
        let samples = try await AudioDecoder.decode(url: fixture("hello.mkv"))
        XCTAssertGreaterThan(AudioDecoder.duration(ofSamples: samples.count), 1.5)
        XCTAssertGreaterThan(samples.map(abs).max() ?? 0, 0.05)
    }
}

final class MixedAudioSourceTests: XCTestCase {
    final class FakeSource: AudioSource {
        var onSamples: (@Sendable ([Float], Float) -> Void)?
        func start() throws {}
        func stop() {}
        func send(_ s: [Float]) { onSamples?(s, 0) }
    }

    final class Collector: @unchecked Sendable {
        var samples: [Float] = []
    }

    func testMixesAlignedChunks() throws {
        let a = FakeSource(), b = FakeSource()
        let mix = MixedAudioSource(sources: [a, b])
        let out = Collector()
        mix.onSamples = { s, _ in out.samples += s }
        try mix.start()
        a.send([Float](repeating: 0.1, count: 1600))
        XCTAssertTrue(out.samples.isEmpty, "waits for the other source")
        b.send([Float](repeating: 0.2, count: 1600))
        XCTAssertEqual(out.samples.count, 1600)
        XCTAssertEqual(out.samples[0], tanh(0.3), accuracy: 1e-5)
    }

    func testDoesNotStallWhenOneSourceIsSilent() throws {
        let a = FakeSource(), b = FakeSource()
        let mix = MixedAudioSource(sources: [a, b])
        let out = Collector()
        mix.onSamples = { s, _ in out.samples += s }
        try mix.start()
        a.send([Float](repeating: 0.1, count: 16_000))  // 1 s from the mic, nothing from system
        XCTAssertGreaterThan(out.samples.count, 8_000)
    }
}

@testable import BobnevisTelegram

final class TelegramTests: XCTestCase {
    func testDecodesVoiceUpdate() throws {
        let json = """
        {"ok":true,"result":[{"update_id":5,"message":{"message_id":9,"from":{"id":42,"is_bot":false,"first_name":"Barbod"},
        "chat":{"id":42,"type":"private"},"voice":{"file_id":"abc","file_size":1234,"duration":3,"mime_type":"audio/ogg"}}}]}
        """
        let env = try TelegramBotAPI.decoder.decode(TelegramBotAPI.Envelope<[TelegramBotAPI.Update]>.self, from: Data(json.utf8))
        let msg = try XCTUnwrap(env.result?.first?.message)
        XCTAssertEqual(msg.voice?.fileId, "abc")
        XCTAssertEqual(msg.from?.firstName, "Barbod")
    }

    @MainActor
    func testSplitsLongMessages() {
        let text = String(repeating: "کلمه ", count: 2000)
        let parts = TelegramBotModule.split(text, limit: 4000)
        XCTAssertGreaterThan(parts.count, 2)
        XCTAssertTrue(parts.allSatisfy { $0.count <= 4000 })
    }

    func testPairingStore() {
        let defaults = UserDefaults(suiteName: "test.telegram.\(UUID().uuidString)")!
        let store = TelegramSettingsStore(defaults: defaults)
        let json = #"{"id":7,"first_name":"A"}"#
        let user = try! TelegramBotAPI.decoder.decode(TelegramBotAPI.User.self, from: Data(json.utf8))
        XCTAssertFalse(store.isPaired(7))
        store.pair(user)
        XCTAssertTrue(store.isPaired(7))
        store.unpair(7)
        XCTAssertFalse(store.isPaired(7))
    }
}

final class SpeakerAssignTests: XCTestCase {
    func testAssignsMajorityOverlapSpeaker() {
        let turns = [SpeakerTurn(start: 0, end: 5, speaker: 0), SpeakerTurn(start: 5, end: 12, speaker: 1)]
        let segs = [TranscriptSegment(start: 0, end: 4, text: "a"),
                    TranscriptSegment(start: 4, end: 11, text: "b"),
                    TranscriptSegment(start: 12.5, end: 13, text: "c")]
        let out = SpeakerDetector.assign(turns, to: segs)
        XCTAssertEqual(out.map(\.speaker), [0, 1, 1])
    }
}

final class MLXPipeTests: XCTestCase {
    func testHelperExitStopsReadingAndPreservesBufferedLines() async throws {
        let pipe = Pipe()
        let input = pipe.fileHandleForReading
        let reader = LineReader(handle: input)
        try pipe.fileHandleForWriting.write(contentsOf: Data("ready\n".utf8))
        try pipe.fileHandleForWriting.close()
        let line = await reader.nextLine()
        let eof = await reader.nextLine()
        XCTAssertEqual(line, "ready")
        XCTAssertNil(eof)
        XCTAssertNil(input.readabilityHandler)
    }
}
