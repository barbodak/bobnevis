import BobnevisCore
import BobnevisDictation
import KeyboardShortcuts
import SwiftUI

/// First launch: pick and download a model, then grant microphone and Accessibility.
struct OnboardingView: View {
    @Environment(AppModel.self) private var app
    var onFinish: () -> Void
    @State private var step = Int(ProcessInfo.processInfo.environment["BOBNEVIS_ONBOARDING_STEP"] ?? "") ?? 0

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: Theme.Spacing.l)
            Group {
                switch step {
                case 0: WelcomeStep { step = 1 }
                case 1: ModelStep { step = 2 }
                default: PermissionsStep(onFinish: onFinish)
                }
            }
            .frame(maxWidth: 560)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
            Spacer(minLength: Theme.Spacing.l)
            StepDots(count: 3, current: step)
                .padding(.bottom, Theme.Spacing.l)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ZStack { Theme.background; SnowFall() } }
        .animation(Motion.boing, value: step)
    }
}

private struct StepDots: View {
    let count: Int
    let current: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0 ..< count, id: \.self) { i in
                Capsule().fill(i == current ? Theme.accent : Theme.line)
                    .frame(width: i == current ? 18 : 6, height: 6)
            }
        }
        .animation(.spring, value: current)
    }
}

private struct WelcomeStep: View {
    var next: () -> Void
    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            LivelyMascot(mood: .happy).frame(width: 150, height: 150)
            Text("Welcome to Bobnevis")
                .font(Theme.Fonts.display(30))
                .foregroundStyle(Theme.ink)
            Text("سلام! صدایت را به متن تبدیل می‌کنم.")
                .font(Theme.Fonts.farsi(20, weight: .extraLight))
                .foregroundStyle(Theme.inkSecondary)
            Text("Transcribe Farsi voice files and dictate into any app. It all runs on your Mac: no account, no cloud, and your audio is never saved.")
                .font(Theme.Fonts.ui(14))
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            Button("Get started", action: next)
                .buttonStyle(.clay(.primary, size: .large))
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct ModelStep: View {
    @Environment(AppModel.self) private var app
    var next: () -> Void

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            VStack(spacing: 6) {
                Text("Choose a speech model")
                    .font(Theme.Fonts.display(26))
                    .foregroundStyle(Theme.ink)
                Text("It downloads once and then works offline. You can switch any time in Settings.")
                    .font(Theme.Fonts.ui(13))
                    .foregroundStyle(Theme.inkSecondary)
                YourMacLine()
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
                .padding(4)
            }
            .frame(maxHeight: 420)
            Button("Continue") {
                app.loadSelectedModel()
                next()
            }
            .buttonStyle(.clay(.primary, size: .large))
            .disabled(!app.models.isInstalled(app.models.selectedModel))
            .keyboardShortcut(.defaultAction)
        }
    }
}

private struct PermissionsStep: View {
    @Environment(AppModel.self) private var app
    var onFinish: () -> Void
    @State private var micGranted = MicrophoneCapture.permissionStatus == .authorized
    @State private var axGranted = LiveTyper.isTrusted
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            VStack(spacing: 6) {
                Text("Two quick permissions")
                    .font(Theme.Fonts.display(26))
                    .foregroundStyle(Theme.ink)
                Text("So Bobnevis can hear you and type for you.")
                    .font(Theme.Fonts.ui(13))
                    .foregroundStyle(Theme.inkSecondary)
            }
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
            HStack(spacing: 8) {
                Text("Dictation shortcut:")
                    .font(Theme.Fonts.ui(13))
                    .foregroundStyle(Theme.inkSecondary)
                KeyboardShortcuts.Recorder(for: .toggleDictation)
            }
            Button("Start using Bobnevis", action: onFinish)
                .buttonStyle(.clay(.primary, size: .large))
                .keyboardShortcut(.defaultAction)
            Text("You can skip a permission now and grant it later.")
                .font(Theme.Fonts.ui(11))
                .foregroundStyle(Theme.inkTertiary)
        }
        .onReceive(timer) { _ in
            micGranted = MicrophoneCapture.permissionStatus == .authorized
            let was = axGranted
            axGranted = LiveTyper.isTrusted
            if !was && axGranted { app.dictation.configureModifierTrigger() }
        }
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

/// A model in a list: name, size, download/progress/select controls.
struct ModelRow: View {
    @Environment(AppModel.self) private var app
    let model: ModelDescriptor
    var selectable = true

    private var isBestForMac: Bool {
        MacProfile.current.best(of: app.models.allModels.filter { !$0.isCustom })?.id == model.id
    }

    var body: some View {
        let store = app.models
        let installed = store.isInstalled(model)
        let selected = store.selectedModelID == model.id
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: selected && installed ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18))
                .foregroundStyle(selected && installed ? Theme.accent : Theme.line)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.displayName).font(Theme.Fonts.ui(14, weight: .semibold)).foregroundStyle(Theme.ink)
                    if isBestForMac {
                        Chip(text: String(localized: "Best for your Mac"), systemImage: "star.fill", tint: .white, fill: Theme.accent)
                    } else if model.isRecommended {
                        Chip(text: String(localized: "Recommended"), tint: Theme.accent, fill: Theme.accentSoft)
                    }
                }
                Text(LocalizedStringKey(model.subtitle)).font(Theme.Fonts.ui(12)).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    Meter(label: String(localized: "Accuracy"), value: model.accuracy)
                    Meter(label: String(localized: "Speed"), value: model.speed)
                    Label(model.engine == .mlx ? "MLX · GPU" : "CoreML · Neural Engine",
                          systemImage: model.engine == .mlx ? "cpu" : "brain")
                        .font(Theme.Fonts.ui(10, weight: .medium))
                        .foregroundStyle(Theme.inkTertiary)
                    let fits = MacProfile.current.canRun(model)
                    Label(String(localized: "Needs \(model.minMemoryGB) GB+"),
                          systemImage: fits ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(Theme.Fonts.ui(10, weight: .medium))
                        .foregroundStyle(fits ? Theme.inkTertiary : Theme.recording)
                }
                .padding(.top, 2)
                if case .downloading(let p) = store.downloadStates[model.id] {
                    ClayProgressBar(value: p, height: 4).padding(.top, 4)
                }
                if case .failed(let message) = store.downloadStates[model.id] {
                    Text(message).font(Theme.Fonts.ui(11)).foregroundStyle(Theme.recording).lineLimit(2)
                }
            }
            Spacer()
            trailing(installed: installed)
        }
        .padding(Theme.Spacing.m)
        .clayCard(radius: Theme.Radius.medium, fill: selected ? Theme.cardRaised : Theme.card)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .strokeBorder(selected ? Theme.accent.opacity(0.6) : .clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            guard selectable, installed else { return }
            app.models.selectedModelID = model.id
            app.loadSelectedModel()
        }
    }

    @ViewBuilder
    private func trailing(installed: Bool) -> some View {
        let store = app.models
        if case .downloading(let p) = store.downloadStates[model.id] {
            HStack(spacing: 6) {
                Text("\(Int(p * 100))%").font(Theme.Fonts.ui(12, weight: .medium)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                IconButton(systemName: "xmark", help: String(localized: "Cancel download")) { store.cancelDownload(model) }
            }
        } else if installed {
            Text("Downloaded").font(Theme.Fonts.ui(11, weight: .medium)).foregroundStyle(Theme.inkTertiary)
        } else {
            Button {
                store.download(model)
                if selectable { store.selectedModelID = model.id }
            } label: {
                Label(model.approximateSizeMB > 0 ? model.sizeDescription : String(localized: "Download"), systemImage: "arrow.down.circle")
            }
            .buttonStyle(.claySecondary)
        }
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(Theme.Fonts.ui(10, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(Theme.inkTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
    }
}

/// Five little pips, e.g. accuracy 4/5.
struct Meter: View {
    let label: String
    let value: Int
    var body: some View {
        HStack(spacing: 4) {
            Text(label).font(Theme.Fonts.ui(10, weight: .medium)).foregroundStyle(Theme.inkTertiary)
            HStack(spacing: 2) {
                ForEach(1 ... 5, id: \.self) { i in
                    Capsule().fill(i <= value ? Theme.accent : Theme.line).frame(width: 7, height: 4)
                }
            }
        }
    }
}

/// "Your Mac: Apple M4 Pro · 24 GB"
struct YourMacLine: View {
    var body: some View {
        let mac = MacProfile.current
        Label(String(localized: "Your Mac: \(mac.chip) · \(mac.memoryGB) GB memory"), systemImage: "laptopcomputer")
            .font(Theme.Fonts.ui(11, weight: .medium))
            .foregroundStyle(Theme.inkSecondary)
    }
}
