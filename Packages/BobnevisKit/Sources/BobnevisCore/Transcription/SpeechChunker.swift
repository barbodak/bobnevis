import Foundation

/// Splits long audio at natural pauses into pieces Whisper handles best (≤ ~25 s),
/// so each piece is decoded independently with a fresh prompt. Measured on long Persian
/// recordings this avoids the dropped passages and drift of Whisper's own long-form mode.
public enum SpeechChunker {
    public struct Chunk: Equatable, Sendable {
        public let start: Int   // sample index
        public let end: Int
    }

    /// - Parameters:
    ///   - target: preferred maximum chunk length in seconds.
    ///   - hardMax: never exceed this (Whisper's window is 30 s).
    public static func chunks(for samples: [Float], sampleRate: Double = AudioDecoder.sampleRate,
                              target: Double = 24, minimum: Double = 8, hardMax: Double = 29) -> [Chunk] {
        let frame = Int(sampleRate * 0.03)           // 30 ms frames
        guard samples.count > Int(sampleRate * hardMax), frame > 0 else {
            return samples.isEmpty ? [] : [Chunk(start: 0, end: samples.count)]
        }
        // Frame energies (RMS).
        let frameCount = samples.count / frame
        var energy = [Float](repeating: 0, count: frameCount)
        samples.withUnsafeBufferPointer { buf in
            for f in 0 ..< frameCount {
                var sum: Float = 0
                let base = f * frame
                for i in 0 ..< frame { let v = buf[base + i]; sum += v * v }
                energy[f] = (sum / Float(frame)).squareRoot()
            }
        }
        // Adaptive silence threshold: a bit above the quiet floor.
        let sorted = energy.sorted()
        let floor = sorted[max(0, Int(Double(sorted.count) * 0.1))]
        let median = sorted[sorted.count / 2]
        let threshold = floor + (median - floor) * 0.25

        // Smoothed "quietness" so we cut in the middle of the longest nearby pause.
        let window = 10 // 300 ms
        var quietRun = [Int](repeating: 0, count: frameCount)
        var run = 0
        for f in 0 ..< frameCount {
            run = energy[f] < threshold ? run + 1 : 0
            quietRun[f] = run
        }

        var chunks: [Chunk] = []
        var startFrame = 0
        let framesPerSecond = sampleRate / Double(frame)
        while startFrame < frameCount {
            let minEnd = startFrame + Int(minimum * framesPerSecond)
            let targetEnd = startFrame + Int(target * framesPerSecond)
            let maxEnd = startFrame + Int(hardMax * framesPerSecond)
            if maxEnd >= frameCount {
                chunks.append(Chunk(start: startFrame * frame, end: samples.count))
                break
            }
            // Best cut: the frame with the longest quiet run in [minEnd, maxEnd], preferring
            // cuts closer to the target length; cut in the middle of that pause.
            var best = -1
            var bestScore = -Double.infinity
            for f in minEnd ... maxEnd where quietRun[f] >= window {
                let distance = abs(Double(f - targetEnd)) / framesPerSecond
                let score = Double(quietRun[f]) - distance * 2
                if score > bestScore { bestScore = score; best = f }
            }
            let cut = best >= 0 ? best - quietRun[best] / 2 : maxEnd
            chunks.append(Chunk(start: startFrame * frame, end: cut * frame))
            startFrame = cut
        }
        return chunks
    }
}

public extension TranscriptionEngine {
    /// Long-form transcription: chunk at pauses, transcribe each piece (accurate mode,
    /// with prompt), stitch segments back on one timeline.
    func transcribeChunked(samples: [Float], language: SpokenLanguage,
                           progress: (@Sendable (TranscriptionProgressUpdate) -> Void)?) async throws -> Transcript {
        let chunks = SpeechChunker.chunks(for: samples)
        guard chunks.count > 1 else {
            return try await transcribe(samples: samples, language: language, mode: .accurate, progress: progress)
        }
        var segments: [TranscriptSegment] = []
        var detectedLanguage: String?
        for (i, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let piece = Array(samples[chunk.start ..< chunk.end])
            let offset = AudioDecoder.duration(ofSamples: chunk.start)
            let result = try await transcribe(samples: piece, language: language, mode: .accurate, progress: nil)
            detectedLanguage = detectedLanguage ?? result.language
            segments += result.segments.map {
                TranscriptSegment(start: $0.start + offset, end: $0.end + offset, text: $0.text)
            }
            progress?(TranscriptionProgressUpdate(
                fraction: Double(i + 1) / Double(chunks.count),
                partialText: segments.map(\.text).joined(separator: " ")))
        }
        segments = HallucinationFilter.clean(segments)
        return Transcript(text: segments.map(\.text).joined(separator: " "), segments: segments,
                          language: detectedLanguage ?? language.whisperCode,
                          duration: AudioDecoder.duration(ofSamples: samples.count))
    }
}
