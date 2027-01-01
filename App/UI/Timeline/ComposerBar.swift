import AppKit
import BobnevisCore
import BobnevisStorage
import SwiftUI

/// Bottom bar of a project: a soft clay pill with two equal-weight actions
/// (add a file · record, with a source menu split off the record button)
/// and a quiet language chip.
struct ComposerBar: View {
    @Environment(AppModel.self) private var app
    let project: Project
    var onAddFiles: () -> Void
    @AppStorage(Prefs.Key.language) private var language = SpokenLanguage.persian.rawValue
    @AppStorage(Prefs.Key.recordingSource) private var source = AudioSourceKind.microphone.rawValue
    @AppStorage(Prefs.Key.liveTranscription) private var liveTranscription = false
    @AppStorage(Prefs.Key.recordingAppBundleID) private var appID = ""
    @AppStorage(Prefs.Key.recordingAppName) private var appName = ""
    @State private var audioApps: [AudioApp] = []
    @State private var recordPressed = false

    // Sizes in one place so the pill stays easy to retune.
    private enum Metrics {
        static let height: CGFloat = 34
        static let inset: CGFloat = 5
        static let gap: CGFloat = 6
        static let iconSize: CGFloat = 12.5
        static let labelSize: CGFloat = 13
        static let chevronWidth: CGFloat = 26
    }

    var body: some View {
        VStack(alignment: Prefs.isFarsiUI ? .trailing : .leading, spacing: 6) {
            if let error = app.recorder.errorMessage {
                Text(error)
                    .font(Theme.Fonts.ui(11))
                    .foregroundStyle(Theme.recording)
            } else if app.queue.isBusy {
                Text("Transcribing \(app.queue.live.count) file(s)…")
                    .font(Theme.Fonts.ui(11))
                    .foregroundStyle(Theme.accent)
            }
            // Reading order: add file · record ▾ | language.
            HStack(spacing: Metrics.gap) {
                addFileButton
                recordSplitButton
                Capsule()
                    .fill(Theme.line)
                    .frame(width: 1, height: 18)
                    .padding(.horizontal, 2)
                languageMenu
            }
            .padding(.leading, Metrics.inset)
            .padding(.trailing, Metrics.inset + 2)
            .padding(.vertical, Metrics.inset)
            .clayCard(radius: (Metrics.height + Metrics.inset * 2) / 2, fill: Theme.cardRaised)
            .fixedSize()
            .animation(Motion.settle, value: isRecording)
        }
        .help(String(localized: "Drop voice files or tap the mic"))
        .onAppear { refreshApps() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refreshApps() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refreshApps() }
    }

    // MARK: State

    private var isRecording: Bool { app.recorder.isRecording(in: project) }

    private var isWorking: Bool {
        switch app.recorder.state {
        case .starting, .finishing: return true
        default: return false
        }
    }

    private var sourceKind: AudioSourceKind { AudioSourceKind(rawValue: source) ?? .microphone }

    /// SF Symbol per source (kept here so the pill's look is owned by this file).
    private func symbol(for kind: AudioSourceKind) -> String {
        switch kind {
        case .microphone: return "mic.fill"
        case .system: return "speaker.wave.2.fill"
        case .both: return "waveform.and.mic"
        }
    }

    // MARK: Add file (primary, navy clay)

    private var addFileButton: some View {
        Button(action: onAddFiles) {
            HStack(spacing: 6) {
                Image(systemName: "paperclip")
                    .font(.system(size: Metrics.iconSize, weight: .semibold))
                Text("Add file")
                    .font(Theme.Fonts.ui(Metrics.labelSize, weight: .semibold))
            }
            .foregroundStyle(Theme.background)
            .padding(.horizontal, 14)
            .frame(height: Metrics.height)
            .background(
                Capsule(style: .continuous)
                    .fill(Theme.ink)
                    .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
                    .shadow(color: Theme.Palette.navy.opacity(0.25), radius: 4, y: 2)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(JellyPressStyle())
        .disabled(isRecording)
        .opacity(isRecording ? 0.35 : 1)
        .help(String(localized: "Add voice files"))
    }

    // MARK: Record (orange split button: record | source ▾)

    private var recordTint: Color { isRecording ? Theme.recording : Theme.accent }

    private var recordSplitButton: some View {
        HStack(spacing: 0) {
            Button {
                app.recorder.toggle(in: project)
            } label: {
                recordLabel
                    .padding(.leading, 13)
                    .padding(.trailing, isRecording ? 14 : 10)
                    .frame(height: Metrics.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressReportingStyle(pressed: $recordPressed))
            .disabled(app.recorder.isBusy && !isRecording)
            .help(isRecording ? String(localized: "Stop recording") : String(localized: "Start recording"))

            if !isRecording {
                Rectangle()
                    .fill(.white.opacity(0.35))
                    .frame(width: 1, height: 16)
                sourceMenu
                    .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .background(
            Capsule(style: .continuous)
                .fill(recordTint)
                .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1))
                .shadow(color: recordTint.opacity(0.35), radius: 5, y: 2)
        )
        .background(CapsulePulse(color: Theme.recording, active: isRecording))
        .scaleEffect(x: recordPressed ? 1.08 : 1, y: recordPressed ? 0.88 : 1)
        .animation(Motion.jelly, value: recordPressed)
        .animation(Motion.jelly, value: isRecording)
    }

    @ViewBuilder private var recordLabel: some View {
        HStack(spacing: 6) {
            if isWorking {
                ProgressView()
                    .controlSize(.mini)
                    .tint(.white)
                    .frame(width: 14, height: 14)
            } else {
                Image(systemName: isRecording ? "stop.fill" : symbol(for: sourceKind))
                    .font(.system(size: isRecording ? 10.5 : Metrics.iconSize, weight: .bold))
                    .frame(width: 14, height: 14)
                    .contentTransition(.symbolEffect(.replace))
            }
            if isRecording {
                HStack(spacing: 5) {
                    Text("Stop")
                    Text("·").opacity(0.6)
                    Text(app.recorder.update.elapsed.clockString)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                .font(Theme.Fonts.ui(Metrics.labelSize, weight: .semibold))
            } else {
                Text("Record")
                    .font(Theme.Fonts.ui(Metrics.labelSize, weight: .semibold))
                if sourceKind != .microphone && !appID.isEmpty {
                    Text("·").opacity(0.65)
                    Text(verbatim: appName)
                        .font(Theme.Fonts.ui(12, weight: .medium))
                        .lineLimit(1).truncationMode(.tail).frame(maxWidth: 105)
                }
            }
        }
        .foregroundStyle(.white)
    }

    private struct AudioApp: Identifiable {
        let id: String
        let name: String
    }

    private func refreshApps() {
        var seen = Set<String>()
        audioApps = NSWorkspace.shared.runningApplications.compactMap { running -> AudioApp? in
            guard running.activationPolicy == .regular, !running.isTerminated,
                  let id = running.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                  let name = running.localizedName, seen.insert(id).inserted else { return nil }
            return AudioApp(id: id, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var audioAppSelection: Binding<String> {
        Binding(get: { appID }, set: { id in
            appName = audioApps.first { $0.id == id }?.name ?? ""
            appID = id
            if sourceKind == .microphone { source = AudioSourceKind.system.rawValue }
        })
    }

    private var sourceMenu: some View {
        Menu {
            Picker("Record from", selection: $source) {
                Label("Microphone ", systemImage: symbol(for: .microphone)).tag(AudioSourceKind.microphone.rawValue)
                Label("System audio", systemImage: symbol(for: .system)).tag(AudioSourceKind.system.rawValue)
                Label("Mic + system", systemImage: symbol(for: .both)).tag(AudioSourceKind.both.rawValue)
            }
            .pickerStyle(.inline)
            Divider()
            Menu {
                Picker("Audio from app", selection: audioAppSelection) {
                    Label("All apps", systemImage: "speaker.wave.2").tag("")
                    if !appID.isEmpty && !audioApps.contains(where: { $0.id == appID }) {
                        Text(verbatim: appName).tag(appID).disabled(true)
                    }
                    ForEach(audioApps) { item in
                        Text(verbatim: item.name).tag(item.id)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Audio from app", systemImage: "macwindow.on.rectangle")
            }
            Divider()
            Toggle("Live transcript while recording", isOn: $liveTranscription)
            Text(liveTranscription ? "Uses more power: best for short talks."
                 : "Off: transcribed when you stop (best for long recordings).")
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: Metrics.chevronWidth, height: Metrics.height)
                .padding(.trailing, 3)
                .contentShape(Rectangle())
        }
        // .button + .plain renders the custom label as drawn (borderless flattens it).
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(app.recorder.isBusy)
        .help(String(localized: "Record from"))
    }

    // MARK: Language (quiet text chip)

    private var languageMenu: some View {
        Menu {
            Picker("Language", selection: $language) {
                ForEach(SpokenLanguage.allCases) { lang in
                    Text(LocalizedStringKey(lang.displayName)).tag(lang.rawValue)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                Text(LocalizedStringKey(SpokenLanguage(rawValue: language)?.displayName ?? ""))
                    .font(Theme.Fonts.ui(12, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(Theme.inkSecondary)
            .padding(.horizontal, 4)
            .frame(height: Metrics.height)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(isRecording)
        .opacity(isRecording ? 0.45 : 1)
        .help(String(localized: "Language"))
    }
}

/// Plain button style that only reports its pressed state, so a whole split
/// button can squish together (JellyPressStyle's motion, applied by the parent).
private struct PressReportingStyle: ButtonStyle {
    @Binding var pressed: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.85 : 1)
            .onChange(of: configuration.isPressed) { _, new in pressed = new }
    }
}

/// Capsule-shaped version of PulseRings for a wide recording button.
private struct CapsulePulse: View {
    var color: Color
    var active: Bool

    var body: some View {
        TimelineView(.animation(paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0 ..< 2, id: \.self) { i in
                    let phase = (t * 0.8 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                    Capsule(style: .continuous)
                        .stroke(color.opacity(active ? (1 - phase) * 0.45 : 0), lineWidth: 2)
                        .padding(-phase * 5)
                }
            }
        }
        .allowsHitTesting(false)
    }
}
