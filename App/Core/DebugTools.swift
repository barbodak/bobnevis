#if DEBUG
import AppKit
import BobnevisCore
import BobnevisStorage
import SwiftData

/// Developer helpers, enabled with environment variables (Debug builds only):
///   BOBNEVIS_DEMO=1          seed a demo project with sample Farsi transcripts
///   BOBNEVIS_SNAPSHOT=path   write a PNG of the main window after launch, then quit
///   BOBNEVIS_ONBOARDING=1    show the intro tour (first-run mode) in the main window
///   BOBNEVIS_ONBOARDING_STEP=n  start the intro tour at step n (0-based)
///   BOBNEVIS_INTRO=1         open the replayable intro window at launch
@MainActor
enum DebugTools {
    static var env: [String: String] { ProcessInfo.processInfo.environment }

    static func applyLaunchOptions(app: AppModel) {
        if env["BOBNEVIS_ONBOARDING"] == "1" {
            UserDefaults.standard.set(false, forKey: Prefs.Key.onboardingDone)
        } else if env["BOBNEVIS_DEMO"] == "1" {
            UserDefaults.standard.set(true, forKey: Prefs.Key.onboardingDone)
        }
        if env["BOBNEVIS_DEMO"] == "1" { seedDemo(app: app) }
        switch env["BOBNEVIS_APPEARANCE"] {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        // BOBNEVIS_TRANSCRIBE=a.wav,b.ogg → add files to a fresh test project.
        if let files = env["BOBNEVIS_TRANSCRIBE"] {
            let project = app.createProject(title: "E2E test")
            if env["BOBNEVIS_SPEAKERS"] == "1" { project.showSpeakers = true }
            app.queue.add(files.split(separator: ",").map { URL(fileURLWithPath: String($0)) }, to: project)
        }
        // BOBNEVIS_PEOPLE_DEMO=1 (with BOBNEVIS_SCRATCH=1) → contacts linked across a few talks.
        // BOBNEVIS_PERSON=1 opens Sara's page.
        if env["BOBNEVIS_PEOPLE_DEMO"] == "1", env["BOBNEVIS_SCRATCH"] == "1" { seedPeople(app: app) }
        // BOBNEVIS_TG_DEMO=1 (with BOBNEVIS_SCRATCH=1) → sample Telegram feed.
        if env["BOBNEVIS_TG_DEMO"] == "1", env["BOBNEVIS_SCRATCH"] == "1" {
            let feed = app.telegramProject(botName: "@bobnevis_bot")
            let samples: [(String?, String, String?, String, Double)] = [
                (nil, "باربد", nil, "سلام، این یک تست است. می‌خواهم ببینم متن پیام صوتی درست درمی‌آید یا نه.", 6),
                (nil, "سارا", "باربد", "فردا ساعت ده جلسه داریم، لطفاً گزارش هفته را آماده کنید.", 9),
                ("Barsa 📊", "آیسا", nil, "دارم چک می‌کنم، تا یک ساعت دیگر خبرتان می‌کنم.", 4),
                ("Barsa 📊", "باربد", nil, "باشه، فقط فایل‌ها را هم در گروه بفرست که همه ببینند.", 5),
                ("HRT ماژول مالی", "شمیم", nil, "فاکتورهای این ماه را ثبت کردم، فقط دو مورد مانده که فردا انجام می‌دهم.", 11),
            ]
            for (i, s) in samples.enumerated() {
                let e = Entry(kind: .telegram, sourceName: "voice")
                e.text = s.3
                e.duration = s.4
                e.senderName = s.1
                e.forwardedBy = s.2
                e.chatTitle = s.0
                e.chatKey = s.0 ?? (s.1 == "باربد" ? "-1001" : "-1002")
                e.createdAt = Date().addingTimeInterval(Double(i - samples.count) * 600)
                e.project = feed
                app.context.insert(e)
            }
            try? app.context.save()
            if env["BOBNEVIS_TG_TOGGLE"] != "1" { app.selectedProjectID = feed.id }
            if env["BOBNEVIS_TG_CHAT"] == "1" { app.selectedTelegramChat = "Barsa 📊" }
        }
        // BOBNEVIS_TG_TOGGLE=1 → open the bot at 3 s, close it at 7 s (to watch transitions).
        if env["BOBNEVIS_TG_TOGGLE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                app.selectedTelegramChat = nil
                app.selectedProjectID = app.existingTelegramProject()?.id
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) { app.selectedProjectID = nil }
        }
        // BOBNEVIS_SELECT=title → open that project.
        if let title = env["BOBNEVIS_SELECT"],
           let project = ((try? app.context.fetch(FetchDescriptor<Project>())) ?? []).first(where: { $0.title == title }) {
            app.selectedProjectID = project.id
        }
        // BOBNEVIS_EXPORT=path → write the open project "with timestamps and speakers" there, then quit.
        if let path = env["BOBNEVIS_EXPORT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let project = app.project(with: app.selectedProjectID) {
                    try? TranscriptExport.render(project, as: .speakers, people: app.people)
                        .write(toFile: path, atomically: true, encoding: .utf8)
                }
                AppDelegate.allowQuit = true
                NSApp.terminate(nil)
            }
        }
        // BOBNEVIS_SPEAKER_TOGGLE=1 → flip speakers off at 4 s and back on at 8 s in the open project.
        if env["BOBNEVIS_SPEAKER_TOGGLE"] == "1" {
            for t in [4.0, 8.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                    guard let project = app.project(with: app.selectedProjectID) else { return }
                    FileHandle.standardError.write(Data("toggle speakers at \(t)s\n".utf8))
                    project.showSpeakers.toggle()
                }
            }
        }
        // BOBNEVIS_STALL_LOG=1 → print whenever the main thread was blocked for over 100 ms.
        if env["BOBNEVIS_STALL_LOG"] == "1" {
            var last = Date()
            Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
                let gap = Date().timeIntervalSince(last)
                if gap > 0.1 { FileHandle.standardError.write(Data("stall \(Int(gap * 1000)) ms\n".utf8)) }
                last = Date()
            }
        }
        if env["BOBNEVIS_INTRO"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                NSApp.activate(ignoringOtherApps: true)
                NotificationCenter.default.post(name: .bobnevisOpenIntro, object: nil)
            }
        }
        if env["BOBNEVIS_OPEN_SETTINGS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        }
        // BOBNEVIS_LIVE_FILE=path → replay a file as if it were the microphone, in the demo project.
        if let file = env["BOBNEVIS_LIVE_FILE"] {
            Task { @MainActor in
                guard let project = app.project(with: app.selectedProjectID) ?? app.createProject(title: "Live test") as Project?,
                      let samples = try? await AudioDecoder.decode(url: URL(fileURLWithPath: file)) else { return }
                if UserDefaults.standard.bool(forKey: Prefs.Key.liveTranscription) { _ = try? await app.readyEngine() }
                await app.recorder.start(in: project, source: SimulatedAudioSource(samples: samples))
                let seconds = AudioDecoder.duration(ofSamples: samples.count)
                if env["BOBNEVIS_LIVE_STOP"] == "1" {
                    try? await Task.sleep(for: .seconds(seconds + 0.5))
                    await app.recorder.stop()
                }
            }
        }
        // BOBNEVIS_AUTOPLAY_AFTER=seconds → play the first playable section of the selected project.
        if let delay = Double(env["BOBNEVIS_AUTOPLAY_AFTER"] ?? "") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if let project = app.project(with: app.selectedProjectID),
                   let entry = project.sortedEntries.first(where: { app.playback.canPlay($0) }) {
                    Task { await app.playback.play(entry, from: 8) }
                }
            }
        }
        if env["BOBNEVIS_HUD_DEMO"] == "1" {
            // Words arrive a few at a time, like real dictation.
            let words = "سلام، امروز می‌خواهم دربارهٔ برنامهٔ هفتهٔ بعد صحبت کنم".split(separator: " ")
            for i in 0 ... words.count {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(i) * 1.2) {
                    app.dictation.debugShowHUD(phase: .listening,
                                               confirmed: words.prefix(max(0, i - 1)).joined(separator: " "),
                                               tentative: i > 0 ? String(words[i - 1]) : "")
                }
            }
        }
        // BOBNEVIS_SNAPSHOT_TIMES="3.1,3.2" with BOBNEVIS_SNAPSHOT=/dir/prefix → prefix-<time>.png each.
        if let path = env["BOBNEVIS_SNAPSHOT"], let times = env["BOBNEVIS_SNAPSHOT_TIMES"] {
            let list = times.split(separator: ",").compactMap { Double($0) }
            for t in list {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { snapshot(to: URL(fileURLWithPath: "\(path)-\(t).png")) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (list.max() ?? 0) + 0.5) { AppDelegate.allowQuit = true; NSApp.terminate(nil) }
        } else if let path = env["BOBNEVIS_SNAPSHOT"] {
            let delay = Double(env["BOBNEVIS_SNAPSHOT_DELAY"] ?? "") ?? 2.5
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                snapshot(to: URL(fileURLWithPath: path))
                if env["BOBNEVIS_KEEP_OPEN"] != "1" { AppDelegate.allowQuit = true; NSApp.terminate(nil) }
            }
        }
    }

    private static func seedPeople(app: AppModel) {
        func voice(_ seed: Float) -> [Float] { (0 ..< 64).map { sin(Float($0) * seed) } }
        let sara = Person(name: "سارا", colorIndex: 1), ali = Person(name: "علی", colorIndex: 2), neda = Person(name: "ندا", colorIndex: 3)
        for (p, seed) in [(sara, Float(0.3)), (ali, Float(1.7)), (neda, Float(2.9))] {
            app.context.insert(p); p.learnVoice(voice(seed))
        }
        let lines = [
            "سلام، امروز می‌خواهیم دربارهٔ بودجهٔ فصل بعد صحبت کنیم.", "بله، من دیشب فایل را نگاه کردم و بخش بازاریابی خیلی بالاست.",
            "پس جلسه را با تیم مالی پنجشنبه بگذاریم.", "باشه، دعوت‌نامه را می‌فرستم و یادداشت‌هایم را ضمیمه می‌کنم.",
            "بودجهٔ سفر هم عجیب است، باید دوباره بررسی شود.", "موافقم، بودجهٔ بازاریابی را هم کم کنیم.",
        ]
        let talks: [(String, [UUID?], Bool)] = [
            ("جلسهٔ بودجه", [sara.id, ali.id], true), ("برنامهٔ محصول", [sara.id, neda.id], true),
            ("تماس با مشتری", [sara.id, nil], false), // speaker 0 sounds like Sara (suggestion)
        ]
        for (i, talk) in talks.enumerated() {
            let project = app.createProject(title: talk.0)
            project.showSpeakers = true
            let entry = Entry(kind: .live)
            entry.createdAt = Date().addingTimeInterval(Double(-i) * 86_400 * 3)
            var segs: [TranscriptSegment] = []
            var turns: [SpeakerTurn] = []
            for (k, line) in lines.enumerated() {
                var seg = TranscriptSegment(start: Double(k) * 7, end: Double(k) * 7 + (k % 2 == 0 ? 6.5 : 4), text: line)
                seg.speaker = k % 2
                segs.append(seg)
                turns.append(SpeakerTurn(start: seg.start, end: seg.end, speaker: k % 2))
            }
            entry.text = segs.map(\.text).joined(separator: " ")
            entry.segments = segs
            entry.duration = 42
            entry.speakerTurns = turns
            entry.speakerEmbeddings = [0: voice(0.3), 1: voice(Float(4 + i))]
            var links: [Int: SpeakerLink] = [:]
            for (speaker, id) in talk.1.enumerated() { if let id { links[speaker] = SpeakerLink(person: id, confirmed: talk.2) } }
            entry.speakerPeople = links
            entry.project = project
            app.context.insert(entry)
        }
        try? app.context.save()
        app.people.refreshSuggestions()
        if env["BOBNEVIS_PERSON"] == "1" { app.selectedPersonID = sara.id }
    }

    static func snapshot(to url: URL) {
        if env["BOBNEVIS_HUD_DEMO"] == "1",
           let hud = NSApp.windows.first(where: { $0 is NSPanel && $0.isVisible && $0.level == .statusBar }),
           let view = hud.contentView,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            return
        }
        if env["BOBNEVIS_INTRO"] == "1",
           let intro = NSApp.windows.first(where: { $0.isVisible && ($0.identifier?.rawValue.contains("intro") ?? false) }),
           let view = intro.contentView?.superview ?? intro.contentView,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            return
        }
        let preferSettings = env["BOBNEVIS_OPEN_SETTINGS"] == "1"
        let candidates = NSApp.windows.filter { $0.isVisible && $0.contentView != nil && $0.frame.height > 300 }
        guard let window = (preferSettings ? candidates.min(by: { $0.frame.width < $1.frame.width }) : candidates.max(by: { $0.frame.width < $1.frame.width })),
              let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    static func seedDemo(app: AppModel) {
        let ctx = app.context
        let existing = (try? ctx.fetch(FetchDescriptor<Project>())) ?? []
        guard !existing.contains(where: { $0.title == "جلسهٔ تیم · Team meeting" }) else {
            app.selectedProjectID = existing.first(where: { $0.title == "جلسهٔ تیم · Team meeting" })?.id
            return
        }
        let project = Project(title: "جلسهٔ تیم · Team meeting")
        ctx.insert(project)

        let samples: [(Entry.Kind, String?, Double, String)] = [
            (.file, "voice-note-1.ogg", 47,
             "سلام بچه‌ها، امروز می‌خواهم دربارهٔ برنامهٔ هفتهٔ بعد صحبت کنم. اول از همه نسخهٔ جدید اپلیکیشن باید تا پنجشنبه آماده شود و بعد از آن تست‌ها را شروع می‌کنیم."),
            (.file, "meeting-part-2.m4a", 263,
             "در مورد طراحی هم چند پیشنهاد دارم. رنگ‌ها کمی گرم‌تر شوند و فونت فارسی نازک‌تر باشد. همچنین باید مطمئن شویم که متن‌های انگلیسی مثل PDF یا Claude Code وسط جمله‌های فارسی درست نمایش داده می‌شوند."),
            (.live, nil, 18,
             "یادم باشد فردا ساعت ده با تیم طراحی تماس بگیرم."),
        ]
        var date = Date().addingTimeInterval(-3600)
        for (kind, name, duration, text) in samples {
            let entry = Entry(kind: kind, sourceName: name)
            entry.text = text
            entry.duration = duration
            entry.createdAt = date
            entry.project = project
            ctx.insert(entry)
            date = date.addingTimeInterval(900)
        }
        let p2 = Project(title: "Podcast · قسمت ۱۲")
        ctx.insert(p2)
        let e = Entry(kind: .file, sourceName: "episode-12.mp3")
        e.text = "به پادکست ما خوش آمدید. در این قسمت دربارهٔ هوش مصنوعی و زبان فارسی صحبت می‌کنیم."
        e.duration = 1834
        e.project = p2
        ctx.insert(e)
        try? ctx.save()
        app.selectedProjectID = project.id
    }
}
#endif
