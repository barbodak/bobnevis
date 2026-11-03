import BobnevisCore
import BobnevisStorage
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// A project's transcripts stacked like a conversation, with the composer at the bottom.
struct ProjectView: View {
    @Environment(AppModel.self) private var app
    @Bindable var project: Project
    @State private var isDropTargeted = false
    @State private var showImporter = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Theme.Spacing.l) {
                        ProjectHeader(project: project)
                            .padding(.top, Theme.Spacing.l)

                        if entries.isEmpty && !app.recorder.isRecording(in: project) {
                            EmptyProjectView { showImporter = true }
                        }

                        ForEach(entries) { entry in
                            EntryCard(entry: entry)
                                .id(entry.id)
                                .transition(.toyDrop)
                        }

                        if app.recorder.isRecording(in: project) {
                            LiveRecordingCard()
                                .id("live")
                                .transition(.toyDrop)
                        }

                        Color.clear.frame(height: 8).id("bottom")
                    }
                    .frame(maxWidth: Theme.contentWidth)
                    .padding(.horizontal, Theme.Spacing.xl)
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
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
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
                      allowedContentTypes: [.audio, .movie, .audiovisualContent, UTType(filenameExtension: "ogg") ?? .audio, UTType(filenameExtension: "opus") ?? .audio],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { app.queue.add(urls, to: project) }
        }
        .navigationTitle(project.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ExportMenu(project: project)
            }
        }
    }

    private var entries: [Entry] { project.sortedEntries }
}

struct ProjectHeader: View {
    @Bindable var project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Project name", text: $project.title)
                .textFieldStyle(.plain)
                .font(Theme.Fonts.display(24))
                .foregroundStyle(Theme.ink)
            Text(subtitle)
                .font(Theme.Fonts.ui(12))
                .foregroundStyle(Theme.inkTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(project.kind == .dictations)
    }

    private var subtitle: String {
        let entries = project.entries ?? []
        let total = entries.reduce(0) { $0 + $1.duration }
        let count = entries.count
        if count == 0 { return String(localized: "Created \(project.createdAt.formatted(date: .abbreviated, time: .shortened))") }
        return String(localized: "\(count) transcripts · \(total.clockString) of audio")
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
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
        )
        .padding(.top, Theme.Spacing.xl)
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
