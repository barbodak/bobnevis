import BobnevisCore
import BobnevisDictation
import KeyboardShortcuts
import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
//  The intro tour: ten short, animated steps. Shown on first launch (where it also
//  sets up a model, the dictation shortcut and permissions) and replayable from
//  Settings → General or Help → Show the Intro.
// ─────────────────────────────────────────────────────────────────────────────

extension Notification.Name {
    /// Ask the main window to open the intro window (used by debug launch options).
    static let bobnevisOpenIntro = Notification.Name("dev.bobnevis.openIntro")
}

/// Hosts the replayable tour in its own window; finishing or skipping closes it.
struct IntroWindow: View {
    @Environment(\.dismissWindow) private var dismissWindow
    var body: some View {
        IntroTour(mode: .replay) { dismissWindow(id: "intro") }
            .frame(width: 760, height: 620)
    }
}

struct IntroTour: View {
    enum Mode { case firstRun, replay }

    @Environment(AppModel.self) private var app
    let mode: Mode
    var onFinish: () -> Void

    @State private var step: Int
    @State private var forward = true
    /// The user picked a dictation shortcut on the shortcut step.
    @State private var shortcutTouched = false

    static let stepCount = 10
    private enum S { static let model = 2, shortcut = 8, last = 9 }

    init(mode: Mode, onFinish: @escaping () -> Void) {
        self.mode = mode
        self.onFinish = onFinish
        var start = 0
        #if DEBUG
        start = Int(ProcessInfo.processInfo.environment["BOBNEVIS_ONBOARDING_STEP"] ?? "") ?? 0
        #endif
        _step = State(initialValue: min(max(start, 0), Self.stepCount - 1))
    }

    private var rtl: Bool { Prefs.isFarsiUI }

    private var canGoNext: Bool {
        guard mode == .firstRun, step == S.model else { return true }
        return app.models.isInstalled(app.models.selectedModel)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                page(step)
                    .id(step)
                    .frame(maxWidth: 600, maxHeight: .infinity)
                    .transition(.asymmetric(
                        insertion: .move(edge: forward ? .trailing : .leading)
                            .combined(with: .opacity).combined(with: .scale(scale: 0.92)),
                        removal: .move(edge: forward ? .leading : .trailing)
                            .combined(with: .opacity).combined(with: .scale(scale: 0.92))))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            bottomBar
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.top, Theme.Spacing.m)
        .padding(.bottom, Theme.Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ZStack { Theme.background; SnowFall(count: 22) }.ignoresSafeArea() }
        .background { arrowKeys }
        .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
        .tint(Theme.accent)
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack {
            Spacer()
            if step < S.last {
                Button("Skip", action: skip)
                    .buttonStyle(.plain)
                    .font(Theme.Fonts.ui(12, weight: .medium))
                    .foregroundStyle(Theme.inkTertiary)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
        }
        .frame(height: 28)
        .padding(.top, mode == .firstRun ? 22 : 0) // the main window draws under its traffic lights
    }

    private var bottomBar: some View {
        HStack {
            Button(action: back) {
                Label("Back", systemImage: "chevron.backward")
            }
            .buttonStyle(.clayQuiet)
            .opacity(step == 0 ? 0 : 1)
            .disabled(step == 0)
            .frame(minWidth: 110, alignment: .leading)

            Spacer()
            IntroDots(count: Self.stepCount, current: step) { target in
                if target <= step || reachable(target) { go(target) }
            }
            Spacer()

            Group {
                if step < S.last {
                    Button(action: next) {
                        HStack(spacing: 6) {
                            Text("Next")
                            Image(systemName: "chevron.forward").font(.system(size: 11, weight: .bold))
                        }
                    }
                    .buttonStyle(.clay(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canGoNext)
                    .opacity(canGoNext ? 1 : 0.45)
                    .help(canGoNext ? "" : String(localized: "Download a model to continue"))
                } else {
                    Color.clear.frame(width: 1, height: 1)
                }
            }
            .frame(minWidth: 110, alignment: .trailing)
        }
        .frame(height: 44)
    }

    /// ← / → move through the steps (mirrored in right-to-left).
    private var arrowKeys: some View {
        ZStack {
            Button("") { rtl ? next() : back() }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { rtl ? back() : next() }.keyboardShortcut(.rightArrow, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: Navigation

    private func reachable(_ target: Int) -> Bool {
        mode == .replay || target <= S.model || app.models.isInstalled(app.models.selectedModel)
    }

    private func go(_ target: Int) {
        guard target != step, (0 ..< Self.stepCount).contains(target) else { return }
        forward = target > step
        // Let the outgoing page pick up the new direction before it leaves.
        DispatchQueue.main.async {
            withAnimation(Motion.boing) { step = target }
        }
    }

    private func next() {
        if step == S.last { onFinish(); return }
        guard canGoNext else { return }
        if mode == .firstRun && step == S.model { app.loadSelectedModel() }
        if mode == .firstRun && step == S.shortcut { applyDefaultShortcutIfNeeded() }
        go(step + 1)
    }

    private func back() { if step > 0 { go(step - 1) } }

    private func skip() {
        guard mode == .firstRun else { onFinish(); return }
        if !app.models.isInstalled(app.models.selectedModel) {
            go(S.model) // a model is still needed
            return
        }
        app.loadSelectedModel()
        applyDefaultShortcutIfNeeded()
        go(S.last)
    }

    private func applyDefaultShortcutIfNeeded() {
        guard mode == .firstRun, !shortcutTouched else { return }
        ShortcutChoice.optionSpace.apply(app: app)
        shortcutTouched = true
    }

    // MARK: Pages

    @ViewBuilder
    private func page(_ index: Int) -> some View {
        switch index {
        case 0:
            IntroPage(title: "Hi, I'm Nevi!",
                      lines: "Welcome to Bobnevis. I turn Farsi speech into text: from files, live recordings, or straight into any app.",
                      artHeight: 230) { WelcomeArt() }
        case 1:
            IntroPage(title: "Private by design",
                      lines: "Everything happens on this Mac. No account, no cloud, and your audio never leaves your computer.") { PrivacyArt() }
        case 2:
            ModelPage(mode: mode)
        case 3:
            IntroPage(title: "Projects are documents",
                      lines: "Each project is one document made of sections. Fix any word by hand; the original is kept, so you can always restore it.") { DocumentArt() }
        case 4:
            IntroPage(title: "Files and videos",
                      lines: "Drop voice notes, podcasts or videos on a project. Bobnevis writes it all down and can export .srt subtitles for your videos.") { FileDropArt() }
        case 5:
            IntroPage(title: "Record live",
                      lines: "Record from your microphone, your Mac's sound, or both. Recordings keep their audio, and playback highlights each word as it's spoken.") { RecordArt() }
        case 6:
            IntroPage(title: "Speakers and auto-titles",
                      lines: "Bobnevis tells speakers apart (rename them as you like) and retitles the project every 50 words. Right-click the title for a fresh one.") { SpeakersArt() }
        case 7:
            IntroPage(title: "Dictation anywhere",
                      lines: "Press your shortcut in any app and talk: words type in as you speak. Tap to start and stop, or hold while you talk.") {
                DictationArt()
            } extra: {
                DictationKeyHints()
            }
        case 8:
            ShortcutPage(mode: mode, touched: $shortcutTouched)
        default:
            PermissionsPage(mode: mode, onFinish: onFinish)
        }
    }
}

// MARK: - Layout pieces

/// Illustration on top, then title, a line or two, and optional extra content.
private struct IntroPage<Art: View, Extra: View>: View {
    let title: LocalizedStringKey
    let lines: LocalizedStringKey
    var artHeight: CGFloat = 220
    let art: Art
    let extra: Extra

    init(title: LocalizedStringKey, lines: LocalizedStringKey, artHeight: CGFloat = 220,
         @ViewBuilder art: () -> Art, @ViewBuilder extra: () -> Extra) {
        self.title = title
        self.lines = lines
        self.artHeight = artHeight
        self.art = art()
        self.extra = extra()
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            Spacer(minLength: 0)
            art.frame(height: artHeight)
            IntroHeading(title: title, lines: lines)
            extra
            Spacer(minLength: 0)
        }
    }
}

extension IntroPage where Extra == EmptyView {
    init(title: LocalizedStringKey, lines: LocalizedStringKey, artHeight: CGFloat = 220, @ViewBuilder art: () -> Art) {
        self.init(title: title, lines: lines, artHeight: artHeight, art: art, extra: { EmptyView() })
    }
}

private struct IntroHeading: View {
    let title: LocalizedStringKey
    let lines: LocalizedStringKey
    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(Theme.Fonts.display(26))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            Text(lines)
                .font(Theme.Fonts.ui(14))
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 500)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A soft rounded "table" the little mockups sit on.
private struct Stage<Content: View>: View {
    var width: CGFloat = 470
    var height: CGFloat = 220
    @ViewBuilder var content: Content
    var body: some View {
        ZStack { content }
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.sidebar.opacity(0.85), Theme.sidebar.opacity(0.45)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            )
    }
}

private struct IntroDots: View {
    let count: Int
    let current: Int
    var onTap: (Int) -> Void
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0 ..< count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Theme.accent : (i < current ? Theme.accent.opacity(0.35) : Theme.line))
                    .frame(width: i == current ? 20 : 7, height: 7)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                    .onTapGesture { onTap(i) }
            }
        }
        .animation(Motion.boing, value: current)
    }
}

private extension View {
    /// Calls `tick` (inside a bouncy animation) every `interval` seconds while on screen.
    func ticking(every interval: Double, _ tick: @escaping @MainActor () -> Void) -> some View {
        task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                if Task.isCancelled { return }
                withAnimation(Motion.boing) { tick() }
            }
        }
    }
}

/// Persian sample text in a mockup: always right-to-left, light transcript face.
private struct MockFarsi: View {
    let text: Text
    var size: CGFloat = 13
    var body: some View {
        text
            .font(Theme.Fonts.farsi(size))
            .foregroundStyle(Theme.ink)
            .lineSpacing(4)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, .rightToLeft)
    }
}

// MARK: - 1 Welcome

private struct WelcomeArt: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let cycle = t.truncatingRemainder(dividingBy: 2.8)
            let waving = cycle < 1.4
            let wing = waving ? abs(sin(cycle * 9)) * 36 : 0
            let hop = waving ? sin(cycle / 1.4 * .pi) * 7 : 0
            let breath = sin(t * 2.1) * 0.018
            let blink = t.truncatingRemainder(dividingBy: 3.7) < 0.13
            ZStack {
                ForEach(0 ..< 4, id: \.self) { i in
                    let a = Double(i) * 1.7
                    Image(systemName: "sparkle")
                        .font(.system(size: [14, 10, 12, 9][i], weight: .bold))
                        .foregroundStyle(i.isMultiple(of: 2) ? Theme.accent : Theme.Palette.ice)
                        .opacity(0.35 + 0.65 * (sin(t * 2.4 + a) * 0.5 + 0.5))
                        .scaleEffect(0.7 + 0.3 * (sin(t * 2.4 + a) * 0.5 + 0.5))
                        .offset(x: [-110, 104, -86, 120][i], y: [-50, -70, 50, 36][i])
                }
                Mascot(mood: waving ? .happy : .idle, blink: blink && !waving, wingFlap: wing)
                    .frame(width: 180, height: 180)
                    .scaleEffect(x: 1 - breath * 0.6, y: 1 + breath, anchor: .bottom)
                    .rotationEffect(.degrees(sin(t * 1.6) * 3), anchor: .bottom)
                    .offset(y: -hop)
                Text("Hi!")
                    .font(Theme.Fonts.display(17))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Theme.cardRaised).shadow(color: Theme.Palette.navy.opacity(0.12), radius: 6, y: 3))
                    .scaleEffect(waving ? 1 : 0.6, anchor: .bottomLeading)
                    .opacity(waving ? 1 : 0)
                    .animation(Motion.jelly, value: waving)
                    .offset(x: 100, y: -82)
            }
        }
    }
}

// MARK: - 2 Private

private struct PrivacyArt: View {
    @State private var beat = 3
    private let nopes = ["icloud.slash", "person.slash", "wifi.slash", "externaldrive.badge.xmark"]

    var body: some View {
        let shown = min(beat % 7, 3)
        Stage {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                VStack(spacing: 16) {
                    HStack(spacing: 28) {
                        VStack(spacing: 18) { nope(0, t); nope(1, t) }
                        laptop(t)
                        VStack(spacing: 18) { nope(2, t); nope(3, t) }
                    }
                    HStack(spacing: 8) {
                        if shown > 0 { Chip(text: String(localized: "On this Mac"), systemImage: "checkmark", tint: Theme.accent, fill: Theme.accentSoft).transition(.scale.combined(with: .opacity)) }
                        if shown > 1 { Chip(text: String(localized: "No account"), systemImage: "checkmark", tint: Theme.accent, fill: Theme.accentSoft).transition(.scale.combined(with: .opacity)) }
                        if shown > 2 { Chip(text: String(localized: "No cloud"), systemImage: "checkmark", tint: Theme.accent, fill: Theme.accentSoft).transition(.scale.combined(with: .opacity)) }
                    }
                    .frame(height: 22)
                }
            }
        }
        .ticking(every: 0.8) { beat += 1 }
    }

    private func laptop(_ t: Double) -> some View {
        let level = Float(0.25 + 0.25 * (sin(t * 5) * 0.5 + 0.5) + 0.2 * abs(sin(t * 11)))
        return VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.Palette.navy)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.background)
                    .padding(6)
                HStack(spacing: 10) {
                    Mascot(mood: .listening, beakOpen: CGFloat(level))
                        .frame(width: 50, height: 50)
                    LevelBars(level: level, count: 6)
                }
            }
            .frame(width: 176, height: 112)
            .overlay(alignment: .topTrailing) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.accent).shadow(color: Theme.accent.opacity(0.4), radius: 5, y: 2))
                    .scaleEffect(1 + 0.06 * sin(t * 3))
                    .offset(x: 12, y: -12)
            }
            UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6)
                .fill(Theme.Palette.stone)
                .frame(width: 206, height: 9)
        }
    }

    private func nope(_ i: Int, _ t: Double) -> some View {
        Image(systemName: nopes[i])
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.inkTertiary)
            .frame(width: 40, height: 40)
            .background(Circle().fill(Theme.cardRaised).overlay(Circle().strokeBorder(Theme.line, lineWidth: 0.5)))
            .offset(y: sin(t * 1.6 + Double(i) * 1.3) * 4)
    }
}

// MARK: - 3 Model

private struct ModelPage: View {
    @Environment(AppModel.self) private var app
    let mode: IntroTour.Mode

    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            HStack(spacing: Theme.Spacing.m) {
                LivelyMascot(mood: .thinking).frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Choose a speech model")
                        .font(Theme.Fonts.display(24))
                        .foregroundStyle(Theme.ink)
                    Text("It downloads once and then works offline. You can switch any time in Settings.")
                        .font(Theme.Fonts.ui(13))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    YourMacLine()
                }
                Spacer(minLength: 0)
            }
            ScrollView {
                VStack(spacing: Theme.Spacing.s) {
                    if !app.models.localMLX.isEmpty {
                        SectionLabel(String(localized: "Already on this Mac"))
                        ForEach(app.models.localMLX.map(\.model)) { model in
                            ModelRow(model: model, selectable: true)
                        }
                        SectionLabel(String(localized: "Download"))
                    }
                    ForEach(ModelCatalog.builtIn) { model in
                        ModelRow(model: model, selectable: true)
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.automatic)
            if mode == .firstRun && !app.models.isInstalled(app.models.selectedModel) {
                Text("Download a model to continue")
                    .font(Theme.Fonts.ui(11))
                    .foregroundStyle(Theme.inkTertiary)
            }
        }
        .padding(.top, Theme.Spacing.s)
    }
}

// MARK: - 4 Projects are documents

private struct DocumentArt: View {
    @State private var beat = 1

    var body: some View {
        let p = beat % 9
        Stage {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text.fill").foregroundStyle(Theme.accent)
                    Text(verbatim: "جلسهٔ تیم")
                        .font(Theme.Fonts.farsi(16, weight: .bold))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    if p >= 4 {
                        Chip(text: String(localized: "Edited"), systemImage: "pencil", tint: Theme.accent, fill: Theme.accentSoft)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                }
                .environment(\.layoutDirection, .rightToLeft)
                Rectangle().fill(Theme.line).frame(height: 0.5)
                if p >= 1 {
                    section(icon: "waveform", time: "۰:۴۷", text: firstLine(p))
                        .transition(.toyDrop)
                }
                if p >= 2 {
                    section(icon: "mic.fill", time: "۰:۱۸", text: Text(verbatim: "نسخهٔ جدید باید تا پنجشنبه آماده شود."))
                        .transition(.toyDrop)
                }
                Spacer(minLength: 0)
                HStack {
                    if p >= 5 {
                        Chip(text: String(localized: "Restore original"), systemImage: "arrow.uturn.backward",
                             tint: Theme.inkSecondary, fill: Theme.cardRaised)
                            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                            .scaleEffect(p == 6 ? 1.08 : 1)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                    Spacer()
                }
                .frame(height: 22)
                .environment(\.layoutDirection, .rightToLeft)
            }
            .padding(16)
            .frame(width: 380, height: 178, alignment: .top)
            .clayCard(radius: Theme.Radius.large, fill: Theme.cardRaised)
        }
        .ticking(every: 0.85) { beat += 1 }
    }

    private func firstLine(_ p: Int) -> Text {
        let before = Text(verbatim: "سلام بچه‌ها، امروز دربارهٔ برنامهٔ ")
        let after = Text(verbatim: " صحبت می‌کنیم.")
        let word: Text
        switch p {
        case 3: word = Text(verbatim: "هفته").foregroundColor(Theme.accent).underline(true, color: Theme.accent)
        case 4...: word = Text(verbatim: "ماه").foregroundColor(Theme.accent).bold()
        default: word = Text(verbatim: "هفته")
        }
        return before + word + after
    }

    private func section(icon: String, time: String, text: Text) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.accent)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Theme.accentSoft))
            MockFarsi(text: text)
            Text(verbatim: time).font(Theme.Fonts.ui(10, weight: .medium)).foregroundStyle(Theme.inkTertiary)
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

// MARK: - 5 Files & videos

private struct FileDropArt: View {
    @State private var beat = 2

    var body: some View {
        let p = beat % 8
        let fraction: Double = [0, 0, 0.3, 0.65, 1, 1, 1, 1][p]
        Stage {
            HStack(spacing: 26) {
                ZStack(alignment: .topTrailing) {
                    VStack(alignment: .trailing, spacing: 14) {
                        HStack {
                            Text(verbatim: "video.mp4").font(Theme.Fonts.ui(11, weight: .medium)).foregroundStyle(Theme.inkTertiary)
                            if fraction >= 1 {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                    .transition(.scale.combined(with: .opacity))
                            }
                            Spacer()
                        }
                        .environment(\.layoutDirection, .leftToRight)
                        TranscribingPlaceholder(fraction: fraction, lines: 5, rightToLeft: true)
                    }
                    .padding(16)
                    .frame(width: 270, height: 170, alignment: .top)
                    .clayCard(radius: Theme.Radius.large, fill: Theme.cardRaised)

                    fileTile
                        .rotationEffect(.degrees(p >= 1 ? -8 : -20))
                        .offset(x: 30, y: p >= 1 ? -30 : -100)
                        .opacity(p >= 1 ? 1 : 0)
                }
                .environment(\.layoutDirection, .leftToRight)

                VStack(spacing: 8) {
                    Image(systemName: "captions.bubble.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 64, height: 64)
                        .background(Circle().fill(Theme.accentSoft))
                    Chip(text: ".srt", systemImage: "film", tint: .white, fill: Theme.accent)
                    Text("Subtitles").font(Theme.Fonts.ui(10, weight: .medium)).foregroundStyle(Theme.inkTertiary)
                }
                .scaleEffect(p >= 5 ? 1 : 0.3)
                .opacity(p >= 5 ? 1 : 0)
                .rotationEffect(.degrees(p == 5 ? -6 : 0))
            }
        }
        .ticking(every: 0.8) { beat += 1 }
    }

    private var fileTile: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.card)
                .frame(width: 54, height: 66)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                .overlay(Image(systemName: "film.fill").font(.system(size: 20)).foregroundStyle(Theme.accent))
                .shadow(color: Theme.Palette.navy.opacity(0.18), radius: 6, y: 4)
            Image(systemName: "paperclip")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.inkSecondary)
                .rotationEffect(.degrees(20))
                .offset(x: 10, y: -10)
        }
    }
}

// MARK: - 6 Record live

private struct RecordArt: View {
    @State private var beat = 4
    private let words = ["یادم", "باشد", "فردا", "ساعت", "ده", "با", "تیم", "طراحی", "تماس", "بگیرم."]

    var body: some View {
        let spoken = beat % (words.count + 3)
        let source = (beat / 4) % 3
        Stage {
            HStack(spacing: 26) {
                ZStack {
                    PulseRings(color: Theme.recording, active: true).frame(width: 78, height: 78)
                    Circle().fill(Theme.recording)
                        .frame(width: 78, height: 78)
                        .shadow(color: Theme.recording.opacity(0.4), radius: 8, y: 4)
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white).frame(width: 24, height: 24)
                }
                .frame(width: 120, height: 120)

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        SourcePill(icons: ["mic.fill"], label: String(localized: "Microphone"), selected: source == 0)
                        SourcePill(icons: ["speaker.wave.2.fill"], label: String(localized: "System audio"), selected: source == 1)
                        SourcePill(icons: ["mic.fill", "speaker.wave.2.fill"], label: String(localized: "Both"), selected: source == 2)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        MockFarsi(text: karaoke(spoken), size: 14)
                            .transaction { $0.animation = nil }
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill").font(.system(size: 10)).foregroundStyle(Theme.accent)
                            ClayProgressBar(value: Double(min(spoken, words.count)) / Double(words.count), height: 4)
                            Text(verbatim: "۰:۱۸").font(Theme.Fonts.ui(10, weight: .medium)).foregroundStyle(Theme.inkTertiary)
                        }
                        .environment(\.layoutDirection, .leftToRight)
                    }
                    .padding(14)
                    .frame(width: 270)
                    .clayCard(radius: Theme.Radius.medium, fill: Theme.cardRaised)
                }
            }
        }
        .ticking(every: 0.45) { beat += 1 }
    }

    private func karaoke(_ spoken: Int) -> Text {
        var text = Text(verbatim: "")
        for (i, word) in words.enumerated() {
            let piece: Text
            if i == spoken - 1 {
                piece = Text(verbatim: word).foregroundColor(Theme.accent).bold()
            } else if i < spoken {
                piece = Text(verbatim: word).foregroundColor(Theme.ink)
            } else {
                piece = Text(verbatim: word).foregroundColor(Theme.inkTertiary)
            }
            text = text + piece + Text(verbatim: i < words.count - 1 ? " " : "")
        }
        return text
    }
}

private struct SourcePill: View {
    let icons: [String]
    let label: String
    let selected: Bool
    var body: some View {
        HStack(spacing: 4) {
            ForEach(icons, id: \.self) { Image(systemName: $0).font(.system(size: 9, weight: .bold)) }
            Text(label).font(Theme.Fonts.ui(11, weight: .semibold))
        }
        .foregroundStyle(selected ? .white : Theme.inkSecondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(selected ? Theme.accent : Theme.cardRaised))
        .overlay(Capsule().strokeBorder(selected ? .clear : Theme.line, lineWidth: 0.5))
        .scaleEffect(selected ? 1.06 : 1)
    }
}

// MARK: - 7 Speakers & auto-titles

private struct SpeakersArt: View {
    @State private var beat = 3
    private let titles = ["جلسهٔ برنامه‌ریزی هفته", "گفتگو دربارهٔ طراحی"]

    var body: some View {
        let renamed = beat % 8 >= 3
        Stage {
            TimelineView(.periodic(from: .now, by: 0.06)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let cycle = 6.0
                let c = t.truncatingRemainder(dividingBy: cycle * 2)
                let title = titles[c < cycle ? 0 : 1]
                let local = c.truncatingRemainder(dividingBy: cycle)
                let chars = min(title.count, Int(local / 0.08))
                let menu = local > 4.4
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent)
                        Text(verbatim: String(title.prefix(chars)))
                            .font(Theme.Fonts.farsi(16, weight: .bold))
                            .foregroundStyle(Theme.ink)
                        Capsule().fill(Theme.accent).frame(width: 2, height: 18)
                            .opacity(chars < title.count || Int(t * 2) % 2 == 0 ? 1 : 0)
                        Spacer()
                    }
                    .overlay(alignment: .trailing) {
                        if menu { contextMenu.transition(.scale(scale: 0.6, anchor: .topTrailing).combined(with: .opacity)) }
                    }
                    .animation(Motion.jelly, value: menu)
                    Rectangle().fill(Theme.line).frame(height: 0.5)
                    row(name: renamed ? String(localized: "Sara") : String(localized: "Speaker 1"), color: Theme.info,
                        text: "سلام، آماده‌اید شروع کنیم؟", wiggle: renamed ? 1 : 0)
                    row(name: String(localized: "Speaker 2"), color: Theme.accentSoft,
                        text: "بله، اول دربارهٔ طرح جدید بگوییم.", wiggle: 0)
                }
                .environment(\.layoutDirection, .rightToLeft)
            }
            .padding(16)
            .frame(width: 400, height: 158, alignment: .top)
            .clayCard(radius: Theme.Radius.large, fill: Theme.cardRaised)
        }
        .ticking(every: 0.8) { beat += 1 }
    }

    private var contextMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("New title", systemImage: "sparkles")
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 5).fill(Theme.accent))
            Label("Rename", systemImage: "pencil")
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 8).padding(.vertical, 4)
        }
        .font(Theme.Fonts.ui(11, weight: .medium))
        .padding(4)
        .frame(width: 130)
        .clayCard(radius: 9, fill: Theme.card)
        .overlay(alignment: .topLeading) {
            Image(systemName: "cursorarrow").font(.system(size: 14)).foregroundStyle(Theme.ink).offset(x: -6, y: -10)
        }
        .offset(x: -10, y: 30)
        .environment(\.layoutDirection, Prefs.isFarsiUI ? .rightToLeft : .leftToRight)
    }

    private func row(name: String, color: Color, text: String, wiggle: Int) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "person.fill").font(.system(size: 8, weight: .bold))
                Text(name).font(Theme.Fonts.ui(11, weight: .semibold))
            }
            .foregroundStyle(Theme.Palette.navy)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color))
            .modifier(Wiggle(trigger: wiggle))
            .fixedSize()
            MockFarsi(text: Text(verbatim: text))
        }
    }
}

// MARK: - 8 Dictation anywhere

private struct DictationArt: View {
    @State private var beat = 0
    private let words = ["سلام،", "فردا", "ساعت", "ده", "جلسه", "داریم؛", "لطفاً", "گزارش", "را", "بیاور."]

    var body: some View {
        let n = min(beat % (words.count + 5), words.count)
        Stage {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let typing = n < words.count && n > 0
                let level = Float(typing ? 0.35 + 0.3 * abs(sin(t * 7)) : 0.05)
                VStack(spacing: -16) {
                    window(n: n, t: t)
                    HStack(spacing: 8) {
                        Mascot(mood: .listening, beakOpen: CGFloat(level)).frame(width: 26, height: 26)
                        LevelBars(level: level, count: 5, color: Theme.Palette.ice)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(Theme.Palette.navy).shadow(color: Theme.Palette.navy.opacity(0.3), radius: 8, y: 4))
                    .scaleEffect(typing ? 1 : 0.92)
                    .animation(Motion.jelly, value: typing)
                }
            }
        }
        .ticking(every: 0.35) { beat += 1 }
    }

    private func window(n: Int, t: Double) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(Color(hex: 0xEE6A5F)).frame(width: 9, height: 9)
                Circle().fill(Color(hex: 0xF5BD4F)).frame(width: 9, height: 9)
                Circle().fill(Color(hex: 0x61C454)).frame(width: 9, height: 9)
                Spacer()
                Text("Notes").font(Theme.Fonts.ui(11, weight: .semibold)).foregroundStyle(Theme.inkTertiary)
                Spacer()
                Color.clear.frame(width: 39, height: 1)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .environment(\.layoutDirection, .leftToRight)
            Rectangle().fill(Theme.line).frame(height: 0.5)
            (typed(n) + Text(verbatim: "|").foregroundColor(Theme.accent.opacity(Int(t * 2.4) % 2 == 0 ? 1 : 0.2)))
                .font(Theme.Fonts.farsi(15))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .transaction { $0.animation = nil }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.layoutDirection, .rightToLeft)
        }
        .frame(width: 390, height: 140)
        .clayCard(radius: 12, fill: Theme.cardRaised)
    }

    private func typed(_ n: Int) -> Text {
        guard n > 0 else { return Text(verbatim: "") }
        let done = words.prefix(n - 1).joined(separator: " ")
        let last = Text(verbatim: (n > 1 ? " " : "") + words[n - 1])
            .foregroundColor(n < words.count ? Theme.inkTertiary : Theme.ink)
        return Text(verbatim: done).foregroundColor(Theme.ink) + last
    }
}

private struct DictationKeyHints: View {
    var body: some View {
        HStack(spacing: Theme.Spacing.l) {
            hint { ShortcutKeyCaps() } text: { Text("tap or hold") }
            hint { KeyCap(label: "esc") } text: { Text("cancels") }
            hint { ShortcutCaps(parts: ["⌃", "⌘", "V"], size: .small) } text: { Text("pastes the last one") }
        }
        .font(Theme.Fonts.ui(12))
        .foregroundStyle(Theme.inkSecondary)
    }

    private func hint<K: View>(@ViewBuilder keys: () -> K, @ViewBuilder text: () -> Text) -> some View {
        HStack(spacing: 6) {
            keys().environment(\.layoutDirection, .leftToRight)
            text()
        }
    }
}

// MARK: - 9 Pick your shortcut

@MainActor
enum ShortcutChoice: Equatable {
    case optionSpace, optionF5, rightOption, custom

    static let optionSpaceShortcut = KeyboardShortcuts.Shortcut(.space, modifiers: [.option])

    /// What is set right now.
    static var current: ShortcutChoice {
        if UserDefaults.standard.string(forKey: Prefs.Key.modifierTrigger) == ModifierHotkey.Key.rightOption.rawValue {
            return .rightOption
        }
        switch KeyboardShortcuts.getShortcut(for: .toggleDictation) {
        case optionSpaceShortcut: return .optionSpace
        case KeyboardShortcuts.Name.defaultToggle: return .optionF5
        default: return .custom
        }
    }

    @MainActor
    func apply(app: AppModel) {
        switch self {
        case .optionSpace:
            KeyboardShortcuts.setShortcut(Self.optionSpaceShortcut, for: .toggleDictation)
            UserDefaults.standard.set("none", forKey: Prefs.Key.modifierTrigger)
        case .optionF5:
            KeyboardShortcuts.setShortcut(KeyboardShortcuts.Name.defaultToggle, for: .toggleDictation)
            UserDefaults.standard.set("none", forKey: Prefs.Key.modifierTrigger)
        case .rightOption:
            UserDefaults.standard.set(ModifierHotkey.Key.rightOption.rawValue, forKey: Prefs.Key.modifierTrigger)
        case .custom:
            return
        }
        app.dictation.configureModifierTrigger()
    }

    /// Key caps to show for this choice.
    var parts: [String] {
        switch self {
        case .optionSpace: return ["⌥", String(localized: "Space")]
        case .optionF5: return ["⌥", "F5"]
        case .rightOption: return [String(localized: "Right ⌥")]
        case .custom:
            var parts = KeyboardShortcuts.getShortcut(for: .toggleDictation).map(ShortcutCaps.parts(of:)) ?? []
            if let raw = UserDefaults.standard.string(forKey: Prefs.Key.modifierTrigger),
               let key = ModifierHotkey.Key(rawValue: raw) {
                parts = [String(localized: String.LocalizationValue(key.displayName))]
            }
            return parts
        }
    }
}

private struct ShortcutPage: View {
    @Environment(AppModel.self) private var app
    let mode: IntroTour.Mode
    @Binding var touched: Bool
    @State private var refresh = 0
    @State private var recording = false

    private var chosen: ShortcutChoice {
        _ = refresh
        return mode == .firstRun && !touched ? .optionSpace : ShortcutChoice.current
    }

    var body: some View {
        let chosen = chosen
        VStack(spacing: Theme.Spacing.l) {
            Spacer(minLength: 0)
            BouncingKeys(parts: chosen.parts)
                .id(chosen.parts)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
                .frame(width: 380, height: 120)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Theme.sidebar.opacity(0.7))
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(Theme.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                )
            IntroHeading(title: "Pick your shortcut",
                         lines: "This is the key you'll press to dictate. It works right away, and you can change it later in Settings.")
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    ShortcutOptionCard(caps: ShortcutChoice.optionSpace.parts, title: "Option + Space",
                                       caption: "Easy to reach with your thumb",
                                       badge: String(localized: "Recommended"),
                                       selected: chosen == .optionSpace) { choose(.optionSpace) }
                    ShortcutOptionCard(caps: ShortcutChoice.optionF5.parts, title: "Option + F5",
                                       caption: "Never clashes with typing",
                                       selected: chosen == .optionF5) { choose(.optionF5) }
                }
                HStack(spacing: 10) {
                    ShortcutOptionCard(caps: ShortcutChoice.rightOption.parts, title: "Right Option alone",
                                       caption: "One key; needs Accessibility",
                                       selected: chosen == .rightOption) { choose(.rightOption) }
                    ShortcutOptionCard(caps: chosen == .custom ? chosen.parts : nil, title: "My own shortcut…",
                                       caption: "Press any keys you like",
                                       selected: chosen == .custom) { recording = true }
                }
            }
            Spacer(minLength: 0)
        }
        .animation(Motion.jelly, value: chosen)
        .sheet(isPresented: $recording, onDismiss: {
            touched = true
            withAnimation(Motion.jelly) { refresh += 1 }
        }) {
            ShortcutRecorderOverlay(name: .toggleDictation, defaultShortcut: KeyboardShortcuts.Name.defaultToggle,
                                    allowsSingleModifier: true) { recording = false }
                .environment(\.layoutDirection, Prefs.isFarsiUI ? .rightToLeft : .leftToRight)
        }
    }

    private func choose(_ choice: ShortcutChoice) {
        choice.apply(app: app)
        touched = true
        withAnimation(Motion.jelly) { refresh += 1 }
    }
}

private struct BouncingKeys: View {
    let parts: [String]
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 12) {
                ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                    let s = max(0, sin(t * 3.2 - Double(i) * 0.7))
                    BigKeyCap(label: part)
                        .scaleEffect(x: 1 + s * 0.03, y: 1 - s * 0.03, anchor: .bottom)
                        .offset(y: -s * 8)
                }
                if parts.isEmpty {
                    Text("Not set").font(Theme.Fonts.ui(14)).foregroundStyle(Theme.inkTertiary)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
    }
}

private struct ShortcutOptionCard: View {
    let caps: [String]?
    let title: LocalizedStringKey
    let caption: LocalizedStringKey
    var badge: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if let caps, !caps.isEmpty {
                        ShortcutCaps(parts: caps, size: .small)
                    } else {
                        Image(systemName: "keyboard.badge.ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .frame(minWidth: 62)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.Fonts.ui(13, weight: .semibold)).foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Text(caption).font(Theme.Fonts.ui(11)).foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(selected ? Theme.accent : Theme.line)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 62)
            .clayCard(radius: Theme.Radius.medium, fill: selected ? Theme.cardRaised : Theme.card)
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .strokeBorder(selected ? Theme.accent.opacity(0.7) : .clear, lineWidth: 1.5))
            .overlay(alignment: .topTrailing) {
                if let badge {
                    Chip(text: badge, systemImage: "star.fill", tint: .white, fill: Theme.accent)
                        .shadow(color: Theme.accent.opacity(0.3), radius: 4, y: 2)
                        .rotationEffect(.degrees(4))
                        .offset(x: 6, y: -10)
                }
            }
            .scaleEffect(selected ? 1.02 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(JellyPressStyle())
    }
}

// MARK: - 10 Permissions & extras

private struct PermissionsPage: View {
    @Environment(AppModel.self) private var app
    let mode: IntroTour.Mode
    var onFinish: () -> Void
    @State private var micGranted = MicrophoneCapture.permissionStatus == .authorized
    @State private var axGranted = LiveTyper.isTrusted
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            Spacer(minLength: 0)
            LivelyMascot(mood: .happy).frame(width: 78, height: 78)
            IntroHeading(title: "Almost there!",
                         lines: "Two quick permissions so Bobnevis can hear you and type for you. You can also grant them later.")
            VStack(spacing: Theme.Spacing.s) {
                PermissionRow(icon: "mic.fill", title: String(localized: "Microphone"),
                              detail: String(localized: "To hear you. Audio stays in memory and is thrown away after transcription."),
                              granted: micGranted) {
                    Task { micGranted = await MicrophoneCapture.requestPermission() }
                }
                PermissionRow(icon: "keyboard", title: String(localized: "Accessibility"),
                              detail: String(localized: "To type your words into other apps when you use the dictation shortcut."),
                              granted: axGranted) {
                    LiveTyper.requestTrust()
                    LiveTyper.openAccessibilitySettings()
                }
            }
            HStack(spacing: Theme.Spacing.s) {
                ExtraTile(icon: "paperplane.fill", title: "Telegram bot",
                          detail: "Send voice notes to your own bot and get text back.")
                ExtraTile(icon: "sparkles", title: "AI tools (MCP)",
                          detail: "Let Claude and other AI apps read your transcripts.")
            }
            Button(mode == .firstRun ? "Start using Bobnevis" : "Done", action: onFinish)
                .buttonStyle(.clay(.primary, size: .large))
                .keyboardShortcut(.defaultAction)
            Spacer(minLength: 0)
        }
        .onReceive(timer) { _ in
            micGranted = MicrophoneCapture.permissionStatus == .authorized
            let was = axGranted
            axGranted = LiveTyper.isTrusted
            if !was && axGranted { app.dictation.configureModifierTrigger() }
        }
    }
}

private struct ExtraTile: View {
    let icon: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.Palette.navy)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Theme.info))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(Theme.Fonts.ui(12, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text("In Settings").font(Theme.Fonts.ui(10, weight: .medium)).foregroundStyle(Theme.inkTertiary)
                }
                Text(detail).font(Theme.Fonts.ui(11)).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .clayCard(radius: Theme.Radius.medium)
    }
}

struct PermissionRow: View {
    let icon: String
    let title: String
    let detail: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Theme.accentSoft))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Fonts.ui(14, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(detail).font(Theme.Fonts.ui(12)).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .font(Theme.Fonts.ui(12, weight: .semibold))
                    .foregroundStyle(.green)
            } else {
                Button("Allow", action: action).buttonStyle(.claySecondary)
            }
        }
        .padding(Theme.Spacing.m)
        .clayCard(radius: Theme.Radius.medium)
    }
}
