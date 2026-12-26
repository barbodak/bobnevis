import Foundation
import SpeakerKit

// Separate, short-lived process. The only audio input is the selected sheet's
// decoded mono 16 kHz Float32 stream. Never opens a recording device.
@main
struct Voices {
    static func main() async {
        do {
            let input = FileHandle.standardInput.readDataToEndOfFile()
            guard input.count > 0, input.count % 4 == 0 else { throw CocoaError(.fileReadCorruptFile) }
            let samples = input.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            // The previous app may already have the exact same compiled models.
            // Use them read-only. Downloads always go in this app's own directory.
            let folder = "models/argmaxinc/speakerkit-coreml"
            let old = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Bobnevis/Models/speakers")
            var ready: SpeakerKit?
            for directory in [base,old] {
                let local = directory.appendingPathComponent(folder)
                guard ["speaker_embedder","speaker_segmenter","speaker_clusterer"].allSatisfy({
                    FileManager.default.fileExists(atPath: local.appendingPathComponent($0).path)
                }) else { continue }
                let config = PyannoteConfig(modelFolder: local.path, download: false, load: true, verbose: false)
                if let loaded = try? await SpeakerKit(config) {
                    ready = loaded
                    break
                }
            }
            let kit: SpeakerKit
            if let ready { kit = ready }
            else {
                let config = PyannoteConfig(downloadBase: base.path, download: true, load: true, verbose: false)
                kit = try await SpeakerKit(config)
            }
            let result = try await kit.diarize(audioArray: samples)
            var slots = [Int:Int]()
            for segment in result.segments.sorted(by: { $0.startTime < $1.startTime }) {
                guard let id = segment.speaker.speakerId else { continue }
                if slots[id] == nil { slots[id] = slots.count }
                print("turn", slots[id]!, segment.startTime, segment.endTime)
            }
            for (id, vector) in result.speakerCentroidEmbeddings {
                guard let slot = slots[id] else { continue }
                print("voice", slot, vector.map { String($0) }.joined(separator:" "))
            }
            await kit.unloadModels()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }
}
