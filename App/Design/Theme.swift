import BobnevisCore
import AppKit
import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
//  Bobnevis design tokens. Every color, font, radius and shadow lives here, so
//  the whole look can be changed (or reverted) from this one file.
//
//  Vibe: a claymation penguin on snow. Snowy off-white surfaces, navy-black clay
//  ink, orange beak/feet accent, icy blue and blush peach as soft secondaries,
//  matte castle-stone for chrome. Clean, Claude-like layout on top.
// ─────────────────────────────────────────────────────────────────────────────

enum Theme {
    // MARK: Palette (raw)

    enum Palette {
        static let snow = Color(hex: 0xF7F5F1)       // main background
        static let snowDeep = Color(hex: 0xEFEBE5)   // sidebar
        static let stone = Color(hex: 0xC9C2B8)      // matte castle wall
        static let stoneDark = Color(hex: 0x8F887E)
        static let cream = Color(hex: 0xFFFDF9)      // cards, penguin belly
        static let navy = Color(hex: 0x1C2340)       // clay ink
        static let navySoft = Color(hex: 0x2B3456)
        static let orange = Color(hex: 0xF0732F)     // beak and feet
        static let peach = Color(hex: 0xF8CFB4)
        static let blush = Color(hex: 0xF4DCD4)
        static let ice = Color(hex: 0xA8D5EA)        // skates

        static let nightBG = Color(hex: 0x141A2E)
        static let nightSidebar = Color(hex: 0x0F1426)
        static let nightCard = Color(hex: 0x1D2542)
        static let nightLine = Color(hex: 0x2C3558)
    }

    // MARK: Semantic colors (light / dark)

    static let background = Color(light: Palette.snow, dark: Palette.nightBG)
    static let sidebar = Color(light: Palette.snowDeep, dark: Palette.nightSidebar)
    static let card = Color(light: Palette.cream, dark: Palette.nightCard)
    static let cardRaised = Color(light: .white, dark: Color(hex: 0x232C4D))
    static let line = Color(light: Palette.stone.opacity(0.55), dark: Palette.nightLine)
    static let ink = Color(light: Palette.navy, dark: Color(hex: 0xF3EEE7))
    static let inkSecondary = Color(light: Palette.navy.opacity(0.62), dark: Color(hex: 0xF3EEE7).opacity(0.62))
    static let inkTertiary = Color(light: Palette.navy.opacity(0.40), dark: Color(hex: 0xF3EEE7).opacity(0.40))
    static let accent = Palette.orange
    static let accentSoft = Color(light: Palette.peach, dark: Palette.orange.opacity(0.22))
    static let selection = Color(light: Palette.blush, dark: Palette.navySoft)
    static let info = Color(light: Palette.ice, dark: Palette.ice.opacity(0.35))
    static let recording = Color(hex: 0xE5484D)
    /// Top-edge sheen on clay surfaces (subtle in dark mode).
    static let highlight = Color(light: .white.opacity(0.75), dark: .white.opacity(0.06))

    // MARK: Typography

    enum Fonts {
        /// Persian transcript text: thin and airy.
        static func farsi(_ size: CGFloat, weight: FarsiWeight = .light) -> Font {
            .custom(weight.postScriptName, size: size)
        }

        /// UI chrome: Vazirmatn when the interface is Farsi (thin, consistent Persian type),
        /// SF otherwise.
        static func ui(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
            Prefs.isFarsiUI ? .custom(vazir(for: weight), size: size * 1.02) : .system(size: size, weight: weight)
        }

        /// Big friendly headings (rounded SF in English, Vazirmatn in Farsi).
        static func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
            Prefs.isFarsiUI ? .custom(vazir(for: weight), size: size) : .system(size: size, weight: weight, design: .rounded)
        }

        /// AppKit version of `display`, for the editable title.
        static func displayNS(_ size: CGFloat) -> NSFont {
            if Prefs.isFarsiUI, let f = NSFont(name: "Vazirmatn-Bold", size: size) { return f }
            let base = NSFont.systemFont(ofSize: size, weight: .semibold)
            return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        }

        static func vazir(for weight: Font.Weight) -> String {
            switch weight {
            case .ultraLight, .thin: return "Vazirmatn-Thin"
            case .light: return "Vazirmatn-Light"
            case .medium: return "Vazirmatn-Medium"
            case .semibold, .bold, .heavy, .black: return "Vazirmatn-Bold"
            default: return "Vazirmatn-Regular"
            }
        }

        static let body = ui(13)
        static let caption = ui(11, weight: .medium)
        static let transcript = farsi(17, weight: .light)
    }

    /// Bundled Persian typefaces the user can pick for transcripts (all OFL).
    enum Typeface: String, CaseIterable, Identifiable {
        case vazirmatn, plex, estedad, shabnam
        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .vazirmatn: return "Vazirmatn"
            case .plex: return "IBM Plex Sans Arabic"
            case .estedad: return "Estedad"
            case .shabnam: return "Shabnam"
            }
        }
        func postScriptName(_ weight: FarsiWeight) -> String {
            switch self {
            case .vazirmatn: return weight.postScriptName
            case .plex:
                switch weight {
                case .thin: return "IBMPlexSansArabic-Thin"
                case .extraLight: return "IBMPlexSansArabic-ExtraLight"
                case .light: return "IBMPlexSansArabic-Light"
                default: return "IBMPlexSansArabic-Regular"
                }
            case .estedad:
                switch weight {
                case .thin: return "Estedad-Thin"
                case .extraLight: return "Estedad-ExtraLight"
                case .light: return "Estedad-Light"
                default: return "Estedad-Regular"
                }
            case .shabnam:
                switch weight {
                case .thin, .extraLight: return "Shabnam-Thin"
                case .light: return "Shabnam-Light"
                default: return "Shabnam"
                }
            }
        }
    }

    /// The transcript font from user preferences (Settings → Appearance).
    static func transcriptFont(typeface: String, weight: String, size: Double) -> Font {
        let face = Typeface(rawValue: typeface) ?? .vazirmatn
        let w = FarsiWeight(rawValue: weight) ?? .light
        return .custom(face.postScriptName(w), size: size)
    }

    static func transcriptNSFont(typeface: String, weight: String, size: Double) -> NSFont {
        let face = Typeface(rawValue: typeface) ?? .vazirmatn
        let w = FarsiWeight(rawValue: weight) ?? .light
        return NSFont(name: face.postScriptName(w), size: size) ?? .systemFont(ofSize: size)
    }

    enum FarsiWeight: String, CaseIterable, Identifiable {
        case thin, extraLight, light, regular, medium, bold
        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .thin: return "Thin"
            case .extraLight: return "Extra Light"
            case .light: return "Light"
            case .regular: return "Regular"
            case .medium: return "Medium"
            case .bold: return "Bold"
            }
        }
        var postScriptName: String {
            switch self {
            case .thin: return "Vazirmatn-Thin"
            case .extraLight: return "Vazirmatn-ExtraLight"
            case .light: return "Vazirmatn-Light"
            case .regular: return "Vazirmatn-Regular"
            case .medium: return "Vazirmatn-Medium"
            case .bold: return "Vazirmatn-Bold"
            }
        }
    }

    // MARK: Shape and spacing

    enum Radius {
        static let small: CGFloat = 8
        static let medium: CGFloat = 14
        static let large: CGFloat = 20
        static let pill: CGFloat = 999
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 20
        static let xl: CGFloat = 32
    }

    /// Max width of the reading column (Claude-style centered conversation).
    static let contentWidth: CGFloat = 760
    static let transcriptLineSpacing: CGFloat = 7
}

// MARK: - Clay surfaces

extension View {
    /// Soft matte "clay" card: rounded, a faint top highlight and a soft, low shadow.
    func clayCard(radius: CGFloat = Theme.Radius.large, fill: Color = Theme.card) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(fill)
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [Theme.highlight, .clear],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 1)
                        .blendMode(.overlay)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Theme.line, lineWidth: 0.5)
                )
                .shadow(color: Theme.Palette.navy.opacity(0.06), radius: 1, y: 1)
                .shadow(color: Theme.Palette.navy.opacity(0.07), radius: 14, y: 6)
        )
    }
}

// MARK: - Farsi text alignment

extension View {
    /// Right-to-left wrapping and right alignment for Persian text, inside a normal
    /// left-to-right Mac layout. Pass the text so mixed/English text stays left-aligned.
    func farsiAligned(_ text: String? = nil, frame: Bool = true) -> some View {
        let rtl = text.map { PersianNormalizer.containsPersian($0) } ?? Prefs.isFarsiUI
        // Frame inside the RTL environment, so `.leading` means the right edge for Persian.
        return self
            .frame(maxWidth: frame ? .infinity : nil, alignment: .leading)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }
}

// MARK: - Color helpers

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }

    /// A color that follows the system appearance.
    init(light: Color, dark: Color) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
    }
}
