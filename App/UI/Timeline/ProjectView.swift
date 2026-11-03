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

            ComposerBar(project: project, onAddFiles: { showImporter = true })
                .frame(maxWidth: Theme.contentWidth)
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
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: Binding(
                    get: { project.showSpeakers },
                    set: { on in
                        project.showSpeakers = on
                        try? app.context.save()
                        if on { app.speakers.detectMissing(in: project) }
                    })) {
                    Label("Speakers", systemImage: "person.2.wave.2")
                }
                .toggleStyle(.button)
                .help(String(localized: "Show who is speaking"))
            }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Project name", text: Binding(
                get: { project.title },
                set: { project.title = $0; project.titleIsAuto = false }), axis: .vertical)
                .lineLimit(1 ... 3)
                .textFieldStyle(.plain)
                .font(Theme.Fonts.display(28))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
            Text(subtitle)
                .font(Theme.Fonts.ui(12))
                .foregroundStyle(Theme.inkTertiary)
        }
        .farsiAligned(project.title)
        .disabled(project.kind != .regular)
        .contextMenu {
            if AutoTitler.isAvailable, project.kind == .regular {
                Button("Generate new title") { app.titler.regenerate(project) }
            }
        }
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
