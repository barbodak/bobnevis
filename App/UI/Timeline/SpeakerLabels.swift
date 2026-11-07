import AppKit
import BobnevisCore
import BobnevisStorage
import SwiftUI

/// Speaker colors (by speaker number, or by the contact's color).
enum SpeakerColors {
    static let all: [Color] = [Theme.accent, Color(hex: 0x3B82C4), Color(hex: 0x2E9E6B), Color(hex: 0x9B5DE5),
                               Color(hex: 0xD6455D), Color(hex: 0xC99A06)]

    static func color(_ index: Int) -> Color { all[((index % all.count) + all.count) % all.count] }
}

/// Builds the speaker name tags shown inside a section's text, and remembers the work:
/// the text ⇄ timing map and the tags are only recomputed when their inputs change
/// (not on every redraw or playback tick).
@MainActor
final class TranscriptCache {
    private var mapKey: (text: String, segments: Data?)?
    private var map: [SegmentTextMap.Item] = []
    private var labelsKey: Int?
    private var labelsText: String?
    private var labels: [InlineLabel] = []

    /// Where each timed segment sits in the text.
    func items(_ entry: Entry, text: String) -> [SegmentTextMap.Item] {
        if let mapKey, mapKey.text == text, mapKey.segments == entry.segmentsData { return map }
        mapKey = (text, entry.segmentsData)
        map = SegmentTextMap.items(text: text, segments: entry.segments)
        return map
    }

    /// What decides the tags' look and placement, apart from the text.
    static func labelsKey(_ entry: Entry, app: AppModel, scheme: ColorScheme) -> Int {
        var hasher = Hasher()
        hasher.combine(entry.project?.showSpeakers == true)
        hasher.combine(entry.segmentsData)
        hasher.combine(entry.speakerNamesData)
        hasher.combine(entry.speakerPeopleData)
        hasher.combine(app.people.version)
        hasher.combine(scheme)
        hasher.combine(Prefs.isFarsiUI)
        return hasher.finalize()
    }

    /// A tag before each run of speech by one speaker (speakers on), or none.
    func labels(_ entry: Entry, text: String, key: Int, app: AppModel, scheme: ColorScheme) -> [InlineLabel] {
        if labelsKey == key, labelsText == text { return labels }
        labelsKey = key
        labelsText = text
        guard entry.project?.showSpeakers == true, entry.hasSpeakers else {
            labels = []
            return labels
        }
        let segments = entry.segments
        let rtl = PersianNormalizer.containsPersian(text)
        var out: [InlineLabel] = []
        var previous: Int?
        var suggested: Set<Int> = []
        for item in items(entry, text: text) where item.index < segments.count {
            let speaker = segments[item.index].speaker ?? -1
            guard speaker != previous else { continue }
            previous = speaker
            // The voice suggestion shows once, on the speaker's first paragraph.
            let suggestion = suggested.insert(speaker).inserted ? app.people.suggestion(entry, speaker) : nil
            let location = out.isEmpty ? 0 : item.range.location
            out.append(Self.tag(entry, speaker: speaker, suggestion: suggestion, location: location,
                                app: app, scheme: scheme, rtl: rtl))
        }
        labels = out
        return labels
    }

    // MARK: Drawing

    private static var imageCache: [String: (NSImage, [InlineLabel.Zone])] = [:]

    private static func tag(_ entry: Entry, speaker: Int, suggestion: Person?, location: Int,
                            app: AppModel, scheme: ColorScheme, rtl: Bool) -> InlineLabel {
        let person = speaker >= 0 ? app.people.confirmed(entry, speaker) : nil
        let name = app.people.displayName(entry, speaker)
        let colorIndex = person?.colorIndex ?? speaker
        let id = "\(speaker)|\(name)|\(person?.id.uuidString ?? "-")|\(colorIndex)|\(suggestion?.name ?? "-")|\(scheme)|\(rtl)"
        if let (image, zones) = imageCache[id] {
            return InlineLabel(location: location, image: image, zones: zones, id: id)
        }
        let color = speaker < 0 ? Theme.inkTertiary : SpeakerColors.color(colorIndex)
        let chip = render(ChipView(name: name, color: color, person: person, plus: person == nil), scheme: scheme)
        var parts: [(NSImage, [InlineLabel.Zone])] = [(chip, speaker >= 0 ? [.init(minX: 0, maxX: chip.size.width, action: .pick(speaker))] : [])]
        if let suggestion {
            let pill = render(SuggestionView(name: suggestion.name).environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight),
                              scheme: scheme)
            // ✓ and ✕ are 18 pt circles, 4 pt apart, 3 pt from the pill's trailing edge.
            let w = pill.size.width
            let no: ClosedRange<CGFloat> = rtl ? 3 ... 21 : (w - 21) ... (w - 3)
            let yes: ClosedRange<CGFloat> = rtl ? 25 ... 43 : (w - 43) ... (w - 25)
            parts.append((pill, [.init(minX: yes.lowerBound, maxX: yes.upperBound, action: .accept(speaker)),
                                 .init(minX: no.lowerBound, maxX: no.upperBound, action: .reject(speaker))]))
        }
        if rtl { parts.reverse() }
        let (image, zones) = compose(parts, gap: 6)
        imageCache[id] = (image, zones)
        return InlineLabel(location: location, image: image, zones: zones, id: id)
    }

    private static func render(_ view: some View, scheme: ColorScheme) -> NSImage {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        var image: NSImage?
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            image = renderer.nsImage
        }
        return image ?? NSImage(size: NSSize(width: 1, height: 1))
    }

    private static func compose(_ parts: [(NSImage, [InlineLabel.Zone])], gap: CGFloat) -> (NSImage, [InlineLabel.Zone]) {
        if parts.count == 1 { return parts[0] }
        let width = parts.reduce(0) { $0 + $1.0.size.width } + gap * CGFloat(parts.count - 1)
        let height = parts.map(\.0.size.height).max() ?? 1
        var zones: [InlineLabel.Zone] = []
        var x: CGFloat = 0
        for (image, partZones) in parts {
            zones += partZones.map { .init(minX: $0.minX + x, maxX: $0.maxX + x, action: $0.action) }
            x += image.size.width + gap
        }
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (part, _) in parts {
                part.draw(in: NSRect(x: x, y: (height - part.size.height) / 2, width: part.size.width, height: part.size.height))
                x += part.size.width + gap
            }
            return true
        }
        return (image, zones)
    }
}

/// The colored speaker name pill.
private struct ChipView: View {
    let name: String
    let color: Color
    let person: Person?
    let plus: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let person {
                PersonAvatar(person: person, size: 16)
            } else {
                Circle().fill(color).frame(width: 8, height: 8)
            }
            Text(name)
                .font(Theme.Fonts.ui(12, weight: .semibold))
                .foregroundStyle(color)
            Image(systemName: plus ? "person.crop.circle.badge.plus" : "chevron.down")
                .font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
        }
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.12)))
        .padding(1)
    }
}

/// "Sounds like Sara?" ✓ ✕
private struct SuggestionView: View {
    let name: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "waveform").font(.system(size: 9, weight: .semibold))
            Text("Sounds like \(name)?").font(Theme.Fonts.ui(11, weight: .medium))
            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                .frame(width: 18, height: 18).background(Circle().fill(Theme.accent.opacity(0.18)))
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                .frame(width: 18, height: 18).background(Circle().fill(Theme.selection))
        }
        .foregroundStyle(Theme.inkSecondary)
        .padding(.leading, 8).padding(.trailing, 3).padding(.vertical, 2)
        .background(Capsule().strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
    }
}
