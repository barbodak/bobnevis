@testable import BobnevisCore
import XCTest

final class TinyASRTests: XCTestCase {
    @MainActor
    func testInstallationRequiresEveryAssetAndMarker() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = ModelStore(baseURL: base)
        let model = ModelCatalog.tinyASR
        XCTAssertEqual(store.allModels.filter { $0.engine == .tinyASR }, [model])
        XCTAssertEqual(ModelCatalog.defaultModel.engine, .whisperKit)
        XCTAssertTrue(EngineFactory.make(model.engine) is TinyASREngine)
        let folder = store.folder(for: model)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in TinyASRPack.files {
            let path = folder.appendingPathComponent(file.name)
            try Data().write(to: path)
            let handle = try FileHandle(forWritingTo: path)
            try handle.truncate(atOffset: UInt64(file.size))
            try handle.close()
        }
        store.refreshInstalled()
        XCTAssertFalse(store.isInstalled(model))
        try Data().write(to: folder.appendingPathComponent(ModelStore.completeMarker))
        store.refreshInstalled()
        XCTAssertTrue(store.isInstalled(model))
        try Data().write(to: folder.appendingPathComponent("fa.tzf.gz"))
        store.refreshInstalled()
        XCTAssertFalse(store.isInstalled(model))
        try store.delete(model)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testWordTimesSurviveSegmentationNormalizationAndShifting() throws {
        let words = [
            TranscriptWord(start: 0.1, end: 0.5, text: "سلام"),
            TranscriptWord(start: 0.5, end: 1, text: "علي؟"),
            TranscriptWord(start: 1.1, end: 1.6, text: "بله"),
            TranscriptWord(start: 2.5, end: 3, text: "ممنون")
        ]
        let segments = TinyASREngine.segments(words)
        XCTAssertEqual(segments.count, 3)
        XCTAssertEqual(segments.flatMap { $0.words ?? [] }, words)
        let first = PersianNormalizer().normalize(try XCTUnwrap(segments.first)).shifted(by: 4)
        XCTAssertEqual(first.text, "سلام علی؟")
        XCTAssertEqual(first.words?.last, TranscriptWord(start: 4.5, end: 5, text: "علی؟"))
        XCTAssertEqual(SubtitleBuilder.cues(from: [first]).first?.start, 4.1)
    }

    func testNativeRecognitionAndStream() async throws {
        guard let path = ProcessInfo.processInfo.environment["BOBNEVIS_TINYASR_TEST_MODELS"] else {
            throw XCTSkip("Set BOBNEVIS_TINYASR_TEST_MODELS to a downloaded TinyASR directory.")
        }
        let engine = TinyASREngine()
        let folder = URL(fileURLWithPath: path)
        for asset in TinyASRPack.files {
            XCTAssertTrue(try asset.valid(folder.appendingPathComponent(asset.name)))
        }
        try await engine.load(model: ModelCatalog.tinyASR, from: folder)
        let url = try XCTUnwrap(Bundle.module.url(forResource: "hello.wav", withExtension: nil, subdirectory: "Fixtures"))
        let audio = try await AudioDecoder.decode(url: url)
        let result = try await engine.transcribeChunked(samples: audio, language: .english, progress: nil)
        XCTAssertTrue(result.text.lowercased().contains("hello"), result.text)
        let stream = try await engine.makeStream(language: .english, initialAudio: audio)
        var segments = [TranscriptSegment]()
        for start in stride(from: 0, to: audio.count, by: 6400) {
            let update = try await stream.push(Array(audio[start..<min(audio.count, start + 6400)]), final: false)
            segments += update.confirmed
        }
        let final = try await stream.push([], final: true)
        segments += final.confirmed
        XCTAssertTrue(final.tentative.isEmpty)
        XCTAssertTrue(segments.flatMap { $0.words ?? [] }.contains { $0.text.lowercased().contains("hello") })
        let silence = try await engine.transcribeChunked(samples: Array(repeating: 0, count: 32_000),
                                                         language: .auto, progress: nil)
        XCTAssertTrue(silence.segments.isEmpty)
        await engine.unload()
        let loaded = await engine.loadedModelID
        XCTAssertNil(loaded)
    }
}
