import BobnevisCore
import Foundation

// Developer tool: download models and transcribe files from the terminal, using
// the same engine, decoder and model folder as the app. Handy for benchmarking.
//
//   swift run -c release bobnevis-cli models
//   swift run -c release bobnevis-cli download openai_whisper-large-v3-v20240930
//   swift run -c release bobnevis-cli transcribe file.ogg [--model VARIANT] [--lang fa|en|auto] [--raw]

@MainActor
func run() async throws {
    var args = Array(CommandLine.arguments.dropFirst())
    guard let command = args.first else {
        print("usage: bobnevis-cli models | download VARIANT | transcribe FILE [--model VARIANT] [--lang fa] [--raw]")
        return
    }
    args.removeFirst()

    func option(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        let value = args[i + 1]
        args.removeSubrange(i ... i + 1)
        return value
    }

    let store = ModelStore()
    switch command {
    case "models":
        for model in store.allModels {
            let key = model.engine == .mlx ? model.repo : model.variant
            print("\(store.isInstalled(model) ? "✓" : " ") \(key)  (\(model.displayName), \(model.sizeDescription))")
        }

    case "download":
        guard let variant = args.first, let model = store.allModels.first(where: { $0.variant == variant }) else {
            print("unknown model"); return
        }
        store.download(model)
        var last = -1
        while true {
            try await Task.sleep(for: .milliseconds(500))
            switch store.downloadStates[model.id] {
            case .downloading(let p):
                let pct = Int(p * 100)
                if pct != last { print("\(pct)%"); last = pct }
            case .failed(let message):
                print("failed: \(message)"); return
            case nil:
                print(store.isInstalled(model) ? "done: \(store.folder(for: model).path)" : "finished (incomplete?)")
                return
            }
        }

    case "transcribe":
        let variant = option("--model") ?? store.selectedModel.variant
        let language = SpokenLanguage(rawValue: option("--lang") ?? "fa") ?? .persian
        let format = option("--format") ?? "text"
        let raw = args.contains("--raw")
        args.removeAll { $0 == "--raw" }
        guard let path = args.first else { print("missing file"); return }
        guard let model = store.allModels.first(where: { $0.variant == variant || ($0.engine == .mlx && $0.repo == variant) }),
              store.isInstalled(model) else {
            print("model \(variant) is not downloaded"); return
        }
        let engine = EngineFactory.make(model.engine)
        var t0 = Date()
        try await engine.load(model: model, from: store.folder(for: model))
        let loadTime = Date().timeIntervalSince(t0)

        t0 = Date()
        let samples = try await AudioDecoder.decode(url: URL(fileURLWithPath: path))
        let decodeTime = Date().timeIntervalSince(t0)

        t0 = Date()
        let transcript = try await engine.transcribeChunked(samples: samples, language: language, progress: nil)
        let transcribeTime = Date().timeIntervalSince(t0)

        let normalizer = PersianNormalizer(options: .init(persianDigits: false))
        switch format {
        case "srt", "vtt":
            let segments = transcript.segments.map {
                TranscriptSegment(start: $0.start, end: $0.end, text: raw ? $0.text : normalizer.normalize($0.text), words: $0.words)
            }
            let cues = SubtitleBuilder.cues(from: segments)
            print(format == "srt" ? SubtitleBuilder.srt(cues) : SubtitleBuilder.vtt(cues))
        default:
            print(raw ? transcript.text : normalizer.normalize(transcript.text))
        }
        let duration = AudioDecoder.duration(ofSamples: samples.count)
        FileHandle.standardError.write(Data(String(format:
            "\n[model %@] audio %.1fs · load %.1fs · decode %.2fs · transcribe %.1fs · speed %.1fx realtime\n",
            variant, duration, loadTime, decodeTime, transcribeTime, duration / max(transcribeTime, 0.001)).utf8))

    case "stream":
        // stream FILE [--model X] [--lang fa] [--speed 1]
        let variant = option("--model") ?? store.selectedModel.variant
        let language = SpokenLanguage(rawValue: option("--lang") ?? "fa") ?? .persian
        let speed = Double(option("--speed") ?? "1") ?? 1
        guard let path = args.first,
              let model = store.allModels.first(where: { $0.variant == variant || ($0.engine == .mlx && $0.repo == variant) }),
              store.isInstalled(model) else { print("usage: stream FILE --model X"); return }
        let engine = EngineFactory.make(model.engine)
        try await engine.load(model: model, from: store.folder(for: model))
        try await StreamSim.run(engine: engine, file: URL(fileURLWithPath: path), language: language, speed: speed)

    case "speakers":
        // speakers FILE: who spoke when
        guard let path = args.first else { print("usage: speakers FILE"); return }
        let samples = try await AudioDecoder.decode(url: URL(fileURLWithPath: path))
        let t0 = Date()
        let turns = try await SpeakerDetector().detect(samples: samples)
        for t in turns { print(String(format: "%6.1f – %6.1f  speaker %d", t.start, t.end, t.speaker + 1)) }
        print(String(format: "%d speakers · %.1fs for %.0fs of audio", Set(turns.map(\.speaker)).count,
                     Date().timeIntervalSince(t0), AudioDecoder.duration(ofSamples: samples.count)))

    case "voices":
        // voices FILE...: voice fingerprint distances between every speaker of every file
        // (for calibrating "same person" across recordings).
        let detector = SpeakerDetector()
        var all: [(label: String, voice: [Float])] = []
        for path in args {
            let samples = try await AudioDecoder.decode(url: URL(fileURLWithPath: path))
            let (turns, voices) = try await detector.detectWithVoices(samples: samples)
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            for (speaker, voice) in voices.sorted(by: { $0.key < $1.key }) {
                let first = turns.first { $0.speaker == speaker }?.start ?? 0
                all.append(("\(name)#\(speaker + 1)@\(Int(first))s", voice))
            }
        }
        for i in all.indices {
            for j in all.indices where j > i {
                let d = SpeakerDetector.voiceDistance(all[i].voice, all[j].voice) ?? -1
                print(String(format: "%.3f  %@  ~  %@", d, all[i].label, all[j].label))
            }
        }

    case "bench":
        // bench TSV WAVDIR [--model X] [--n 50] [--label name]
        let variant = option("--model") ?? store.selectedModel.variant
        let n = Int(option("--n") ?? "50") ?? 50
        let label = option("--label") ?? variant
        guard args.count >= 2 else { print("usage: bench TSV WAVDIR [--model X] [--n 50]"); return }
        guard let model = store.allModels.first(where: { $0.variant == variant || ($0.engine == .mlx && $0.repo == variant) }),
              store.isInstalled(model) else { print("model \(variant) is not available"); return }
        let engine = EngineFactory.make(model.engine)
        try await engine.load(model: model, from: store.folder(for: model))
        let samples = try Bench.loadSamples(tsv: URL(fileURLWithPath: args[0]), wavDir: URL(fileURLWithPath: args[1]), limit: n)
        try await Bench.run(engine: engine, samples: samples, label: label,
                            outDir: URL(fileURLWithPath: option("--out") ?? "bench-results"))

    default:
        print("unknown command \(command)")
    }
}

let done = DispatchSemaphore(value: 0)
Task { @MainActor in
    do { try await run() } catch { print("error: \(error.localizedDescription)") }
    done.signal()
}
while done.wait(timeout: .now()) == .timedOut {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}
