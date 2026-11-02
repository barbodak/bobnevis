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

    func testDropsRepeatedSegments() {
        let seg = { (t: String) in TranscriptSegment(start: 0, end: 1, text: t) }
        let out = HallucinationFilter.clean([seg("ممنونم از شما"), seg("ممنونم از شما"), seg("خداحافظ")])
        XCTAssertEqual(out.map(\.text), ["ممنونم از شما", "خداحافظ"])
    }
}
