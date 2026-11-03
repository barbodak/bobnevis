import AppKit
import BobnevisCore
import BobnevisStorage
import SwiftUI

/// One section of a project document: a slim header line (source · date · duration,
/// actions on hover) followed by its editable text.
struct DocumentSection: View {
    @Environment(AppModel.self) private var app
    @Bindable var entry: Entry
    @State private var hovering = false
    @State private var copied = false
    @State private var wiggle = 0
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Wiggle(trigger: wiggle))
        .onHover { hovering = $0 }
        .onAppear { draft = entry.text }
        .onChange(of: entry.text) { _, new in if new != draft { draft = new } }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Theme.accentSoft))
            Text(title)
                .font(Theme.Fonts.ui(12, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Text("·").foregroundStyle(Theme.inkTertiary)
            Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(Theme.Fonts.ui(11))
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(1)
                .fixedSize()
            if entry.duration > 0 {
                Text("·").foregroundStyle(Theme.inkTertiary)
                Text(entry.duration.clockString)
                    .font(Theme.Fonts.ui(11))
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkTertiary)
            }
            if entry.isEdited {
                Chip(text: String(localized: "Edited"), systemImage: "pencil", tint: Theme.accent, fill: Theme.accentSoft)
            }
            Spacer(minLength: 0)
            if app.playback.canPlay(entry) {
                IconButton(systemName: app.playback.isActive(entry) && app.playback.isPlaying ? "pause.fill" : "play.fill",
                           help: String(localized: "Play and follow along"), tint: Theme.accent, size: 26) {
                    app.playback.toggle(entry)
                }
            }
            actions
                .opacity(hovering || copied ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .environment(\.layoutDirection, Prefs.isFarsiUI ? .rightToLeft : .leftToRight)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            if !entry.text.isEmpty {
                IconButton(systemName: copied ? "checkmark" : "doc.on.doc", help: String(localized: "Copy text"), size: 26) {
                    copy(entry.text)
                }
            }
            if !entry.segments.isEmpty, entry.kind == .video || entry.kind == .file {
                IconButton(systemName: "captions.bubble", help: String(localized: "Save subtitles…"), size: 26) {
                    SubtitleExport.save(entry)
                }
            }
            Menu {
                if entry.isEdited {
                    Button("Restore original transcript") { entry.restoreOriginal(); draft = entry.text }
                }
                if !entry.segments.isEmpty {
                    Button("Copy with timestamps") { copy(TranscriptExport.timestamped(entry)) }
                    Button("Save subtitles…") { SubtitleExport.save(entry) }
                    if entry.kind == .video, entry.sourceBookmark != nil {
                        Button("Save subtitles next to the video") { SubtitleExport.saveNextToSource(entry) }
                    }
                }
                if app.queue.canRetranscribe(entry) {
                    Button("Transcribe again with the current model") { app.queue.retranscribe(entry) }
                }
                Divider()
                Button("Delete section", role: .destructive) {
                    app.context.delete(entry)
                    try? app.context.save()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(width: 26, height: 26)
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
                if !live.partialText.isEmpty {
                    TranscriptText(text: live.partialText, dimmed: true)
                }
                TranscribingPlaceholder(fraction: live.phase == .transcribing ? live.fraction : 0.02,
                                        lines: live.partialText.isEmpty ? 5 : 2,
                                        rightToLeft: Prefs.isFarsiUI || PersianNormalizer.containsPersian(live.partialText))
                    .padding(.top, 4)
            }
        } else if entry.status == .failed {
            Label(entry.errorMessage ?? String(localized: "Something went wrong."), systemImage: "exclamationmark.triangle")
                .font(Theme.Fonts.ui(12))
                .foregroundStyle(Theme.recording)
        } else if entry.text.isEmpty && entry.originalText == nil {
            Text(entry.errorMessage ?? String(localized: "No speech found."))
                .font(Theme.Fonts.ui(12))
                .foregroundStyle(Theme.inkTertiary)
        } else {
            EditableTranscript(text: $draft, highlight: playbackHighlight, onClick: playbackClick) { newText in
                entry.userEdited(to: newText)
                if let project = entry.project { app.touch(project) } else { try? app.context.save() }
            }
        }
    }

    // MARK: Playback

    private var segmentMap: [SegmentTextMap.Item] {
        SegmentTextMap.items(text: draft, segments: entry.segments)
    }

    private var playbackHighlight: NSRange? {
        guard app.playback.isActive(entry) else { return nil }
        return SegmentTextMap.range(at: app.playback.currentTime, in: segmentMap)
    }

    /// While this section is playing, clicking in the text jumps the audio there.
    private var playbackClick: ((Int) -> Void)? {
        guard app.playback.isActive(entry) else { return nil }
        return { location in
            if let t = SegmentTextMap.time(atCharacter: location, in: segmentMap) { app.playback.seek(to: t) }
        }
    }

    // MARK: Helpers

    private var icon: String {
        switch entry.kind {
        case .file: return "waveform"
        case .video: return "film"
        case .live: return "mic.fill"
        case .dictation: return "keyboard"
        case .telegram: return "paperplane.fill"
        }
    }

    private var title: String {
        switch entry.kind {
        case .file, .video: return entry.sourceName ?? String(localized: "Audio file")
        case .live: return String(localized: "Live recording")
        case .dictation:
            if let app = entry.sourceName { return String(localized: "Dictation in \(app)") }
            return String(localized: "Dictation")
        case .telegram: return entry.sourceName ?? "Telegram"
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

/// The editable text body of a section, in the user's transcript font.
struct EditableTranscript: View {
    @Binding var text: String
    var highlight: NSRange? = nil
    var onClick: ((Int) -> Void)? = nil
    var onCommit: (String) -> Void
    @AppStorage(Prefs.Key.transcriptTypeface) private var typeface = "vazirmatn"
    @AppStorage(Prefs.Key.transcriptWeight) private var weight = "light"
    @AppStorage(Prefs.Key.transcriptSize) private var size = 17.0

    var body: some View {
        DocumentTextView(text: $text, font: Theme.transcriptNSFont(typeface: typeface, weight: weight, size: size),
                         textColor: NSColor(Theme.ink), lineSpacing: size * 0.45,
                         highlight: highlight, highlightColor: NSColor(Theme.accent).withAlphaComponent(0.22),
                         onClick: onClick, onCommit: onCommit)
    }
}

/// Read-only transcript text (progress previews, settings preview, live tail).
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

/// The section that streams while recording from the microphone or system audio.
struct LiveSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let u = app.recorder.update
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(Theme.recording).frame(width: 8, height: 8)
                    .modifier(Blink())
                Text("Listening…")
                    .font(Theme.Fonts.ui(12, weight: .semibold))
                    .foregroundStyle(Theme.inkSecondary)
                LevelBars(level: u.level, color: Theme.recording)
                Spacer()
                Text(u.elapsed.clockString)
                    .font(Theme.Fonts.ui(11))
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkTertiary)
            }
            if u.fullText.isEmpty {
                Text("Start speaking. Your words will appear here.")
                    .font(Theme.Fonts.ui(13))
                    .foregroundStyle(Theme.inkTertiary)
                    .farsiAligned()
            } else {
                TranscriptText(text: u.confirmed, tail: u.tentative)
            }
        }
    }
}

struct Blink: ViewModifier {
    @State private var on = true
    func body(content: Content) -> some View {
        content.opacity(on ? 1 : 0.25)
            .onAppear { withAnimation(.easeInOut(duration: 0.7).repeatForever()) { on = false } }
    }
}
