import AppKit
import BobnevisCore
import BobnevisStorage
import BobnevisTelegram
import SwiftUI

// MARK: - Model

/// One Telegram chat in the feed: a group, or a private chat with one person.
struct TelegramChat: Identifiable, Hashable {
    let id: String          // chatKey
    let title: String
    let isGroup: Bool
    let entries: [Entry]

    var last: Entry? { entries.last }

    static func == (a: TelegramChat, b: TelegramChat) -> Bool { a.id == b.id && a.entries.count == b.entries.count }
    func hash(into h: inout Hasher) { h.combine(id) }

    /// All chats in the feed, most recently active first.
    static func list(in project: Project) -> [TelegramChat] {
        var byKey: [String: [Entry]] = [:]
        for entry in project.sortedEntries {
            byKey[entry.chatKey ?? "private", default: []].append(entry)
        }
        return byKey.map { key, entries in
            let isGroup = entries.contains { $0.chatTitle != nil }
            let title = isGroup
                ? (entries.last(where: { $0.chatTitle != nil })?.chatTitle ?? "?")
                : (entries.last(where: { $0.senderName != nil })?.senderName ?? String(localized: "Private chat"))
            return TelegramChat(id: key, title: title, isGroup: isGroup, entries: entries)
        }
        .sorted { ($0.last?.createdAt ?? .distantPast) > ($1.last?.createdAt ?? .distantPast) }
    }
}

// MARK: - Avatar

/// The chat's Telegram picture, or a colored circle with its initial.
struct TelegramAvatar: View {
    @Environment(AppModel.self) private var app
    let chatKey: String?
    let title: String
    var isGroup = false
    var size: CGFloat = 36

    static let colors: [Color] = [Theme.accent, Color(hex: 0x3B82C4), Color(hex: 0x2E9E6B), Color(hex: 0x9B5DE5),
                                  Color(hex: 0xD6455D), Color(hex: 0xC99A06)]

    static func color(for name: String) -> Color {
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return colors[hash % colors.count]
    }

    var body: some View {
        Group {
            if let image = app.telegram.avatar(for: chatKey) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Self.color(for: title)
                    Text(String(title.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                        .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(alignment: .bottomTrailing) {
            if isGroup && size >= 30 {
                Image(systemName: "person.2.fill")
                    .font(.system(size: size * 0.22, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(size * 0.07)
                    .background(Circle().fill(Theme.Palette.navySoft))
                    .overlay(Circle().strokeBorder(Theme.sidebar, lineWidth: 1.5))
                    .offset(x: 2, y: 2)
            }
        }
    }
}

// MARK: - Sidebar (chat picker)

/// Replaces the project list while the Telegram feed is open: a back button, the bot,
/// search, and every chat (each group and each person) with its picture.
struct TelegramChatSidebar: View {
    @Environment(AppModel.self) private var app
    @Bindable var project: Project
    @State private var search = ""
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Button {
                    app.selectedTelegramChat = nil
                    app.selectedProjectID = app.project(with: app.projectBeforeTelegram) != nil ? app.projectBeforeTelegram : nil
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: Prefs.isFarsiUI ? "chevron.right" : "chevron.left")
                            .font(.system(size: 11, weight: .bold))
                        Text("Projects")
                            .font(Theme.Fonts.ui(12, weight: .semibold))
                    }
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Theme.accentSoft.opacity(0.6)))
                }
                .buttonStyle(JellyPressStyle())
                .keyboardShortcut(.escape, modifiers: [])
                .scaleEffect(appeared ? 1 : 0.6, anchor: .leading)
                .opacity(appeared ? 1 : 0)

                HStack(spacing: 10) {
                    // The visible badge is drawn by the sliding overlay (BotHeroOverlay).
                    BotHeroContent(expanded: true, title: app.telegram.botUsername.map { "@\($0)" } ?? project.title,
                                   subtitle: statusText, dot: statusColor)
                        .opacity(0)
                        .background(GeometryReader { g in Color.clear.preference(key: BotHeroKey.self, value: ["header": g.frame(in: .named(BotHeroKey.space))]) })
                    Spacer(minLength: 0)
                }
                .padding(.top, 4)

                SearchField(text: $search)
                    .offset(y: appeared ? 0 : 14)
                    .opacity(appeared ? 1 : 0)
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.m)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(chats.enumerated()), id: \.element.id) { index, chat in
                        TelegramChatRow(chat: chat, isSelected: chat.id == app.selectedTelegramChat) {
                            withAnimation(Motion.boing) { app.selectedTelegramChat = chat.id }
                        }
                        // Toy-like entrance: rows bounce up one after another.
                        .offset(y: appeared ? 0 : 26)
                        .scaleEffect(appeared ? 1 : 0.92)
                        .opacity(appeared ? 1 : 0)
                        .animation(.spring(response: 0.45, dampingFraction: 0.62).delay(0.12 + Double(min(index, 12)) * 0.035), value: appeared)
                    }
                    if chats.isEmpty {
                        Text(search.isEmpty ? "No chats yet" : "No matches")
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
        .onAppear { withAnimation(.spring(response: 0.42, dampingFraction: 0.7).delay(0.08)) { appeared = true } }
    }

    private var allChats: [TelegramChat] { TelegramChat.list(in: project) }

    private var chats: [TelegramChat] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return allChats }
        return allChats.filter { chat in
            chat.title.localizedCaseInsensitiveContains(q)
                || chat.entries.contains { $0.text.localizedCaseInsensitiveContains(q) || ($0.senderName ?? "").localizedCaseInsensitiveContains(q) }
        }
    }


    private var statusColor: Color {
        switch app.telegram.status {
        case .running: return .green
        case .connecting: return .orange
        case .error: return Theme.recording
        case .stopped: return Theme.inkTertiary
        }
    }

    private var statusText: String {
        switch app.telegram.status {
        case .running: return String(localized: "Online")
        case .connecting: return String(localized: "Connecting…")
        case .error: return String(localized: "Offline")
        case .stopped: return String(localized: "Off")
        }
    }
}

struct TelegramChatRow: View {
    let chat: TelegramChat
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                TelegramAvatar(chatKey: chat.id, title: chat.title, isGroup: chat.isGroup, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(chat.title)
                            .font(Theme.Fonts.ui(13, weight: isSelected ? .bold : .semibold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let date = chat.last?.createdAt {
                            Text(Self.short(date))
                                .font(Theme.Fonts.ui(10.5))
                                .foregroundStyle(Theme.inkTertiary)
                                .fixedSize()
                        }
                    }
                    HStack(spacing: 6) {
                        Text(preview)
                            .font(Theme.Fonts.farsi(11.5, weight: .light))
                            .foregroundStyle(Theme.inkTertiary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(count)
                            .font(Theme.Fonts.ui(10, weight: .semibold))
                            .foregroundStyle(isSelected ? .white : Theme.inkSecondary)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(isSelected ? Theme.accent : Theme.selection))
                            .fixedSize()
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous)
                    .fill(isSelected ? Theme.selection : (hovering ? Theme.highlight : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var preview: String {
        guard let last = chat.last else { return "" }
        let text = last.text.isEmpty ? String(localized: "No speech found.") : last.text
        if chat.isGroup, let who = last.senderName { return "\(who): \(text)" }
        return text
    }

    private var count: String {
        let n = String(chat.entries.count)
        return Prefs.isFarsiUI ? n.persianDigits : n
    }

    static func short(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.day().month(.abbreviated))
    }
}

// MARK: - Detail (one chat)

/// The selected chat's transcripts, oldest at the top, newest at the bottom.
struct TelegramFeedView: View {
    @Environment(AppModel.self) private var app
    @Bindable var project: Project

    var body: some View {
        let chats = TelegramChat.list(in: project)
        let chat = chats.first { $0.id == app.selectedTelegramChat }
        if chat == nil {
            TelegramPickChatView(hasChats: !chats.isEmpty)
        } else {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    if let chat {
                        header(chat)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(chat.entries.enumerated()), id: \.element.id) { index, entry in
                                if index > 0 { Divider().overlay(Theme.line) }
                                TelegramMessageRow(entry: entry, showSender: chat.isGroup)
                                    .id(entry.id)
                                    .transition(.toyDrop)
                            }
                        }
                    } else {
                        empty
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 48)
                .padding(.vertical, 36)
                .frame(maxWidth: Theme.contentWidth + 96, alignment: .leading)
                .background(DocumentPaper())
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.vertical, Theme.Spacing.l)
                .frame(maxWidth: .infinity)
                .animation(Motion.boing, value: chat?.entries.map(\.id) ?? [])
            }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: chat?.id) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: chat?.entries.count) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
        }
        .background(Theme.background)
        .navigationTitle(chat?.title ?? project.title)
        }
    }

    private func header(_ chat: TelegramChat) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            TelegramAvatar(chatKey: chat.id, title: chat.title, isGroup: chat.isGroup, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(chat.title)
                    .font(Theme.Fonts.display(24))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                Text(subtitle(chat))
                    .font(Theme.Fonts.ui(12))
                    .foregroundStyle(Theme.inkTertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, Theme.Spacing.s)
    }

    private func subtitle(_ chat: TelegramChat) -> String {
        let kind = chat.isGroup ? String(localized: "Group") : String(localized: "Private chat")
        let n = chat.entries.count
        let people = Set(chat.entries.compactMap(\.senderName)).count
        var parts = [kind, String(localized: "\(n) voice notes")]
        if chat.isGroup, people > 0 { parts.append(String(localized: "\(people) people")) }
        parts.append(String(localized: "Voice notes aren't saved, only their text."))
        return parts.joined(separator: " · ")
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
}

/// "Sara · 14:32 · 0:12" followed by the transcript.
struct TelegramMessageRow: View {
    @Environment(AppModel.self) private var app
    let entry: Entry
    var showSender = true
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if showSender {
                TelegramAvatar(chatKey: nil, title: entry.senderName ?? "?", size: 28)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if showSender {
                        Text(entry.senderName ?? String(localized: "Someone"))
                            .font(Theme.Fonts.ui(12.5, weight: .semibold))
                            .foregroundStyle(TelegramAvatar.color(for: entry.senderName ?? "?"))
                            .lineLimit(1)
                    }
                    Text(timeText)
                        .font(Theme.Fonts.ui(11))
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                        .fixedSize()
                    if entry.duration > 0 {
                        Label(entry.duration.clockString, systemImage: mediaIcon)
                            .font(Theme.Fonts.ui(11))
                            .foregroundStyle(Theme.inkTertiary)
                            .lineLimit(1)
                            .fixedSize()
                    }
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
        .padding(.vertical, 14)
        .background(hovering ? Theme.highlight : .clear)
        .onHover { hovering = $0 }
    }

    private var timeText: String {
        Calendar.current.isDateInToday(entry.createdAt)
            ? entry.createdAt.formatted(date: .omitted, time: .shortened)
            : entry.createdAt.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    private var mediaIcon: String {
        switch entry.sourceName ?? "" {
        case "voice": return "waveform"
        case "video", "video note": return "video.fill"
        default: return "doc"
        }
    }
}

/// The bot's icon: a little clay paper plane on ice blue.
struct TelegramBotBadge: View {
    var size: CGFloat = 26
    var body: some View {
        ZStack {
            Circle().fill(Theme.info)
            Image(systemName: "paperplane.fill")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(Theme.Palette.navy)
                .offset(x: -size * 0.03, y: size * 0.02)
        }
        .frame(width: size, height: size)
        .shadow(color: Theme.Palette.navy.opacity(0.12), radius: 0, y: 1.5)
    }
}

/// The bot's row in the normal sidebar. Its icon and name fly up into the chat list header.
struct TelegramBotRow: View {
    @Environment(AppModel.self) private var app
    let project: Project
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                // The visible badge is drawn by the sliding overlay (BotHeroOverlay).
                BotHeroContent(expanded: false, title: app.telegram.botUsername.map { "@\($0)" } ?? project.title,
                               subtitle: Self.chatsText(project), dot: nil)
                    .opacity(0)
                    .background(GeometryReader { g in Color.clear.preference(key: BotHeroKey.self, value: ["row": g.frame(in: .named(BotHeroKey.space))]) })
                Spacer(minLength: 0)
                Image(systemName: Prefs.isFarsiUI ? "chevron.left" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.inkTertiary)
                    .offset(x: hovering ? (Prefs.isFarsiUI ? -2 : 2) : 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous)
                    .fill(hovering ? Theme.highlight : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Motion.jelly) { hovering = h } }
    }

    static func chatsText(_ project: Project) -> String {
        String(localized: "\(TelegramChat.list(in: project).count) chats")
    }
}

/// Flies its content to `target` with a spring when `open` flips; otherwise follows it
/// exactly (e.g. while the list scrolls).
private struct HeroMover<Content: View>: View {
    let target: CGRect?
    let open: Bool
    @ViewBuilder var content: () -> Content
    @State private var rect: CGRect?
    @State private var flyingUntil = Date.distantPast
    @State private var lastOpen: Bool?

    var body: some View {
        let r = rect ?? target ?? .zero
        ZStack(alignment: .leading) { content() }
            .frame(width: r.width, height: r.height, alignment: .leading)
            .position(x: r.midX, y: r.midY)
            .opacity(rect == nil ? 0 : 1)
            .onAppear { rect = target; lastOpen = open }
            .onChange(of: open) { _, _ in flyingUntil = Date().addingTimeInterval(0.9) }
            .onChange(of: target) { _, new in
                guard let new else { return } // keep the last spot while the slot is missing
                if lastOpen != open { lastOpen = open; flyingUntil = Date().addingTimeInterval(0.9) }
                if rect == nil {
                    rect = new
                } else if Date() < flyingUntil {
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) { rect = new }
                } else {
                    rect = new
                }
            }
    }
}

/// Where the bot badge sits in each sidebar ("row" in the project list, "header" in the chat list).
struct BotHeroKey: PreferenceKey {
    static let space = "sidebarHeroSpace"
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Badge + bot name + a subtitle line ("2 chats" / "Online").
struct BotHeroContent: View {
    var expanded: Bool
    var title: String
    var subtitle: String
    var dot: Color?

    var body: some View {
        HStack(spacing: 10) {
            TelegramBotBadge(size: expanded ? 36 : 30)
            VStack(alignment: .leading, spacing: expanded ? 1 : 2) {
                Text(title)
                    .font(Theme.Fonts.ui(expanded ? 16 : 13, weight: expanded ? .bold : .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .fixedSize()
                HStack(spacing: 5) {
                    if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                    Text(subtitle)
                        .font(Theme.Fonts.ui(11))
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }
}

/// The one visible bot badge, drawn above both sidebars at `rect` (owned and animated by
/// MainView, which outlives the sidebar swap), with its subtitle changing on the way.
struct BotHeroOverlay: View {
    @Environment(AppModel.self) private var app
    let rect: CGRect?
    let open: Bool

    var body: some View {
        if let rect, let project = app.existingTelegramProject() {
            ZStack(alignment: .leading) {
                BotHeroContent(expanded: open, title: app.telegram.botUsername.map { "@\($0)" } ?? project.title,
                               subtitle: open ? statusText : TelegramBotRow.chatsText(project),
                               dot: open ? statusColor : nil)
                    .id(open)
                    .transition(.toyPop)
            }
            .frame(width: rect.width, height: rect.height, alignment: .leading)
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
        }
    }

    private var statusColor: Color {
        switch app.telegram.status {
        case .running: return .green
        case .connecting: return .orange
        case .error: return Theme.recording
        case .stopped: return Theme.inkTertiary
        }
    }

    private var statusText: String {
        switch app.telegram.status {
        case .running: return String(localized: "Online")
        case .connecting: return String(localized: "Connecting…")
        case .error: return String(localized: "Offline")
        case .stopped: return String(localized: "Off")
        }
    }
}

/// Shown while no chat is picked: the snowy scene with Nevi.
struct TelegramPickChatView: View {
    var hasChats: Bool
    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            LivelyMascot(mood: .idle)
                .frame(width: 130, height: 130)
            VStack(spacing: 6) {
                Text(hasChats ? "Pick a chat" : "No messages yet")
                    .font(Theme.Fonts.display(22))
                    .foregroundStyle(Theme.ink)
                Text(hasChats ? "Choose a group or a person to read the history of their transcribed voice notes."
                              : "Send or forward a voice note to the bot, or add it to a group. Transcripts show up here, grouped by chat.")
                    .font(Theme.Fonts.body)
                    .foregroundStyle(Theme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ZStack { Theme.background; SnowFall() } }
    }
}
