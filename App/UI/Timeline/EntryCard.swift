import AppKit
import BobnevisCore
import BobnevisStorage
import SwiftUI

/// One transcript in the timeline: header (source · time · duration) and the text.
struct EntryCard: View {
    @Environment(AppModel.self) private var app
    @Bindable var entry: Entry
    @State private var hovering = false
    @State private var copied = false
    @State private var wiggle = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            header
            content
        }
        .padding(Theme.Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clayCard()
        .modifier(Wiggle(trigger: wiggle))
        .offset(y: hovering ? -2 : 0)
        .animation(Motion.boing, value: hovering)
        .onHover { hovering = $0 }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.accentSoft))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Theme.Fonts.ui(13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(Theme.Fonts.ui(11))
                    .foregroundStyle(Theme.inkTertiary)
            }
            if entry.duration > 0 {
                Chip(text: entry.duration.clockString, systemImage: "clock")
            }
            Spacer(minLength: 0)
            actions
                .opacity(hovering || copied ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: hovering)
        }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if !entry.text.isEmpty {
                IconButton(systemName: copied ? "checkmark" : "doc.on.doc", help: String(localized: "Copy text")) {
                    copy(entry.text)
                }
            }
            if app.queue.canRetranscribe(entry) {
                IconButton(systemName: "arrow.clockwise", help: String(localized: "Transcribe again with the current model")) {
                    app.queue.retranscribe(entry)
                }
            }
            Menu {
                if !entry.segments.isEmpty {
                    Button("Copy with timestamps") { copy(TranscriptExport.timestamped(entry)) }
                }
                Button("Delete", role: .destructive) {
                    app.context.delete(entry)
                    try? app.context.save()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if let live = app.queue.live[entry.id] {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(phaseLabel(live.phase))
                        .font(Theme.Fonts.ui(12))
                        .foregroundStyle(Theme.inkSecondary)
                    Spacer()
                    if live.phase == .transcribing {
                        Text("\(Int(live.fraction * 100))%")
                            .font(Theme.Fonts.ui(11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Theme.inkTertiary)
                    }
                }
                ClayProgressBar(value: live.phase == .transcribing ? live.fraction : 0)
                if !live.partialText.isEmpty {
                    TranscriptText(text: live.partialText, dimmed: true)
                }
            }
        } else if entry.status == .failed {
            Label(entry.errorMessage ?? String(localized: "Something went wrong."), systemImage: "exclamationmark.triangle")
                .font(Theme.Fonts.ui(12))
                .foregroundStyle(Theme.recording)
        } else if entry.text.isEmpty {
            Text(entry.errorMessage ?? String(localized: "No speech found."))
                .font(Theme.Fonts.ui(12))
                .foregroundStyle(Theme.inkTertiary)
        } else {
            TranscriptText(text: entry.text)
        }
    }

    // MARK: Helpers

    private var icon: String {
        switch entry.kind {
        case .file: return "waveform"
        case .live: return "mic.fill"
        case .dictation: return "keyboard"
        }
    }

    private var title: String {
        switch entry.kind {
        case .file: return entry.sourceName ?? String(localized: "Audio file")
        case .live: return String(localized: "Live recording")
        case .dictation:
            if let app = entry.sourceName { return String(localized: "Dictation in \(app)") }
            return String(localized: "Dictation")
        }
    }

    private func phaseLabel(_ phase: TranscriptionQueue.Phase) -> String {
        switch phase {
        case .waiting: return String(localized: "Waiting in line…")
        case .decoding: return String(localized: "Reading audio…")
        case .transcribing: return String(localized: "Transcribing…")
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        wiggle += 1
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            copied = false
        }
    }
}

/// Transcript body text: thin Persian type, right-to-left when the text is Persian, selectable.
struct TranscriptText: View {
    let text: String
    var dimmed = false
    var tail: String = ""
    @AppStorage(Prefs.Key.transcriptTypeface) private var typeface = "vazirmatn"
    @AppStorage(Prefs.Key.transcriptWeight) private var weight = "light"
    @AppStorage(Prefs.Key.transcriptSize) private var size = 17.0

    var body: some View {
        let rtl = PersianNormalizer.containsPersian(text + tail)
        (Text(text).foregroundColor(dimmed ? Theme.inkSecondary : Theme.ink)
         + Text(tail.isEmpty ? "" : (text.isEmpty ? "" : " ") + tail).foregroundColor(Theme.inkTertiary))
            .font(Theme.transcriptFont(typeface: typeface, weight: weight, size: size))
            .lineSpacing(size * 0.42)
            .textSelection(.enabled)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }
}

/// The streaming card shown while recording from the microphone inside a project.
struct LiveRecordingCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let u = app.recorder.update
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Theme.recording))
                Text("Listening…")
                    .font(Theme.Fonts.ui(13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                LevelBars(level: u.level, color: Theme.recording)
                Spacer()
                Chip(text: u.elapsed.clockString, systemImage: "clock")
            }
            if u.fullText.isEmpty {
                Text("Start speaking. Your words will appear here.")
                    .font(Theme.Fonts.ui(13))
                    .foregroundStyle(Theme.inkTertiary)
            } else {
                TranscriptText(text: u.confirmed, tail: u.tentative)
            }
        }
        .padding(Theme.Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clayCard()
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.recording.opacity(0.35), lineWidth: 1.5)
        )
    }
}
