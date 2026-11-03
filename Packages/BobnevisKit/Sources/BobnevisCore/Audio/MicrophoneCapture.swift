import AVFoundation
import Foundation

/// Captures the default input device as 16 kHz mono Float32.
/// Handles device/format changes (AirPods switching to HFP mid-recording)
/// by rebuilding the tap instead of aborting.
public protocol AudioSource: AnyObject {
    /// Called with 16 kHz mono chunks and their RMS level (0…1).
    var onSamples: (@Sendable ([Float], Float) -> Void)? { get set }
    func start() throws
    func stop()
}

/// Replays samples in real time as if they came from a microphone.
public final class SimulatedAudioSource: AudioSource, @unchecked Sendable {
    public var onSamples: (@Sendable ([Float], Float) -> Void)?
    private let samples: [Float]
    private let speed: Double
    private var timer: DispatchSourceTimer?
    private var position = 0
    public private(set) var finished = false

    public init(samples: [Float], speed: Double = 1) {
        self.samples = samples
        self.speed = speed
    }

    public func start() throws {
        let chunk = Int(AudioDecoder.sampleRate * 0.1)
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        t.schedule(deadline: .now(), repeating: 0.1 / speed)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            guard self.position < self.samples.count else {
                self.finished = true
                self.timer?.cancel()
                return
            }
            let end = min(self.position + chunk, self.samples.count)
            let slice = Array(self.samples[self.position ..< end])
            self.position = end
            self.onSamples?(slice, MicrophoneCapture.rms(slice))
        }
        timer = t
        t.resume()
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }
}

public final class MicrophoneCapture: AudioSource, @unchecked Sendable {
    /// Called on an audio thread with each converted chunk and its RMS level (0…1).
    public var onSamples: (@Sendable ([Float], Float) -> Void)?
    /// Apple's built-in voice processing: noise suppression + echo cancellation (the same
    /// processing FaceTime uses). Only for the microphone; system audio is never processed.
    public var voiceProcessing: Bool

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                          sampleRate: AudioDecoder.sampleRate,
                                          channels: 1, interleaved: false)!
    private var configObserver: NSObjectProtocol?
    private var isRunning = false
    private var skipFrames = 0

    public init(voiceProcessing: Bool = false) {
        self.voiceProcessing = voiceProcessing
    }

    deinit { stop() }

    public static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    public static var permissionStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    public func start() throws {
        guard !isRunning else { return }
        if voiceProcessing {
            do {
                try engine.inputNode.setVoiceProcessingEnabled(true)
                // Don't turn down other apps' audio (music, the other side of a call).
                engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration =
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
            } catch {
                voiceProcessing = false // unsupported device: continue without it
            }
        }
        try installTap()
        engine.prepare()
        try engine.start()
        isRunning = true
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            self?.restartAfterConfigurationChange()
        }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func restartAfterConfigurationChange() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        do {
            try installTap()
            engine.prepare()
            try engine.start()
        } catch {
            isRunning = false
        }
    }

    private func installTap() throws {
        let input = engine.inputNode
        // Read the format fresh every time; it changes between built-in mic and Bluetooth.
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            throw AudioDecoderError.readFailed("No microphone input is available.")
        }
        converter = AVAudioConverter(from: inFormat, to: outFormat)
        // Drop the first ~150 ms: Bluetooth codecs negotiate and clip/pop at the start.
        skipFrames = Int(inFormat.sampleRate * 0.15)

        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buffer, _ in
            self?.process(buffer)
        }
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        if skipFrames > 0 {
            skipFrames -= Int(buffer.frameLength)
            return
        }
        guard let converter else { return }
        let ratio = outFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
        var provided = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if provided {
                status.pointee = .noDataNow
                return nil
            }
            provided = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let data = out.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
        onSamples?(samples, Self.rms(samples))
    }

    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return min(1, sqrt(sum / Float(samples.count)) * 4)
    }
}
