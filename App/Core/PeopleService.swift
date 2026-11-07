import BobnevisCore
import BobnevisStorage
import Foundation
import Observation
import SwiftData

/// Contacts: speakers in any section can be linked to a person, so a name carries
/// across talks, their voice is recognized in new recordings, and stats add up.
///
/// Voice matching compares SpeakerKit's per-speaker fingerprints (cosine distance).
/// Calibrated on separate recordings: the same voice ≈ 0.06–0.27, different people ≥ 0.65.
/// Matches are only ever *suggested*; the user confirms them.
@MainActor
@Observable
final class PeopleService {
    /// Below this a voice is suggested as the person.
    static let suggestBelow: Float = 0.4
    /// …and only if it beats the next closest person by at least this much.
    static let margin: Float = 0.08

    /// Bumped on every change so views that compute stats refresh.
    private(set) var version = 0
    @ObservationIgnored private weak var app: AppModel?

    init(app: AppModel) { self.app = app }

    static let palette = [0, 1, 2, 3, 4, 5]

    // MARK: Lookup

    func all() -> [Person] {
        guard let app else { return [] }
        return (try? app.context.fetch(FetchDescriptor<Person>(sortBy: [SortDescriptor(\.name)]))) ?? []
    }

    func person(_ id: UUID?) -> Person? {
        guard let app, let id else { return nil }
        return try? app.context.fetch(FetchDescriptor<Person>(predicate: #Predicate { $0.id == id })).first
    }

    /// The confirmed contact for a speaker in a section.
    func confirmed(_ entry: Entry, _ speaker: Int) -> Person? {
        guard let link = entry.speakerPeople[speaker], link.confirmed else { return nil }
        return person(link.person)
    }

    /// A voice-match suggestion for a speaker (not yet confirmed).
    func suggestion(_ entry: Entry, _ speaker: Int) -> Person? {
        guard let link = entry.speakerPeople[speaker], !link.confirmed else { return nil }
        return person(link.person)
    }

    /// What to call a speaker: their contact, a name typed for this section, or "Speaker N".
    func displayName(_ entry: Entry, _ speaker: Int) -> String {
        if speaker < 0 { return String(localized: "Unknown") }
        return confirmed(entry, speaker)?.name ?? entry.speakerNames[speaker] ?? SpeakerService.defaultName(speaker)
    }

    // MARK: Changes

    @discardableResult
    func create(named name: String, from entry: Entry? = nil, speaker: Int? = nil) -> Person {
        let count = all().count
        let person = Person(name: name, colorIndex: count % Self.palette.count)
        app?.context.insert(person)
        if let entry, let speaker { link(entry, speaker, to: person) } else { save() }
        return person
    }

    /// "This speaker is <person>": confirmed, and their voice is learned.
    func link(_ entry: Entry, _ speaker: Int, to person: Person) {
        var links = entry.speakerPeople
        // One person per section: move them off any other speaker here.
        for (s, l) in links where l.person == person.id && s != speaker { links[s] = nil }
        links[speaker] = SpeakerLink(person: person.id, confirmed: true)
        entry.speakerPeople = links
        var names = entry.speakerNames
        names[speaker] = nil // the contact's name takes over
        entry.speakerNames = names
        if let voice = entry.speakerEmbeddings[speaker] { person.learnVoice(voice) }
        save()
        refreshSuggestions()
    }

    func unlink(_ entry: Entry, _ speaker: Int) {
        var links = entry.speakerPeople
        links[speaker] = nil
        entry.speakerPeople = links
        save()
    }

    /// "Not <person>": drop the suggestion and never suggest them for this speaker again.
    func reject(_ entry: Entry, _ speaker: Int) {
        guard let link = entry.speakerPeople[speaker] else { return }
        var rejections = entry.speakerRejections
        rejections[speaker, default: []].insert(link.person)
        entry.speakerRejections = rejections
        unlink(entry, speaker)
        suggest(in: entry)
        save()
    }

    func rename(_ person: Person, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        person.name = trimmed
        save()
    }

    func delete(_ person: Person) {
        guard let app else { return }
        for entry in entriesWithLinks() {
            var links = entry.speakerPeople
            let before = links.count
            links = links.filter { $0.value.person != person.id }
            if links.count != before { entry.speakerPeople = links }
        }
        if app.selectedPersonID == person.id { app.selectedPersonID = nil }
        app.context.delete(person)
        save()
    }

    // MARK: Voice suggestions

    /// Suggests contacts for the unconfirmed speakers of one section, from their voices.
    func suggest(in entry: Entry) {
        let people = all().filter { $0.voiceprint != nil }
        let voices = entry.speakerEmbeddings
        guard !people.isEmpty, !voices.isEmpty else { return }
        var links = entry.speakerPeople
        let rejections = entry.speakerRejections
        let taken = Set(links.values.filter(\.confirmed).map(\.person))
        // Drop old suggestions; recompute.
        links = links.filter { $0.value.confirmed }
        var best: [(speaker: Int, person: UUID, distance: Float)] = []
        for (speaker, voice) in voices where links[speaker] == nil {
            let ranked = people
                .filter { !taken.contains($0.id) && !(rejections[speaker]?.contains($0.id) ?? false) }
                .compactMap { p in p.voiceprint.flatMap { Person.distance(voice, $0) }.map { (p.id, $0) } }
                .sorted { $0.1 < $1.1 }
            guard let first = ranked.first, first.1 < Self.suggestBelow else { continue }
            if ranked.count > 1, ranked[1].1 - first.1 < Self.margin { continue }
            best.append((speaker, first.0, first.1))
        }
        // A person is suggested for at most one speaker per section (the closest voice).
        for match in best.sorted(by: { $0.distance < $1.distance }) where !links.values.contains(where: { $0.person == match.person }) {
            links[match.speaker] = SpeakerLink(person: match.person, confirmed: false, distance: match.distance)
        }
        if links != entry.speakerPeople { entry.speakerPeople = links }
    }

    /// Re-runs suggestions everywhere (after a voice was learned or a contact was added).
    func refreshSuggestions() {
        guard let app else { return }
        let entries = (try? app.context.fetch(FetchDescriptor<Entry>())) ?? []
        for entry in entries where entry.speakerEmbeddingsData != nil { suggest(in: entry) }
        save()
    }

    private func save() {
        try? app?.context.save()
        version += 1
    }

    private func entriesWithLinks() -> [Entry] {
        guard let app else { return [] }
        return ((try? app.context.fetch(FetchDescriptor<Entry>())) ?? []).filter { $0.speakerPeopleData != nil }
    }

    // MARK: Stats

    struct Appearance: Identifiable {
        let entry: Entry
        let speaker: Int
        let seconds: TimeInterval
        let words: Int
        /// Their share of all speaking in the section, 0…1.
        let share: Double
        var id: String { "\(entry.id)-\(speaker)" }
    }

    struct Stats {
        var appearances: [Appearance] = []
        var talks: Int { Set(appearances.map(\.entry.id)).count }
        var projects: Int { Set(appearances.compactMap { $0.entry.project?.id }).count }
        var seconds: TimeInterval { appearances.reduce(0) { $0 + $1.seconds } }
        var words: Int { appearances.reduce(0) { $0 + $1.words } }
        var wordsPerMinute: Int { seconds > 30 ? Int(Double(words) / (seconds / 60)) : 0 }
        var averageShare: Double { appearances.isEmpty ? 0 : appearances.reduce(0) { $0 + $1.share } / Double(appearances.count) }
        var firstSeen: Date? { appearances.map(\.entry.createdAt).min() }
        var lastSeen: Date? { appearances.map(\.entry.createdAt).max() }
        /// Who they talk with most: (person, sections together).
        var together: [(person: Person, count: Int)] = []
        /// Their most used words (stopwords removed).
        var topWords: [(word: String, count: Int)] = []
    }

    func stats(for person: Person) -> Stats {
        var stats = Stats()
        var togetherCounts: [UUID: Int] = [:]
        var wordCounts: [String: Int] = [:]
        for entry in entriesWithLinks() {
            let links = entry.speakerPeople
            guard let speaker = links.first(where: { $0.value.person == person.id && $0.value.confirmed })?.key else { continue }
            let time = entry.speakingTime
            let total = time.values.reduce(0, +)
            let seconds = time[speaker] ?? 0
            stats.appearances.append(Appearance(entry: entry, speaker: speaker, seconds: seconds,
                                                words: entry.wordsBySpeaker[speaker] ?? 0,
                                                share: total > 0 ? seconds / total : 0))
            for (s, l) in links where s != speaker && l.confirmed { togetherCounts[l.person, default: 0] += 1 }
            for seg in entry.segments where seg.speaker == speaker {
                for raw in seg.text.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation }) {
                    let w = String(raw).lowercased()
                    guard w.count >= 3, !Self.stopwords.contains(w), !w.allSatisfy(\.isNumber) else { continue }
                    wordCounts[w, default: 0] += 1
                }
            }
        }
        stats.appearances.sort { $0.entry.createdAt > $1.entry.createdAt }
        stats.together = togetherCounts.compactMap { id, n in self.person(id).map { ($0, n) } }.sorted { $0.count > $1.count }
        stats.topWords = wordCounts.filter { $0.value > 1 }.sorted { $0.value > $1.value }.prefix(12).map { ($0.key, $0.value) }
        return stats
    }

    /// Common Persian and English words that say nothing about a person.
    static let stopwords: Set<String> = [
        "این", "اون", "آن", "که", "را", "رو", "با", "از", "به", "در", "برای", "هم", "یک", "یه", "من", "تو", "ما", "شما",
        "او", "آنها", "اونا", "است", "هست", "بود", "شد", "می", "نمی", "خیلی", "دیگه", "دیگر", "چی", "چه", "اگر", "اگه",
        "ولی", "اما", "تا", "یا", "پس", "باید", "کنم", "کنیم", "کنید", "کرد", "کردم", "کنه", "داره", "دارم", "داریم",
        "هستش", "اینه", "اینو", "همه", "چون", "خب", "آره", "نه", "بله", "الان", "فقط", "بعد", "قبل", "وقتی", "روی",
        "the", "and", "you", "that", "this", "for", "with", "are", "was", "have", "but", "not", "they", "what", "can",
        "will", "just", "let", "there", "from", "your", "our", "all", "about", "would", "should", "into", "then",
    ]
}
