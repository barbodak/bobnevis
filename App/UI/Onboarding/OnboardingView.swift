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
