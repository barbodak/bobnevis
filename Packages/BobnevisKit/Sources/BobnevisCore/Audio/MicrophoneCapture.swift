import AVFoundation
import Foundation

/// Captures the default input device as 16 kHz mono Float32.
/// Handles device/format changes (AirPods switching to HFP mid-recording)
/// by rebuilding the tap instead of aborting.
public final class MicrophoneCapture: @unchecked Sendable {
    /// Called on an audio thread with each converted chunk and its RMS level (0…1).
    public var onSamples: (@Sendable ([Float], Float) -> Void)?

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                          sampleRate: AudioDecoder.sampleRate,
                                          channels: 1, interleaved: false)!
    private var configObserver: NSObjectProtocol?
    private var isRunning = false
    private var skipFrames = 0

    public init() {}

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
