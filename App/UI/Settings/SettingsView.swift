import ServiceManagement
import BobnevisCore
import BobnevisDictation
import BobnevisIntegrations
import KeyboardShortcuts
import SwiftUI

struct SettingsView: View {
    @State private var tab = SettingsView.initialTab

    /// Debug builds: BOBNEVIS_SETTINGS_TAB=models opens that tab (for snapshots).
    private static var initialTab: String {
        #if DEBUG
        ProcessInfo.processInfo.environment["BOBNEVIS_SETTINGS_TAB"] ?? "general"
        #else
        "general"
        #endif
    }

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag("general")
            ModelSettings()
                .tabItem { Label("Models", systemImage: "cpu") }
                .tag("models")
            DictationSettings()
                .tabItem { Label("Dictation", systemImage: "keyboard") }
                .tag("dictation")
            IntegrationSettings()
                .tabItem { Label("Integrations", systemImage: "puzzlepiece.extension") }
                .tag("integrations")
            AIToolsSettings()
                .tabItem { Label("AI tools", systemImage: "sparkles") }
                .tag("ai")
            StorageSettings()
                .tabItem { Label("Storage", systemImage: "internaldrive") }
                .tag("storage")
            AboutSettings()
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag("about")
        }
        .frame(width: 680, height: 560)
        .tint(Theme.accent)
    }
}

private struct GeneralSettings: View {
    @AppStorage(Prefs.Key.language) private var language = SpokenLanguage.persian.rawValue
    @AppStorage(Prefs.Key.fixHalfSpaces) private var fixHalfSpaces = true
    @AppStorage(Prefs.Key.persianDigits) private var persianDigits = true
    @AppStorage(Prefs.Key.showInMenuBar) private var showInMenuBar = true
    @AppStorage(Prefs.Key.transcriptTypeface) private var typeface = "vazirmatn"
    @AppStorage(Prefs.Key.transcriptWeight) private var weight = "light"
    @AppStorage(Prefs.Key.transcriptSize) private var size = 17.0

    @AppStorage(Prefs.Key.appLanguage) private var appLanguage = "fa"
    @AppStorage(Prefs.Key.appearance) private var appearance = "system"
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Picker("App language", selection: $appLanguage) {
                Text("فارسی").tag("fa")
                Text("English").tag("en")
            }
            .onChange(of: appLanguage) { _, _ in Prefs.applyAppLanguage() }
            Text("Restart Bobnevis to apply.").font(.caption).foregroundStyle(.secondary)
            Picker("Appearance", selection: $appearance) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.segmented)
            .onChange(of: appearance) { _, _ in Prefs.applyAppearance() }
            Picker("Spoken language", selection: $language) {
                ForEach(SpokenLanguage.allCases) { Text(LocalizedStringKey($0.displayName)).tag($0.rawValue) }
            }
            Section("Persian text cleanup") {
                Toggle("Fix half-spaces (می‌خواهم, کتاب‌ها)", isOn: $fixHalfSpaces)
                Toggle("Use Persian digits (۱۲۳)", isOn: $persianDigits)
                Text("Arabic ي and ك are always replaced with Persian ی and ک.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Transcript text") {
                Picker("Font", selection: $typeface) {
                    ForEach(Theme.Typeface.allCases) { Text($0.displayName).tag($0.rawValue) }
                }
                Picker("Weight", selection: $weight) {
                    ForEach([Theme.FarsiWeight.thin, .extraLight, .light, .regular]) { Text($0.displayName).tag($0.rawValue) }
                }
                Slider(value: $size, in: 13 ... 26, step: 1) { Text("Size") }
                TranscriptText(text: "سلام! این یک نمونه متن است؛ می‌خواهم ببینم PDF و Claude Code وسط جمله چطور دیده می‌شوند. ۱۲۳۴")
                    .padding(.vertical, 4)
            }
            Section {
                Toggle("Show in menu bar", isOn: $showInMenuBar)
                Toggle("Open at login", isOn: Binding(
                    get: { SMAppService.mainApp.status == .enabled },
                    set: { on in try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }))
            }
            Section {
                HStack {
                    Text("New here, or want a refresher?")
                    Spacer()
                    Button("Show the intro") { openWindow(id: "intro") }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ModelSettings: View {
    @Environment(AppModel.self) private var app
    @State private var customRepo = ""
    @State private var customVariant = ""
    @State private var customName = ""

    var body: some View {
        let installed = app.models.allModels.filter { app.models.isInstalled($0) }
        let available = app.models.allModels.filter { !app.models.isInstalled($0) }
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                VStack(alignment: .leading, spacing: 6) {
                    YourMacLine()
                    Text("Click a downloaded model to use it. Models are stored in ~/Library/Application Support/Bobnevis/Models.")
                        .font(Theme.Fonts.ui(12))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .padding(.bottom, 4)

                if !installed.isEmpty {
                    SectionLabel(String(localized: "On this Mac"))
                    ForEach(installed) { row($0) }
                }
                if !available.isEmpty {
                    SectionLabel(String(localized: "Download"))
                    ForEach(available) { row($0) }
                }

                SectionLabel(String(localized: "Add a custom model"))
                VStack(alignment: .leading, spacing: 10) {
                    Text("Any WhisperKit (CoreML) model on Hugging Face, e.g. a Persian fine-tune converted with whisperkittools.")
                        .font(Theme.Fonts.ui(12)).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    TextField("Hugging Face repo, e.g. argmaxinc/whisperkit-coreml", text: $customRepo)
                    TextField("Model folder in the repo, e.g. openai_whisper-large-v3", text: $customVariant)
                    TextField("Display name (optional)", text: $customName)
                    Button("Add model") {
                        app.models.addCustomModel(repo: customRepo.trimmingCharacters(in: .whitespaces),
                                                  variant: customVariant.trimmingCharacters(in: .whitespaces),
                                                  displayName: customName)
                        customRepo = ""; customVariant = ""; customName = ""
                    }
                    .buttonStyle(.claySecondary)
                    .disabled(customRepo.isEmpty || customVariant.isEmpty)
                }
                .textFieldStyle(.roundedBorder)
                .padding(16)
                .clayCard(radius: Theme.Radius.medium)
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.vertical, Theme.Spacing.l)
        }
        .environment(\.layoutDirection, Prefs.isFarsiUI ? .rightToLeft : .leftToRight)
        // Keep the cards from sliding under the Settings tab bar.
        .clipped()
        .background(Theme.background)
    }

    private func row(_ model: ModelDescriptor) -> some View {
        ModelRow(model: model)
            .contextMenu {
                if app.models.isInstalled(model) {
                    Button("Delete download", role: .destructive) { try? app.models.delete(model) }
                }
                if model.isCustom {
                    Button("Remove from list", role: .destructive) { app.models.removeCustomModel(model) }
                }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([app.models.folder(for: model)])
                }
            }
    }
}

private struct DictationSettings: View {
    @AppStorage(Prefs.Key.holdToTalk) private var holdToTalk = true
    @AppStorage(Prefs.Key.typeTentative) private var typeTentative = true
    @AppStorage(Prefs.Key.silenceTimeout) private var silenceTimeout = 0.0
    @AppStorage(Prefs.Key.saveDictations) private var saveDictations = true
    @AppStorage(Prefs.Key.playSounds) private var playSounds = true
    @AppStorage(Prefs.Key.modifierTrigger) private var modifierTrigger = "none"
    @Environment(AppModel.self) private var app
    @State private var axGranted = LiveTyper.isTrusted

    var body: some View {
        Form {
            Section {
                ShortcutRow(title: "Dictation shortcut:", name: .toggleDictation,
                            defaultShortcut: KeyboardShortcuts.Name.defaultToggle, allowsSingleModifier: true)
                Text("On MacBook keyboards the F keys control brightness, sound and so on: hold fn with them, or turn on “Use F1, F2, etc. keys as standard function keys” in System Settings → Keyboard.")
                    .font(.caption).foregroundStyle(.secondary)
                if modifierTrigger == ModifierHotkey.Key.fn.rawValue {
                    Text("Tip: set System Settings → Keyboard → “Press 🌐 key to” → Do Nothing.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Hold the shortcut to talk, release to stop", isOn: $holdToTalk)
                Text("A quick tap starts dictation and another tap stops it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Typing") {
                Toggle("Type words immediately, then correct them", isOn: $typeTentative)
                Text("When off, Bobnevis waits until each phrase is final before typing (no corrections, slightly slower).")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Stop automatically after silence", selection: $silenceTimeout) {
                    Text("Never").tag(0.0)
                    Text("2 seconds").tag(2.0)
                    Text("3 seconds").tag(3.0)
                    Text("5 seconds").tag(5.0)
                }
                Toggle("Keep a history in the Dictations project", isOn: $saveDictations)
                Toggle("Play start and stop sounds", isOn: $playSounds)
            }
            Section("Safety net") {
                ShortcutRow(title: "Paste last dictation:", name: .pasteLastDictation,
                            defaultShortcut: .init(.v, modifiers: [.control, .command]))
                Text("Press Esc while dictating to cancel.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Permission") {
                HStack {
                    Label(axGranted ? "Accessibility is allowed" : "Accessibility is needed to type into other apps",
                          systemImage: axGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(axGranted ? .green : .orange)
                    Spacer()
                    if !axGranted {
                        Button("Open System Settings") {
                            LiveTyper.requestTrust()
                            LiveTyper.openAccessibilitySettings()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in
            let was = axGranted
            axGranted = LiveTyper.isTrusted
            if !was && axGranted { app.dictation.configureModifierTrigger() }
        }
    }
}

private struct IntegrationSettings: View {
    var body: some View {
        TelegramSetupView()
    }
}

private struct ComingIntegrations: View {
    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 34))
                .foregroundStyle(Theme.accent)
            Text("Integrations are coming")
                .font(Theme.Fonts.display(18))
            Text("Add-ons like a local Telegram bot that transcribes your voice notes will appear here. Developers: see Packages/BobnevisKit/Sources/BobnevisIntegrations/README.md.")
                .font(Theme.Fonts.ui(12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Where Bobnevis keeps things on disk, how big they are, and one-click cleanup.
private struct StorageSettings: View {
    @Environment(AppModel.self) private var app
    @State private var recordings = (count: 0, bytes: Int64(0))
    @State private var modelsBytes: Int64 = 0
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                folderRow(title: "Recordings", icon: "waveform",
                          detail: String(localized: "\(recordings.count) files · \(size(recordings.bytes))"),
                          url: AudioLibrary.folder)
                Text("Audio kept from recordings inside projects, so you can play them back. You can delete any of these files in Finder: the text stays.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Delete all recordings…", role: .destructive) { confirmDelete = true }
                        .disabled(recordings.count == 0)
                }
            }
            Section {
                folderRow(title: "Speech models", icon: "cpu", detail: size(modelsBytes), url: ModelStore.defaultBaseURL)
                Text("Remove a model from the Models tab, or delete its folder in Finder.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Never saved") {
                Label("Dictation audio", systemImage: "keyboard")
                Label("Telegram voice notes (only their text is kept)", systemImage: "paperplane")
                Label("Files you drop in: Bobnevis only remembers where they are", systemImage: "doc")
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .confirmationDialog("Delete all recordings?", isPresented: $confirmDelete) {
            Button("Delete recordings", role: .destructive) {
                app.playback.stop()
                AudioLibrary.deleteAll(context: app.context)
                refresh()
            }
        } message: {
            Text("Transcripts stay. Only the audio files are removed.")
        }
    }

    private func folderRow(title: LocalizedStringKey, icon: String, detail: String, url: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer()
            Text(detail).foregroundStyle(.secondary).monospacedDigit()
            Button("Show in Finder") {
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func refresh() {
        AudioLibrary.forgetMissing(context: app.context)
        recordings = AudioLibrary.usage()
        modelsBytes = Self.folderSize(ModelStore.defaultBaseURL)
    }

    private func size(_ bytes: Int64) -> String {
        let s = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return Prefs.isFarsiUI ? s.persianDigits : s
    }

    static func folderSize(_ url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in e {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
    }
}

private struct AboutSettings: View {
    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            LivelyMascot(mood: .idle).frame(width: 110, height: 110)
            Text("Bobnevis").font(Theme.Fonts.display(24))
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .font(.caption).foregroundStyle(.secondary)
            Text("On-device Farsi speech-to-text. Open source under the MIT license.\nBuilt with WhisperKit, KeyboardShortcuts, libopus and the Vazirmatn font.")
                .font(Theme.Fonts.ui(12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
