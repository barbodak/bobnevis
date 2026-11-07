import BobnevisCore
import BobnevisStorage
import SwiftData
import SwiftUI

/// Claude-style sidebar: search, pinned Dictations and Telegram, new-project button, then projects
/// grouped by recency. Custom-drawn (not List) so the look is fully ours.
struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Binding var selection: UUID?
    @Query(sort: \Project.updatedAt, order: .reverse) private var projects: [Project]
    @State private var search = ""
    @State private var renaming: Project?
    @Namespace private var selectionNS
    @State private var renameText = ""

    var body: some View {
        VStack(spacing: 0) {
            SearchField(text: $search)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.m)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    // Built-in feeds pinned on top: Dictations, then the Telegram bot.
                    let pinned = filtered.filter { $0.kind == .dictations } + filtered.filter { $0.kind == .telegram }
                    ForEach(pinned) { project in row(project) }
                    // New project sits right under the pinned feeds, above your projects.
                    newProjectButton
                        .padding(.horizontal, Theme.Spacing.xs)
                        .padding(.top, pinned.isEmpty ? 0 : Theme.Spacing.s)
                        .padding(.bottom, Theme.Spacing.s)
                    if search.isEmpty { SidebarPeopleSection() }
                    ForEach(groups, id: \.title) { group in
                        SidebarSectionHeader(title: group.title)
                        ForEach(group.projects) { project in
                            row(project)
                                .contextMenu { menu(for: project) }
                        }
                    }
                    if filtered.isEmpty && !search.isEmpty {
                        Text("No matches")
                            .font(Theme.Fonts.ui(12))
                            .foregroundStyle(Theme.inkTertiary)
                            .padding(Theme.Spacing.m)
                    }
                }
                .padding(.horizontal, Theme.Spacing.s)
                .padding(.bottom, Theme.Spacing.m)
            }

            ModelStatusFooter()
        }
        .background(Theme.sidebar)
        .alert("Rename project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                renaming?.title = renameText
                renaming?.titleIsAuto = false
                try? app.context.save()
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    @ViewBuilder
    private func row(_ project: Project) -> some View {
        if project.kind == .telegram {
            TelegramBotRow(project: project) {
                app.selectedTelegramChat = nil
                selection = project.id
            }
        } else {
            ProjectRow(project: project, isSelected: selection == project.id && app.selectedPersonID == nil, selectionNS: selectionNS) {
                withAnimation(Motion.boing) { selection = project.id }
            }
        }
    }

    private var newProjectButton: some View {
        Button {
            app.createProject()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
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

    private struct Group { let title: String; let projects: [Project] }

    /// Today / Yesterday / Previous 7 days / Older, like chat apps.
    private var groups: [Group] {
        let regular = filtered.filter { $0.kind == .regular }
        let cal = Calendar.current
        let now = Date()
        var buckets: [(String, [Project])] = [
            (String(localized: "Today"), []), (String(localized: "Yesterday"), []),
            (String(localized: "Previous 7 days"), []), (String(localized: "Older"), []),
        ]
        for p in regular {
            if cal.isDateInToday(p.updatedAt) { buckets[0].1.append(p) }
            else if cal.isDateInYesterday(p.updatedAt) { buckets[1].1.append(p) }
            else if let days = cal.dateComponents([.day], from: p.updatedAt, to: now).day, days < 7 { buckets[2].1.append(p) }
            else { buckets[3].1.append(p) }
        }
        return buckets.filter { !$0.1.isEmpty }.map { Group(title: $0.0, projects: $0.1) }
    }

    @ViewBuilder
    private func menu(for project: Project) -> some View {
        Button("Rename…") {
            renameText = project.title
            renaming = project
        }
        if AutoTitler.isAvailable {
            Button("Generate new title") { app.titler.regenerate(project) }
        }
        Button("Delete", role: .destructive) { app.delete(project) }
    }
}

struct SidebarSectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(Theme.Fonts.ui(11, weight: .semibold))
            .foregroundStyle(Theme.inkTertiary)
            .farsiAligned()
            .padding(.horizontal, 10)
            .padding(.top, Theme.Spacing.m)
            .padding(.bottom, 4)
    }
}

struct SearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.inkTertiary)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .font(Theme.Fonts.ui(12))
                .focused($focused)
                .onAppear {
                    // Don't grab keyboard focus on launch (macOS focuses the first field).
                    DispatchQueue.main.async { focused = false; NSApp.keyWindow?.makeFirstResponder(nil) }
                }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.inkTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .fill(Theme.background.opacity(focused ? 1 : 0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .strokeBorder(focused ? Theme.accent.opacity(0.5) : Theme.line, lineWidth: focused ? 1 : 0.5)
        )
    }
}

struct ProjectRow: View {
    let project: Project
    let isSelected: Bool
    var selectionNS: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if project.kind != .regular {
                    Image(systemName: project.kind == .telegram ? "paperplane.fill" : "keyboard")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Theme.accentSoft))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.title)
                        .font(Theme.Fonts.ui(13, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    if !project.preview.isEmpty {
                        Text(project.preview)
                            .font(Theme.Fonts.farsi(11.5, weight: .light))
                            .foregroundStyle(Theme.inkTertiary)
                            .lineLimit(1)
                    }
                }
                .farsiAligned()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    if hovering && !isSelected {
                        RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous)
                            .fill(Theme.selection.opacity(0.45))
                    }
                    if isSelected {
                        // One pill that slides between rows (matched geometry).
                        RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous)
                            .fill(Theme.selection)
                            .matchedGeometryEffect(id: "selection", in: selectionNS)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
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
                .help(helpText)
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
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 0.5) }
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

    private var helpText: String {
        if case .failed(let message) = app.engineState { return message }
        return label
    }

    private var color: Color {
        switch app.engineState {
        case .ready: return .green
        case .loading: return Theme.accent
        case .noModel, .failed: return Theme.recording
        }
    }
}
