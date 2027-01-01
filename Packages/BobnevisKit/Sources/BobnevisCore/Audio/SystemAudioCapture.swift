import AVFoundation
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Where live audio comes from.
public enum AudioSourceKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case microphone, system, both
    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .microphone: return "mic.fill"
        case .system: return "speaker.wave.2.fill"
        case .both: return "person.2.wave.2.fill"
        }
    }

    /// - Parameter appBundleID: capture only this app's sound (nil = everything the Mac plays).
    @MainActor
    public func makeSource(appBundleID: String? = nil) -> AudioSource {
        switch self {
        case .microphone: return MicrophoneCapture(voiceProcessing: false)
        case .system: return SystemAudioCapture(appBundleID: appBundleID)
        case .both: return MixedAudioSource(sources: [MicrophoneCapture(voiceProcessing: false), SystemAudioCapture(appBundleID: appBundleID)])
        }
    }
}

/// Captures what the Mac is playing (YouTube, calls, any app) via ScreenCaptureKit,
/// as 16 kHz mono. Bobnevis' own sounds are excluded. Needs the
/// "Screen & System Audio Recording" permission.
public final class SystemAudioCapture: NSObject, AudioSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public var onSamples: (@Sendable ([Float], Float) -> Void)?
    /// Called if capture fails to start or stops unexpectedly.
    public var onError: (@Sendable (Error) -> Void)?

    private var stream: SCStream?
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioDecoder.sampleRate,
                                          channels: 1, interleaved: false)!
    private let queue = DispatchQueue(label: "bobnevis.system-audio")
    /// Only this app's sound (nil = the whole system).
    public let appBundleID: String?

    public init(appBundleID: String? = nil) {
        self.appBundleID = appBundleID
        super.init()
    }

    /// The processes that make an app's sound. Browsers play audio from helper
    /// processes (Chrome Helper, WebKit's GPU process), so those count too.
    static func matches(_ bundleID: String?, app candidate: String) -> Bool {
        guard let bundleID else { return false }
        if candidate == bundleID || candidate.hasPrefix(bundleID + ".") { return true }
        if bundleID == "com.apple.Safari", candidate.hasPrefix("com.apple.WebKit") { return true }
        return false
    }

    /// Whether a process was started (directly or not) by one of `roots`. Firefox-family
    /// browsers play sound from "plugin-container" helpers whose bundle ID doesn't
    /// resemble the browser's, but they are its child processes.
    static func descends(_ pid: pid_t, from roots: Set<pid_t>) -> Bool {
        var current = pid
        for _ in 0 ..< 8 {
            if roots.contains(current) { return true }
            guard let parent = parentPID(of: current), parent > 1, parent != current else { return false }
            current = parent
        }
        return false
    }

    static func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    public static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    @discardableResult
    public static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    public static func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspaceBridge.open(url)
        }
    }

    public func start() throws {
        Task { [weak self] in
            do { try await self?.startAsync() } catch { self?.onError?(error) }
        }
    }

    private func startAsync() async throws {
        // All apps, not only those with windows on screen (helpers and background players make sound too).
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: appBundleID == nil)
        guard let display = content.displays.first else {
            throw AudioDecoderError.readFailed("No display available for system audio capture.")
        }
        let filter: SCContentFilter
        if let appBundleID {
            let roots = Set(content.applications.filter { $0.bundleIdentifier == appBundleID }.map(\.processID))
            let apps = content.applications.filter {
                Self.matches(appBundleID, app: $0.bundleIdentifier) || Self.descends($0.processID, from: roots)
            }
            guard !apps.isEmpty else {
                throw AudioDecoderError.readFailed("The app to record isn't running any more.")
            }
            filter = SCContentFilter(display: display, including: apps, exceptingWindows: [])
        } else {
            filter = SCContentFilter(display: display, excludingWindows: [])
        }
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        // We only want audio; keep the (required) video stream tiny and slow.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    public func stop() {
        let stream = self.stream
        self.stream = nil
        Task { try? await stream?.stopCapture() }
    }

    // MARK: SCStreamOutput

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid,
              let description = sampleBuffer.formatDescription?.audioStreamBasicDescription,
              let inFormat = AVAudioFormat(standardFormatWithSampleRate: description.mSampleRate,
                                           channels: AVAudioChannelCount(description.mChannelsPerFrame))
        else { return }

        let frames = AVAudioFrameCount(sampleBuffer.numSamples)
        guard frames > 0, let input = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: frames) else { return }
        input.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: input.mutableAudioBufferList)
        guard status == noErr else { return }

        if converterInputFormat != inFormat {
            converter = AVAudioConverter(from: inFormat, to: outFormat)
            converterInputFormat = inFormat
        }
        guard let converter else { return }
        let capacity = AVAudioFrameCount(Double(frames) * outFormat.sampleRate / inFormat.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
        var provided = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, inputStatus in
            if provided { inputStatus.pointee = .noDataNow; return nil }
            provided = true
            inputStatus.pointee = .haveData
            return input
        }
        guard error == nil, output.frameLength > 0, let data = output.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
        onSamples?(samples, MicrophoneCapture.rms(samples))
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError?(error)
    }
}

/// Mixes several 16 kHz mono sources (e.g. mic + system audio for meetings) into one.
/// Each source is buffered; equal-length chunks are summed with soft clipping. If one
/// source goes quiet (stops delivering), the others aren't held back.
public final class MixedAudioSource: AudioSource, @unchecked Sendable {
    public var onSamples: (@Sendable ([Float], Float) -> Void)?
    private let sources: [AudioSource]
    private var buffers: [[Float]]
    private let lock = NSLock()
    static let chunk = Int(AudioDecoder.sampleRate * 0.1)
    static let maxLag = Int(AudioDecoder.sampleRate * 0.4)

    public init(sources: [AudioSource]) {
        self.sources = sources
        self.buffers = Array(repeating: [], count: sources.count)
    }

    public func start() throws {
        for (index, source) in sources.enumerated() {
            source.onSamples = { [weak self] samples, _ in self?.push(samples, from: index) }
            try source.start()
        }
    }

    public func stop() {
        sources.forEach { $0.stop() }
    }

    func push(_ samples: [Float], from index: Int) {
        var out: [[Float]] = []
        lock.withLock {
            buffers[index].append(contentsOf: samples)
            while true {
                let ready = buffers.map(\.count)
                let lagging = ready.max() ?? 0 >= Self.maxLag
                guard ready.allSatisfy({ $0 >= Self.chunk }) || lagging else { break }
                var mixed = [Float](repeating: 0, count: Self.chunk)
                for i in buffers.indices {
                    let take = min(Self.chunk, buffers[i].count)
                    for j in 0 ..< take { mixed[j] += buffers[i][j] }
                    buffers[i].removeFirst(take)
                }
                out.append(mixed.map { tanh($0) }) // soft clip
            }
        }
        for chunk in out { onSamples?(chunk, MicrophoneCapture.rms(chunk)) }
    }
}

/// Tiny indirection so Core doesn't import AppKit just for opening a URL.
enum NSWorkspaceBridge {
    static func open(_ url: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = [url.absoluteString]
        try? p.run()
    }
}
