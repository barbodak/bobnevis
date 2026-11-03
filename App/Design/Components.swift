import SwiftUI

// Small reusable building blocks. Restyle here and the whole app follows.

/// Chunky rounded button: orange (primary) or soft (secondary).
struct ClayButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet }
    var kind: Kind = .primary
    var size: ControlSize = .regular

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .font(Theme.Fonts.ui(size == .large ? 15 : 13, weight: .semibold))
            .padding(.horizontal, size == .large ? 22 : 14)
            .padding(.vertical, size == .large ? 11 : 7)
            .foregroundStyle(foreground)
            .background(
                Capsule(style: .continuous)
                    .fill(background)
                    .overlay(Capsule().strokeBorder(.white.opacity(kind == .primary ? 0.25 : 0), lineWidth: 1))
                    .shadow(color: shadow, radius: pressed ? 1 : 6, y: pressed ? 1 : 3)
            )
            // Squish like a soft toy when pressed, wobble back on release.
            .scaleEffect(x: pressed ? 1.06 : 1, y: pressed ? 0.9 : 1)
            .animation(Motion.jelly, value: pressed)
            .contentShape(Capsule())
    }

    private var background: Color {
        switch kind {
        case .primary: return Theme.accent
        case .secondary: return Theme.cardRaised
        case .quiet: return .clear
        }
    }

    private var foreground: Color {
        kind == .primary ? .white : Theme.ink
    }

    private var shadow: Color {
        switch kind {
        case .primary: return Theme.accent.opacity(0.35)
        case .secondary: return Theme.Palette.navy.opacity(0.10)
        case .quiet: return .clear
        }
    }
}

extension ButtonStyle where Self == ClayButtonStyle {
    static var clay: ClayButtonStyle { ClayButtonStyle() }
    static var claySecondary: ClayButtonStyle { ClayButtonStyle(kind: .secondary) }
    static var clayQuiet: ClayButtonStyle { ClayButtonStyle(kind: .quiet) }
    static func clay(_ kind: ClayButtonStyle.Kind, size: ControlSize = .regular) -> ClayButtonStyle {
        ClayButtonStyle(kind: kind, size: size)
    }
}

/// Round icon-only button with a hover highlight.
struct IconButton: View {
    let systemName: String
    var help: String = ""
    var tint: Color = Theme.inkSecondary
    var size: CGFloat = 28
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.5, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(Circle().fill(hovering ? Theme.selection : .clear))
                .contentShape(Circle())
                .scaleEffect(hovering ? 1.12 : 1)
                .animation(Motion.jelly, value: hovering)
        }
        .buttonStyle(JellyPressStyle())
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Small rounded label, e.g. "4:31" or "Turbo".
struct Chip: View {
    let text: String
    var systemImage: String?
    var tint: Color = Theme.inkSecondary
    var fill: Color = Theme.selection.opacity(0.6)

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 9, weight: .semibold)) }
            Text(text)
        }
        .font(Theme.Fonts.caption)
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(fill))
    }
}

/// Thin rounded progress bar in the accent color.
struct ClayProgressBar: View {
    var value: Double // 0…1
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule().fill(Theme.accent)
                    .frame(width: max(height, geo.size.width * min(max(value, 0), 1)))
                    .animation(.easeOut(duration: 0.3), value: value)
            }
        }
        .frame(height: height)
    }
}

/// A keyboard key cap, e.g. for showing the dictation shortcut.
struct KeyCap: View {
    let label: String
    var body: some View {
        Text(label)
            .font(Theme.Fonts.ui(12, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Theme.cardRaised)
                    .shadow(color: Theme.Palette.navy.opacity(0.18), radius: 0, y: 1.5)
            )
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
    }
}

/// Animated audio level bars for recording states.
struct LevelBars: View {
    var level: Float
    var count = 5
    var color: Color = Theme.accent

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0 ..< count, id: \.self) { i in
                let center = Double(count - 1) / 2
                let weight = 1 - abs(Double(i) - center) / (center + 1)
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: 4 + 16 * CGFloat(min(1, Double(level) * 2.2 * weight + 0.05)))
            }
        }
        .frame(height: 20)
        .animation(.easeOut(duration: 0.12), value: level)
    }
}

extension TimeInterval {
    /// "0:07", "4:31", "1:02:10"
    var clockString: String {
        let total = Int(self.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        let latin = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
        return Prefs.isFarsiUI ? latin.persianDigits : latin
    }
}

extension String {
    /// "12:05" → "۱۲:۰۵"
    var persianDigits: String {
        let map: [Character: Character] = ["0": "۰", "1": "۱", "2": "۲", "3": "۳", "4": "۴",
                                           "5": "۵", "6": "۶", "7": "۷", "8": "۸", "9": "۹"]
        return String(self.map { map[$0] ?? $0 })
    }
}

/// Plain button that squishes when pressed.
struct JellyPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(x: configuration.isPressed ? 1.1 : 1, y: configuration.isPressed ? 0.85 : 1)
            .animation(Motion.jelly, value: configuration.isPressed)
    }
}
