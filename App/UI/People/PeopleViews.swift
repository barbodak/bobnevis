import BobnevisCore
import BobnevisStorage
import SwiftData
import SwiftUI

/// A colored circle with the person's initial.
struct PersonAvatar: View {
    let person: Person
    var size: CGFloat = 28

    var color: Color { SpeakerColors.color(person.colorIndex) }

    var body: some View {
        Text(String(person.name.prefix(1)).uppercased())
            .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(LinearGradient(colors: [color.opacity(0.85), color], startPoint: .top, endPoint: .bottom)))
            .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
    }
}

/// "People" in the sidebar: your contacts, most talkative first.
struct SidebarPeopleSection: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \Person.name) private var people: [Person]
    @State private var showAll = false
    static let collapsedCount = 5

    var body: some View {
        let _ = app.people.version
        VStack(alignment: .leading, spacing: 2) {
            SidebarSectionHeader(title: String(localized: "People"))
            if people.isEmpty {
                Text("Click a speaker's name in a talk to save them as a contact.")
                    .font(Theme.Fonts.ui(11))
                    .foregroundStyle(Theme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            } else {
                let shown = showAll ? people : Array(people.prefix(Self.collapsedCount))
                ForEach(shown) { person in row(person) }
                if people.count > Self.collapsedCount {
                    Button(showAll ? String(localized: "Show less") : String(localized: "Show all (\(people.count))")) {
                        withAnimation(Motion.boing) { showAll.toggle() }
                    }
                    .buttonStyle(.plain)
                    .font(Theme.Fonts.ui(11, weight: .medium))
                    .foregroundStyle(Theme.inkSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(.bottom, Theme.Spacing.s)
    }

    private func row(_ person: Person) -> some View {
        let selected = app.selectedPersonID == person.id
        return Button {
            withAnimation(Motion.boing) { app.selectedPersonID = person.id }
        } label: {
            HStack(spacing: 9) {
                PersonAvatar(person: person, size: 24)
                Text(person.name)
                    .font(Theme.Fonts.ui(13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if person.voiceprintCount > 0 {
                    Image(systemName: "waveform")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.inkTertiary)
                        .help(String(localized: "Bobnevis knows this voice"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .fill(selected ? Theme.selection : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Delete contact", role: .destructive) { app.people.delete(person) }
        }
    }
}

/// One person's page: who they are across every talk.
struct PersonView: View {
    @Environment(AppModel.self) private var app
    @Bindable var person: Person
    @State private var nameDraft = ""
    @State private var confirmDelete = false
    @State private var renaming = false

    var body: some View {
        let _ = app.people.version
        let stats = app.people.stats(for: person)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                header(stats)
                if stats.appearances.isEmpty {
                    empty
                } else {
                    numbers(stats)
                    HStack(alignment: .top, spacing: Theme.Spacing.m) {
                        if !stats.together.isEmpty { together(stats) }
                        if !stats.topWords.isEmpty { words(stats) }
                    }
                    talks(stats)
                }
            }
            .padding(40)
            .frame(maxWidth: Theme.contentWidth + 112, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle(person.name)
        .confirmationDialog("Delete \(person.name)?", isPresented: $confirmDelete) {
            Button("Delete contact", role: .destructive) { app.people.delete(person) }
        } message: {
            Text("Their talks stay; the speakers just go back to unnamed.")
        }
    }

    // MARK: Parts

    private func header(_ stats: PeopleService.Stats) -> some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            PersonAvatar(person: person, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(person.name)
                    .font(Theme.Fonts.display(28))
                    .foregroundStyle(Theme.ink)
                    .onTapGesture(count: 2) { nameDraft = person.name; renaming = true }
                    .popover(isPresented: $renaming) {
                        HStack {
                            TextField(String(localized: "Name"), text: $nameDraft)
                                .textFieldStyle(.roundedBorder).frame(width: 180)
                                .onSubmit { app.people.rename(person, to: nameDraft); renaming = false }
                            Button("Save") { app.people.rename(person, to: nameDraft); renaming = false }
                                .keyboardShortcut(.defaultAction)
                        }
                        .padding(12)
                    }
                HStack(spacing: 6) {
                    Text(person.tag)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.selection))
                        .textSelection(.enabled)
                        .help(String(localized: "Their tag in exports. It never changes."))
                    if person.voiceprintCount > 0 {
                        Label(String(localized: "Voice learned from \(fa(person.voiceprintCount)) talks"), systemImage: "waveform")
                    } else {
                        Label(String(localized: "Voice not learned yet"), systemImage: "waveform.slash")
                    }
                    if let last = stats.lastSeen {
                        Text("·")
                        Text("Last heard \(last.formatted(.relative(presentation: .named)))")
                    }
                }
                .font(Theme.Fonts.ui(12))
                .foregroundStyle(Theme.inkTertiary)
            }
            Spacer()
            Menu {
                Button("Rename…") { nameDraft = person.name; renaming = true }
                Button("Delete contact…", role: .destructive) { confirmDelete = true }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 16))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            LivelyMascot(mood: .idle).frame(width: 90, height: 90)
            Text("No talks yet")
                .font(Theme.Fonts.display(18)).foregroundStyle(Theme.ink)
            Text("In any talk with speakers, click a speaker's name and pick \(person.name). Bobnevis then learns the voice and suggests them in new recordings.")
                .font(Theme.Fonts.body).foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Spacing.xl)
        .clayCard(radius: Theme.Radius.large, fill: Theme.card)
    }

    private func numbers(_ stats: PeopleService.Stats) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Theme.Spacing.m)], spacing: Theme.Spacing.m) {
            StatTile(value: fa(stats.talks), label: String(localized: "Talks"), symbol: "bubble.left.and.bubble.right.fill")
            StatTile(value: stats.seconds.clockString, label: String(localized: "Speaking time"), symbol: "clock.fill")
            StatTile(value: fa(stats.words), label: String(localized: "Words spoken"), symbol: "text.word.spacing")
            StatTile(value: stats.wordsPerMinute > 0 ? fa(stats.wordsPerMinute) : "–", label: String(localized: "Words per minute"), symbol: "speedometer")
            StatTile(value: fa(Int((stats.averageShare * 100).rounded())) + (Prefs.isFarsiUI ? "٪" : "%"),
                     label: String(localized: "Of the talking, on average"), symbol: "chart.pie.fill")
            StatTile(value: fa(stats.projects), label: String(localized: "Projects"), symbol: "folder.fill")
        }
    }

    private func together(_ stats: PeopleService.Stats) -> some View {
        Card(title: String(localized: "Talks most with")) {
            ForEach(stats.together.prefix(5), id: \.person.id) { item in
                Button { app.selectedPersonID = item.person.id } label: {
                    HStack(spacing: 8) {
                        PersonAvatar(person: item.person, size: 22)
                        Text(item.person.name).font(Theme.Fonts.ui(13)).foregroundStyle(Theme.ink)
                        Spacer()
                        Text(String(localized: "\(fa(item.count)) talks")).font(Theme.Fonts.ui(11)).foregroundStyle(Theme.inkTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func words(_ stats: PeopleService.Stats) -> some View {
        Card(title: String(localized: "Words they use most")) {
            let maxCount = stats.topWords.first?.count ?? 1
            ForEach(stats.topWords.prefix(8), id: \.word) { item in
                HStack(spacing: 8) {
                    Text(item.word).font(Theme.Fonts.farsi(14)).foregroundStyle(Theme.ink)
                        .frame(width: 90, alignment: .leading).lineLimit(1)
                    GeometryReader { geo in
                        Capsule().fill(PersonAvatar(person: person).color.opacity(0.7))
                            .frame(width: max(6, geo.size.width * CGFloat(item.count) / CGFloat(maxCount)))
                    }
                    .frame(height: 6)
                    Text(fa(item.count)).font(Theme.Fonts.ui(11)).foregroundStyle(Theme.inkTertiary).monospacedDigit()
                }
            }
        }
    }

    private func talks(_ stats: PeopleService.Stats) -> some View {
        Card(title: String(localized: "Talks")) {
            ForEach(stats.appearances) { item in
                Button {
                    if let project = item.entry.project { app.selectedProjectID = project.id }
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.entry.project?.title ?? "—").font(Theme.Fonts.ui(13, weight: .medium)).foregroundStyle(Theme.ink)
                            Text(item.entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(Theme.Fonts.ui(11)).foregroundStyle(Theme.inkTertiary)
                        }
                        Spacer()
                        // Their share of the talking in this section.
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.selection).frame(width: 80, height: 6)
                            Capsule().fill(PersonAvatar(person: person).color).frame(width: max(4, 80 * item.share), height: 6)
                        }
                        .environment(\.layoutDirection, .leftToRight)
                        Text(item.seconds.clockString).font(Theme.Fonts.ui(11)).foregroundStyle(Theme.inkSecondary).monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func fa(_ n: Int) -> String { Prefs.isFarsiUI ? String(n).persianDigits : String(n) }
}

private struct StatTile: View {
    let value: String
    let label: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
            Text(value).font(Theme.Fonts.display(24)).foregroundStyle(Theme.ink).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(Theme.Fonts.ui(11)).foregroundStyle(Theme.inkTertiary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.m)
        .clayCard(radius: Theme.Radius.medium, fill: Theme.card)
    }
}

private struct Card<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Theme.Fonts.ui(12, weight: .semibold)).foregroundStyle(Theme.inkSecondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.m)
        .clayCard(radius: Theme.Radius.medium, fill: Theme.card)
    }
}
