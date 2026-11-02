import BobnevisCore
import BobnevisStorage
import SwiftData
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Binding var selection: UUID?
    @Query(sort: \Project.updatedAt, order: .reverse) private var projects: [Project]
    @State private var search = ""
    @State private var renaming: Project?
    @State private var renameText = ""

    var body: some View {
        VStack(spacing: 0) {
            newProjectButton
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.top, Theme.Spacing.s)
                .padding(.bottom, Theme.Spacing.s)

            List(selection: $selection) {
                if let dictations = filtered.first(where: { $0.kind == .dictations }) {
                    ProjectRow(project: dictations)
                        .tag(dictations.id)
                        .listRowSeparator(.hidden)
                }
                Section {
                    ForEach(filtered.filter { $0.kind == .regular }) { project in
                        ProjectRow(project: project)
                            .tag(project.id)
                            .contextMenu { menu(for: project) }
                            .listRowSeparator(.hidden)
                    }
                } header: {
                    if !filtered.filter({ $0.kind == .regular }).isEmpty {
                        Text("Projects")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.inkTertiary)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .searchable(text: $search, placement: .sidebar, prompt: Text("Search transcripts"))

            ModelStatusFooter()
        }
        .background(Theme.sidebar)
        .alert("Rename project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                renaming?.title = renameText
                try? app.context.save()
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private var newProjectButton: some View {
        Button {
            app.createProject()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Theme.accent))
                Text("New project")
                    .font(Theme.Fonts.ui(13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text("⌘N").font(Theme.Fonts.ui(11)).foregroundStyle(Theme.inkTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clayCard(radius: Theme.Radius.medium, fill: Theme.cardRaised)
    }

    private var filtered: [Project] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return projects }
        return projects.filter { project in
            project.title.localizedCaseInsensitiveContains(q)
                || (project.entries ?? []).contains { $0.text.localizedCaseInsensitiveContains(q) }
        }
    }

    @ViewBuilder
    private func menu(for project: Project) -> some View {
        Button("Rename…") {
            renameText = project.title
            renaming = project
        }
        Button("Delete", role: .destructive) { app.delete(project) }
    }
}

struct ProjectRow: View {
    let project: Project

    var body: some View {
        HStack(spacing: 10) {
            if project.kind == .dictations {
                Image(systemName: "keyboard")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(project.title)
                    .font(Theme.Fonts.ui(13, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if !project.preview.isEmpty {
                    Text(project.preview)
                        .font(Theme.Fonts.farsi(12, weight: .light))
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/// Shows which model is active and whether it's ready.
struct ModelStatusFooter: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(Theme.Fonts.ui(11, weight: .medium))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
            Spacer()
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.inkSecondary)
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
        .padding(.horizontal, Theme.Spacing.m + 4)
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Divider().opacity(0.6) }
    }

    private var label: String {
        let name = app.models.selectedModel.displayName
        switch app.engineState {
        case .ready: return name
        case .loading: return String(localized: "Loading \(name)…")
        case .noModel: return String(localized: "No model downloaded")
        case .failed: return String(localized: "Model failed to load")
        }
    }

    private var color: Color {
        switch app.engineState {
        case .ready: return .green
        case .loading: return Theme.accent
        case .noModel, .failed: return Theme.recording
        }
    }
}
