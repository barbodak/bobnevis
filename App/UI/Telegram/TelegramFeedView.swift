import AppKit
import BobnevisCore
import BobnevisStorage
import BobnevisTelegram
import SwiftUI

/// The Telegram bot's feed: one page titled with the bot's name, split into the bot's
/// private chats and each group it's in. Every message shows who sent it and when.
/// Voice notes are never stored, only their text.
struct TelegramFeedView: View {
    @Environment(AppModel.self) private var app
    @Bindable var project: Project

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                header
                if sections.isEmpty {
                    empty
                } else {
                    ForEach(sections) { section in
                        TelegramChatSection(section: section)
                            .transition(.toyDrop)
                    }
                }
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 36)
            .frame(maxWidth: Theme.contentWidth + 96, alignment: .leading)
            .background(DocumentPaper())
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.vertical, Theme.Spacing.l)
            .frame(maxWidth: .infinity)
            .animation(Motion.boing, value: project.sortedEntries.map(\.id))
        }
        .background(Theme.background)
        .navigationTitle(project.title)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            ZStack {
                Circle().fill(Theme.info)
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.Palette.navy)
            }
            .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.telegram.botUsername.map { "@\($0)" } ?? project.title)
                    .font(Theme.Fonts.display(26))
                    .foregroundStyle(Theme.ink)
                    .environment(\.layoutDirection, .leftToRight)
                HStack(spacing: 6) {
                    statusDot
                    Text(subtitle)
                        .font(Theme.Fonts.ui(12))
                        .foregroundStyle(Theme.inkTertiary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var statusDot: some View {
        let color: Color = {
            switch app.telegram.status {
            case .running: return .green
            case .connecting: return .orange
            case .error: return Theme.recording
            case .stopped: return Theme.inkTertiary
            }
        }()
        return Circle().fill(color).frame(width: 7, height: 7)
    }

    private var subtitle: String {
        let status: String = {
            switch app.telegram.status {
            case .running: return String(localized: "Online")
            case .connecting: return String(localized: "Connecting…")
            case .error: return String(localized: "Offline")
            case .stopped: return String(localized: "Off")
            }
        }()
        let messages = project.sortedEntries.count
        let groups = Set(project.sortedEntries.compactMap { $0.chatTitle == nil ? nil : $0.chatKey }).count
        return String(localized: "\(status) · \(messages) messages · \(groups) groups") + " · " + String(localized: "Voice notes aren't saved, only their text.")
    }

    private var empty: some View {
        VStack(spacing: Theme.Spacing.m) {
            LivelyMascot(mood: .idle).frame(width: 90, height: 90)
            Text("No messages yet")
                .font(Theme.Fonts.display(18))
                .foregroundStyle(Theme.ink)
            Text("Send or forward a voice note to the bot, or add it to a group. Transcripts show up here, grouped by chat.")
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.xl)
    }

    // MARK: Grouping

    /// Private chats with the bot first, then each group, most recently active first.
    private var sections: [TelegramChatSection.Model] {
        var byKey: [String: [Entry]] = [:]
        for entry in project.sortedEntries {
            let key = entry.chatTitle == nil ? "bot" : (entry.chatKey ?? entry.chatTitle ?? "?")
            byKey[key, default: []].append(entry)
        }
        let models = byKey.map { key, entries in
            TelegramChatSection.Model(id: key, title: key == "bot" ? nil : entries.last?.chatTitle,
                                      entries: entries)
        }
        return models.sorted { a, b in
            if a.isBot != b.isBot { return a.isBot }
            return (a.entries.last?.createdAt ?? .distantPast) > (b.entries.last?.createdAt ?? .distantPast)
        }
    }
}

/// One chat: the bot's private chats, or a group.
struct TelegramChatSection: View {
    struct Model: Identifiable {
        let id: String
        /// nil = private chats with the bot.
        let title: String?
        let entries: [Entry]
        var isBot: Bool { title == nil }
    }

    let section: Model
    @State private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Button { withAnimation(Motion.jelly) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: section.isBot ? "person.crop.circle.fill" : "person.3.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(section.isBot ? Theme.accent : Theme.Palette.navySoft)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(section.isBot ? Theme.accentSoft : Theme.info.opacity(0.6)))
                    Text(section.title ?? String(localized: "Bot (private chats)"))
                        .font(Theme.Fonts.ui(15, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Text(countText)
                        .font(Theme.Fonts.ui(11, weight: .medium))
                        .foregroundStyle(Theme.inkTertiary)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.selection.opacity(0.7)))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.inkTertiary)
                        .rotationEffect(.degrees(expanded ? 0 : 90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(section.entries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider().overlay(Theme.line).padding(.leading, 40) }
                        TelegramMessageRow(entry: entry)
                    }
                }
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .fill(Theme.background.opacity(0.55)))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .strokeBorder(Theme.line, lineWidth: 0.5))
            }
        }
    }

    private var countText: String {
        let n = String(section.entries.count)
        return Prefs.isFarsiUI ? n.persianDigits : n
    }
}

/// "Sara · 14:32 · voice 0:12" followed by the transcript.
struct TelegramMessageRow: View {
    @Environment(AppModel.self) private var app
    let entry: Entry
    @State private var hovering = false
    @State private var copied = false

    static let colors: [Color] = [Theme.accent, Color(hex: 0x3B82C4), Color(hex: 0x2E9E6B), Color(hex: 0x9B5DE5),
                                  Color(hex: 0xD6455D), Color(hex: 0xC99A06)]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(initial)
                .font(Theme.Fonts.ui(12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(color))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(entry.senderName ?? String(localized: "Someone"))
                        .font(Theme.Fonts.ui(12.5, weight: .semibold))
                        .foregroundStyle(color)
                        .lineLimit(1)
                    Text(timeText)
                        .font(Theme.Fonts.ui(11))
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                        .fixedSize()
                    Label(durationText, systemImage: mediaIcon)
                        .font(Theme.Fonts.ui(11))
                        .foregroundStyle(Theme.inkTertiary)
                        .labelStyle(.titleAndIcon)
                        .lineLimit(1)
                        .fixedSize()
                        .help(mediaText)
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        IconButton(systemName: copied ? "checkmark" : "doc.on.doc", help: String(localized: "Copy text"), size: 24) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(entry.text, forType: .string)
                            copied = true
                            Task { try? await Task.sleep(for: .seconds(1.2)); copied = false }
                        }
                        IconButton(systemName: "trash", help: String(localized: "Delete"), size: 24) {
                            withAnimation(Motion.boing) {
                                app.context.delete(entry)
                                try? app.context.save()
                            }
                        }
                    }
                    .opacity(hovering || copied ? 1 : 0.35)
                }
                if let by = entry.forwardedBy {
                    Label(String(localized: "forwarded by \(by)"), systemImage: "arrowshape.turn.up.right.fill")
                        .font(Theme.Fonts.ui(11))
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                }
                if entry.text.isEmpty {
                    Text("No speech found.")
                        .font(Theme.Fonts.ui(12))
                        .foregroundStyle(Theme.inkTertiary)
                } else {
                    TranscriptText(text: entry.text)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(hovering ? Theme.highlight : .clear)
        .onHover { hovering = $0 }
    }

    private var initial: String { String((entry.senderName ?? "?").prefix(1)).uppercased() }

    private var color: Color {
        let name = entry.senderName ?? ""
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Self.colors[hash % Self.colors.count]
    }

    private var mediaIcon: String {
        switch entry.sourceName ?? "" {
        case "voice": return "waveform"
        case "video", "video note": return "video.fill"
        default: return "doc"
        }
    }

    /// "14:32" today, otherwise "۱۲ آبان، 14:32".
    private var timeText: String {
        Calendar.current.isDateInToday(entry.createdAt)
            ? entry.createdAt.formatted(date: .omitted, time: .shortened)
            : entry.createdAt.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    private var durationText: String { entry.duration > 0 ? entry.duration.clockString : "" }

    private var mediaText: String {
        let kind: String = {
            switch entry.sourceName ?? "" {
            case "voice": return String(localized: "Voice note")
            case "video note": return String(localized: "Video note")
            case "video": return String(localized: "Video")
            default: return entry.sourceName ?? ""
            }
        }()
        return entry.duration > 0 ? "\(kind) · \(entry.duration.clockString)" : kind
    }
}
