import BobnevisCore
import SwiftUI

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
