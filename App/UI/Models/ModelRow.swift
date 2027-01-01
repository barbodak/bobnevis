import BobnevisCore
import SwiftUI

/// One speech model as a card, in three fixed columns:
/// selection radio · details (name, description, meters, chips) · status (installed / download / progress).
/// Everything follows the layout direction, so in Farsi the radio sits on the right and the status on the left.
struct ModelRow: View {
    @Environment(AppModel.self) private var app
    let model: ModelDescriptor
    var selectable = true

    private enum Layout {
        static let radio: CGFloat = 24
        static let status: CGFloat = 120
        static let padding: CGFloat = 16
    }

    private var isBestForMac: Bool {
        MacProfile.current.best(of: app.models.allModels.filter { !$0.isCustom })?.id == model.id
    }

    /// The description in the current UI language (catalog subtitles are localization keys).
    private var subtitleText: String {
        Bundle.main.localizedString(forKey: model.subtitle, value: model.subtitle, table: nil)
    }

    /// "480 MB" / "1.6 GB", with Persian digits in the Farsi UI.
    private var sizeText: String {
        let mb = model.approximateSizeMB
        let number = mb >= 1000 ? String(format: "%.1f", Double(mb) / 1000) : String(mb)
        let local = Prefs.isFarsiUI ? number.replacingOccurrences(of: ".", with: "٫").persianDigits : number
        return mb >= 1000 ? String(localized: "\(local) GB") : String(localized: "\(local) MB")
    }

    var body: some View {
        let store = app.models
        let installed = store.isInstalled(model)
        let selected = store.selectedModelID == model.id
        let active = selected && installed
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18))
                .foregroundStyle(active ? Theme.accent : Theme.line)
                .frame(width: Layout.radio)
            details(expanded: selected)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The status column is laid over a reserved strip so it stays vertically centered.
        .padding(.trailing, Layout.status + Theme.Spacing.m)
        .overlay(alignment: .trailing) {
            status(installed: installed)
                .frame(width: Layout.status)
        }
        .padding(Layout.padding)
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
        // Read the whole card in the UI language's direction (radio on the right in Farsi).
        .environment(\.layoutDirection, Prefs.isFarsiUI ? .rightToLeft : .leftToRight)
    }

    // MARK: - Details column

    private func details(expanded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            nameLine
            Text(subtitleText)
                .font(Theme.Fonts.ui(12))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(expanded ? nil : 2)
                .lineSpacing(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(subtitleText)
            if model.engine != .tinyASR {
                HStack(spacing: 18) {
                    Meter(label: String(localized: "Accuracy"), value: model.accuracy)
                    Meter(label: String(localized: "Speed"), value: model.speed)
                }
                .fixedSize()
            }
            chips
            if case .failed(let message) = app.models.downloadStates[model.id] {
                Text(message)
                    .font(Theme.Fonts.ui(11))
                    .foregroundStyle(Theme.recording)
                    .lineLimit(2)
                    .help(message)
            }
        }
    }

    /// Name and badge side by side; the badge drops to its own line rather than squeezing the name.
    private var nameLine: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                name.fixedSize()
                badge
            }
            VStack(alignment: .leading, spacing: 6) {
                name
                badge
            }
        }
    }

    private var name: some View {
        Text(model.displayName)
            .font(Theme.Fonts.ui(14, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .lineLimit(2)
    }

    @ViewBuilder
    private var badge: some View {
        if isBestForMac {
            Chip(text: String(localized: "Best for your Mac"), systemImage: "star.fill", tint: .white, fill: Theme.accent)
                .fixedSize()
        } else if model.isRecommended {
            Chip(text: String(localized: "Recommended"), tint: Theme.accent, fill: Theme.accentSoft)
                .fixedSize()
        }
    }

    /// Engine and memory chips: one row if they fit, otherwise stacked. Never word-wrapped.
    private var chips: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { engineChip; memoryChip }
            VStack(alignment: .leading, spacing: 6) { engineChip; memoryChip }
        }
    }

    @ViewBuilder private var engineChip: some View {
        switch model.engine {
        case .tinyASR: MetaChip(text: "TinyASR · CPU", systemImage: "cpu")
        case .mlx: MetaChip(text: String(localized: "MLX · GPU"), systemImage: "cpu")
        case .whisperKit: MetaChip(text: String(localized: "CoreML · Neural Engine"), systemImage: "brain")
        }
    }

    private var memoryChip: some View {
        let fits = MacProfile.current.canRun(model)
        return MetaChip(text: String(localized: "Needs \(model.minMemoryGB) GB+"),
                        systemImage: fits ? "memorychip" : "exclamationmark.triangle.fill",
                        tint: fits ? Theme.inkSecondary : Theme.recording,
                        fill: fits ? Theme.line.opacity(0.35) : Theme.recording.opacity(0.12))
            .help(fits ? "" : String(localized: "This Mac may not have enough memory for this model."))
    }

    // MARK: - Status column

    @ViewBuilder
    private func status(installed: Bool) -> some View {
        let store = app.models
        if case .downloading(let p) = store.downloadStates[model.id] {
            HStack(spacing: 8) {
                ProgressRing(value: p)
                IconButton(systemName: "xmark", help: String(localized: "Cancel download"), size: 24) {
                    store.cancelDownload(model)
                }
            }
        } else if installed {
            MetaChip(text: String(localized: "Installed"), systemImage: "checkmark",
                     tint: Theme.installed, fill: Theme.installed.opacity(0.14), weight: .semibold)
        } else if case .failed = store.downloadStates[model.id] {
            VStack(spacing: 6) {
                Text("Download failed")
                    .font(Theme.Fonts.ui(11, weight: .medium))
                    .foregroundStyle(Theme.recording)
                    .fixedSize()
                downloadButton(title: String(localized: "Retry"), icon: "arrow.clockwise")
            }
        } else {
            downloadButton(title: model.approximateSizeMB > 0 ? sizeText : String(localized: "Download"),
                           icon: "arrow.down")
        }
    }

    private func downloadButton(title: String, icon: String) -> some View {
        Button {
            app.models.download(model)
            if selectable { app.models.selectedModelID = model.id }
        } label: {
            DownloadPill(title: title, icon: icon)
        }
        .buttonStyle(JellyPressStyle())
        .help(String(localized: "Download this model"))
    }
}

private extension Theme {
    static let installed = Color(light: Color(hex: 0x2F8F5B), dark: Color(hex: 0x5CC98A))
}

/// Small capsule with an icon, sized to its text (never wraps).
private struct MetaChip: View {
    let text: String
    var systemImage: String?
    var tint: Color = Theme.inkSecondary
    var fill: Color = Theme.line.opacity(0.35)
    var weight: Font.Weight = .medium

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 9, weight: .semibold)) }
            Text(text).lineLimit(1)
        }
        .font(Theme.Fonts.ui(10.5, weight: weight))
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule(style: .continuous).fill(fill))
        .fixedSize()
    }
}

/// Compact outlined capsule for "↓ 480 MB".
private struct DownloadPill: View {
    let title: String
    let icon: String
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold))
            Text(title).monospacedDigit().lineLimit(1)
        }
        .font(Theme.Fonts.ui(11.5, weight: .semibold))
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(Theme.accentSoft.opacity(hovering ? 1 : 0.6))
        )
        .fixedSize()
        .contentShape(Capsule())
        .padding(3)
        .onHover { hovering = $0 }
    }
}

/// Small circular progress with the percentage inside.
private struct ProgressRing: View {
    let value: Double

    var body: some View {
        let pct = Int((min(max(value, 0), 1) * 100).rounded())
        let label = Prefs.isFarsiUI ? String(pct).persianDigits : String(pct)
        ZStack {
            Circle().stroke(Theme.line, lineWidth: 3)
            Circle()
                .trim(from: 0, to: min(max(value, 0.02), 1))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.3), value: value)
            Text(label + "%")
                .font(Theme.Fonts.ui(9, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.inkSecondary)
                .minimumScaleFactor(0.7)
        }
        .frame(width: 36, height: 36)
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(Theme.Fonts.ui(11, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(Theme.inkTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.horizontal, 4)
    }
}

/// Five little pips, e.g. accuracy 4/5.
struct Meter: View {
    let label: String
    let value: Int
    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(Theme.Fonts.ui(10.5, weight: .medium))
                .foregroundStyle(Theme.inkTertiary)
                .fixedSize()
            HStack(spacing: 2) {
                ForEach(1 ... 5, id: \.self) { i in
                    Capsule().fill(i <= value ? Theme.accent : Theme.line).frame(width: 8, height: 4)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)/5")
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
