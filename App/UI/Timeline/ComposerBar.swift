import BobnevisCore
import BobnevisStorage
import SwiftUI

/// Bottom bar of a project: add files, pick the language, record from the mic.
struct ComposerBar: View {
    @Environment(AppModel.self) private var app
    let project: Project
    var onAddFiles: () -> Void
    @AppStorage(Prefs.Key.language) private var language = SpokenLanguage.persian.rawValue
    @AppStorage(Prefs.Key.recordingSource) private var source = AudioSourceKind.microphone.rawValue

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
            // A compact pill of buttons (not a text field): add · language · source · record.
            HStack(spacing: Theme.Spacing.s) {
                IconButton(systemName: "plus", help: String(localized: "Add voice files"), tint: Theme.ink, size: 30, action: onAddFiles)
                languageMenu
                sourceMenu
                recordButton
            }
            .padding(.leading, 10)
            .padding(.trailing, 5)
            .padding(.vertical, 5)
            .clayCard(radius: 26, fill: Theme.cardRaised)
            .fixedSize()
        }
        .help(String(localized: "Drop voice files or tap the mic"))
    }

    private var isRecording: Bool { app.recorder.isRecording(in: project) }

    private var languageMenu: some View {
        Menu {
            Picker("Language", selection: $language) {
                ForEach(SpokenLanguage.allCases) { lang in
                    Text(LocalizedStringKey(lang.displayName)).tag(lang.rawValue)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "globe")
                Text(LocalizedStringKey(SpokenLanguage(rawValue: language)?.displayName ?? ""))
            }
            .font(Theme.Fonts.ui(12, weight: .medium))
            .foregroundStyle(Theme.inkSecondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(isRecording)
    }

    private var sourceKind: AudioSourceKind { AudioSourceKind(rawValue: source) ?? .microphone }

    private var sourceMenu: some View {
        Menu {
            Picker("Record from", selection: $source) {
                Label("Microphone ", systemImage: AudioSourceKind.microphone.symbolName).tag(AudioSourceKind.microphone.rawValue)
                Label("System audio", systemImage: AudioSourceKind.system.symbolName).tag(AudioSourceKind.system.rawValue)
                Label("Mic + system", systemImage: AudioSourceKind.both.symbolName).tag(AudioSourceKind.both.rawValue)
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: sourceKind.symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Theme.selection.opacity(0.6)))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(isRecording)
        .help(String(localized: "Record from"))
    }

    private var recordButton: some View {
        Button {
            app.recorder.toggle(in: project)
        } label: {
            ZStack {
                PulseRings(color: Theme.recording, active: isRecording)
                Circle()
                    .fill(isRecording ? Theme.recording : Theme.accent)
                    .shadow(color: (isRecording ? Theme.recording : Theme.accent).opacity(0.4), radius: 6, y: 3)
                if case .finishing = app.recorder.state {
                    ProgressView().controlSize(.small).tint(.white)
                } else if case .starting = app.recorder.state {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Image(systemName: isRecording ? "stop.fill" : sourceKind.symbolName)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 40, height: 40)
            .animation(Motion.jelly, value: isRecording)
        }
        .buttonStyle(JellyPressStyle())
        .help(isRecording ? String(localized: "Stop recording") : String(localized: "Record from the microphone"))
        .disabled(app.recorder.isBusy && !isRecording)
    }
}
