import AppKit
import BobnevisCore
import BobnevisStorage
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// A project is one document: every file, recording or dictation is a section of the
/// same continuous, editable text body (not a chat).
struct ProjectView: View {
    @Environment(AppModel.self) private var app
    @Bindable var project: Project
    @State private var isDropTargeted = false
    @State private var showImporter = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ProjectHeader(project: project)
                            .padding(.bottom, Theme.Spacing.l)

                        if entries.isEmpty && !app.recorder.isRecording(in: project) {
                            EmptyProjectView { showImporter = true }
                        }

                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { SectionDivider() }
                            DocumentSection(entry: entry)
                                .id(entry.id)
                                .transition(.toyDrop)
                        }

                        if app.recorder.isRecording(in: project) {
                            if !entries.isEmpty { SectionDivider() }
                            LiveSection()
                                .id("live")
                                .transition(.toyDrop)
                        }

                        Color.clear.frame(height: 24).id("bottom")
                    }
                    .padding(.horizontal, 56)
                    .padding(.vertical, 40)
                    .frame(maxWidth: Theme.contentWidth + 112, alignment: .leading)
                    .background(DocumentPaper())
                    .padding(.horizontal, Theme.Spacing.xl)
                    .padding(.top, Theme.Spacing.l)
                    .frame(maxWidth: .infinity)
                    .animation(Motion.boing, value: entries.map(\.id))
                    .animation(Motion.boing, value: app.recorder.isRecording(in: project))
                }
                .onChange(of: entries.count) { _, _ in
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: app.recorder.update.confirmed) { _, _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }

            // A compact pill in the bottom-left corner (trailing = left in the RTL Farsi layout).
            ComposerBar(project: project, onAddFiles: { showImporter = true })
                .frame(maxWidth: .infinity, alignment: Prefs.isFarsiUI ? .trailing : .leading)
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.bottom, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.s)
        }
        .background(Theme.background)
        .overlay { if isDropTargeted { DropHighlight() } }
        .dropDestination(for: URL.self) { urls, _ in
            app.queue.add(urls, to: project)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: Self.importTypes,
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { app.queue.add(urls, to: project) }
        }
        .navigationTitle(project.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { ExportMenu(project: project) }
        }
    }

    static var importTypes: [UTType] {
        [.audio, .movie, .video, .audiovisualContent, .mpeg4Movie, .quickTimeMovie]
            + ["ogg", "opus", "mkv", "webm", "avi", "flac"].compactMap { UTType(filenameExtension: $0) }
    }

    private var entries: [Entry] { project.sortedEntries }
}

/// The sheet of paper the document sits on.
struct DocumentPaper: View {
    var body: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
            .fill(Theme.card)
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.line, lineWidth: 0.5))
            .shadow(color: Theme.Palette.navy.opacity(0.05), radius: 1, y: 1)
            .shadow(color: Theme.Palette.navy.opacity(0.06), radius: 18, y: 8)
    }
}

struct SectionDivider: View {
    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Theme.line).frame(height: 0.5)
            Circle().fill(Theme.accent.opacity(0.5)).frame(width: 4, height: 4)
            Rectangle().fill(Theme.line).frame(height: 0.5)
        }
        .padding(.vertical, 22)
    }
}

struct ProjectHeader: View {
    @Environment(AppModel.self) private var app
    @Bindable var project: Project
    @State private var draft = ""

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: 6) {
                DocumentTextView(text: $draft, font: Theme.Fonts.displayNS(28), textColor: NSColor(Theme.ink),
                                 lineSpacing: 2, isEditable: project.kind == .regular, singleLine: true) { new in
                    let trimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, trimmed != project.title else { return }
                    project.title = trimmed
                    project.titleIsAuto = false
                    try? app.context.save()
                }
                Text(subtitle)
                    .font(Theme.Fonts.ui(12))
                    .foregroundStyle(Theme.inkTertiary)
                    .farsiAligned(project.title)
            }
            .contextMenu {
                if AutoTitler.isAvailable, project.kind == .regular {
                    Button("Generate new title") { app.titler.regenerate(project) }
                }
            }
            if project.kind == .regular {
                SpeakersPill(project: project)
                    .padding(.top, 6)
            }
        }
        .onAppear { draft = project.title }
        .onChange(of: project.title) { _, new in if new != draft { draft = new } }
    }

    private var subtitle: String {
        let entries = project.entries ?? []
        let total = entries.reduce(0) { $0 + $1.duration }
        if entries.isEmpty {
            return String(localized: "Created \(project.createdAt.formatted(date: .abbreviated, time: .shortened))")
        }
        return String(localized: "\(entries.count) transcripts · \(total.clockString) of audio")
    }
}

struct EmptyProjectView: View {
    var onAddFiles: () -> Void

    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            LivelyMascot(mood: .idle).frame(width: 96, height: 96)
            Text("Drop voice files here")
                .font(Theme.Fonts.display(18))
                .foregroundStyle(Theme.ink)
            Text("m4a, mp3, wav, ogg (Telegram voice notes), video files… or press the microphone to talk.")
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
            Button("Choose files…", action: onAddFiles)
                .buttonStyle(.claySecondary)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity)
    }
}

struct DropHighlight: View {
    var body: some View {
        ZStack {
            Theme.accentSoft.opacity(0.35)
            VStack(spacing: 10) {
                LivelyMascot(mood: .listening, level: 0.5).frame(width: 90, height: 90)
                Text("Drop to transcribe")
                    .font(Theme.Fonts.display(18))
                    .foregroundStyle(Theme.ink)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(10)
        )
        .allowsHitTesting(false)
    }
}

/// Speakers toggle at the top of the document. Shows how many speakers were found in
/// the background even while it's off.
struct SpeakersPill: View {
    @Environment(AppModel.self) private var app
    @Bindable var project: Project

    var body: some View {
        let entries = project.sortedEntries
        let hasAudio = entries.contains { app.speakers.canDetect($0) }
        let busy = entries.contains { app.speakers.detecting.contains($0.id) }
        let count = project.detectedSpeakerCount
        if hasAudio || count > 0 {
            Button {
                withAnimation(Motion.jelly) { project.showSpeakers.toggle() }
                try? app.context.save()
                if project.showSpeakers { app.speakers.detectMissing(in: project) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "person.2.wave.2.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Speakers")
                        .font(Theme.Fonts.ui(12, weight: .medium))
                    if busy {
                        ProgressView().controlSize(.mini)
                    } else if count > 0 {
                        Text(Prefs.isFarsiUI ? String(count).persianDigits : String(count))
                            .font(Theme.Fonts.ui(11, weight: .semibold))
                            .monospacedDigit()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(project.showSpeakers ? Color.white.opacity(0.28) : Theme.selection))
                            .contentTransition(.numericText())
                    }
                }
                .foregroundStyle(project.showSpeakers ? Color.white : Theme.inkSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(project.showSpeakers ? Theme.accent : Theme.cardRaised))
                .overlay(Capsule().strokeBorder(Theme.line, lineWidth: project.showSpeakers ? 0 : 0.5))
                .fixedSize()
            }
            .buttonStyle(JellyPressStyle())
            .help(String(localized: "Show who is speaking"))
            .animation(Motion.jelly, value: count)
        }
    }
}
