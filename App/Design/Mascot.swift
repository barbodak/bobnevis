import SwiftUI

/// "Nevi", Bobnevis' clay bird mascot: an original character, a chubby
/// navy-and-cream bird with an orange beak and an icy-blue scarf, modeled to look
/// like soft matte clay.
///
/// Self-contained (no Theme dependency) so `scripts/make-icon.swift` can render it.
struct Mascot: View {
    enum Mood { case idle, listening, thinking, sleeping, happy }
    var mood: Mood = .idle
    var showsScarf = true
    /// Animation inputs (driven by `LivelyMascot`).
    var blink = false
    var beakOpen: CGFloat = 0      // 0…1
    var wingFlap: Double = 0       // extra degrees
    /// A little belly pocket (holds the Telegram phone).
    var showsPocket = false
    /// 0 = phone in the pocket, 1 = held up in front of the chest.
    var phone: CGFloat = 0
    /// How far the right flipper reaches for the phone (0…1).
    var reach: CGFloat = 0
    /// Scroll position of the phone's screen content (any number; wraps).
    var phoneScroll: CGFloat = 0
    /// Eyes looking down at the phone (0…1).
    var lookDown: CGFloat = 0
    /// Sitting behind a laptop (we see the lid's back), flippers on the keyboard.
    var laptop = false
    /// How far each flipper is pressing a key, 0…1.
    var tapLeft: CGFloat = 0
    var tapRight: CGFloat = 0

    private enum C {
        static let body = Color(red: 0.11, green: 0.14, blue: 0.25)
        static let bodyLight = Color(red: 0.22, green: 0.27, blue: 0.43)
        static let belly = Color(red: 1.0, green: 0.98, blue: 0.95)
        static let bellyShade = Color(red: 0.91, green: 0.88, blue: 0.84)
        static let orange = Color(red: 0.94, green: 0.45, blue: 0.18)
        static let orangeLight = Color(red: 0.99, green: 0.62, blue: 0.35)
        static let scarf = Color(red: 0.66, green: 0.84, blue: 0.92)
        static let scarfShade = Color(red: 0.49, green: 0.71, blue: 0.82)
        static let cheek = Color(red: 0.97, green: 0.66, blue: 0.62)
        static let pocket = Color(red: 0.86, green: 0.83, blue: 0.79)
        static let tgBlue = Color(red: 0.16, green: 0.67, blue: 0.93)
        static let phoneBody = Color(red: 0.16, green: 0.18, blue: 0.24)
    }

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height) / 100
            ZStack {
                // Ground shadow.
                Ellipse().fill(Color.black.opacity(0.12))
                    .frame(width: 56 * s, height: 7 * s).blur(radius: 2 * s)
                    .offset(y: 44 * s)

                // Feet.
                foot(s).offset(x: -11 * s, y: 40 * s)
                foot(s).offset(x: 11 * s, y: 40 * s)

                // Wings (little clay nubs).
                if laptop {
                    // Drawn later, in front of the belly, reaching for the keyboard.
                } else {
                wing(s).rotationEffect(.degrees(18 + wingFlap), anchor: .top).offset(x: -31 * s, y: 8 * s)
                if showsPocket && (reach > 0.01 || phone > 0.01) {
                    let pose = BackPocket.wing(reach: reach, phone: phone)
                    wing(s).scaleEffect(x: -1)
                        .rotationEffect(.degrees(pose.angle), anchor: .top)
                        .offset(x: pose.x * s, y: pose.y * s)
                        .zIndex(pose.front ? 6 : 0)
                } else {
                    wing(s).scaleEffect(x: -1).rotationEffect(.degrees(-18 - wingFlap), anchor: .top).offset(x: 31 * s, y: 8 * s)
                }
                }

                // Phone behind the back (coming out of the back pocket).
                if showsPocket && phone > 0.001 && phone < 0.5 { phoneView(s).modifier(PhonePath(p: phone, s: s)) }

                // Body: an egg of navy clay.
                Ellipse()
                    .fill(RadialGradient(colors: [C.bodyLight, C.body],
                                         center: UnitPoint(x: 0.35, y: 0.25),
                                         startRadius: 2 * s, endRadius: 60 * s))
                    .frame(width: 66 * s, height: 80 * s)
                    .offset(y: 2 * s)
                    .shadow(color: .black.opacity(0.18), radius: 3 * s, x: 1 * s, y: 3 * s)

                // Belly.
                Ellipse()
                    .fill(RadialGradient(colors: [C.belly, C.bellyShade],
                                         center: UnitPoint(x: 0.4, y: 0.3),
                                         startRadius: 4 * s, endRadius: 40 * s))
                    .frame(width: 46 * s, height: 54 * s)
                    .offset(y: 13 * s)

                // Face.
                face(s).offset(y: -18 * s)

                if showsScarf { scarf(s).offset(y: 3 * s) }

                // Around the front: held over the belly.
                if showsPocket && phone >= 0.5 { phoneView(s).modifier(PhonePath(p: phone, s: s)).zIndex(5) }

                if laptop {
                    // Screen light on the face.
                    Ellipse().fill(C.scarf.opacity(0.22)).frame(width: 50 * s, height: 30 * s)
                        .blur(radius: 5 * s).offset(y: -12 * s).blendMode(.screen)
                    // Flippers come forward from the shoulders and dip behind the lid on each key press.
                    typingWing(s).rotationEffect(.degrees(-14 - 8 * Double(tapLeft)), anchor: .top)
                        .offset(x: -27 * s, y: (3 + 10 * tapLeft - 3 * tapRight) * s)
                    typingWing(s).scaleEffect(x: -1).rotationEffect(.degrees(14 + 8 * Double(tapRight)), anchor: .top)
                        .offset(x: 27 * s, y: (3 + 10 * tapRight - 3 * tapLeft) * s)
                    // A little "tick" over the keys under the flipper that just pressed.
                    keyTick(s).opacity(Double(max(0, tapLeft - 0.5) * 2)).offset(x: -18 * s, y: 19 * s)
                    keyTick(s).opacity(Double(max(0, tapRight - 0.5) * 2)).offset(x: 18 * s, y: 19 * s)
                    laptopView(s).offset(y: 37 * s)
                }

                if mood == .sleeping {
                    Text("z")
                        .font(.system(size: 13 * s, weight: .bold, design: .rounded))
                        .foregroundStyle(C.scarfShade)
                        .offset(x: 30 * s, y: -38 * s)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        // A drawing, not a layout: never mirror it for right-to-left languages.
        .environment(\.layoutDirection, .leftToRight)
    }

    // MARK: Parts

    private func face(_ s: CGFloat) -> some View {
        ZStack {
            // Cheeks.
            Circle().fill(C.cheek.opacity(0.55)).frame(width: 8 * s).blur(radius: 1 * s).offset(x: -15 * s, y: 6 * s)
            Circle().fill(C.cheek.opacity(0.55)).frame(width: 8 * s).blur(radius: 1 * s).offset(x: 15 * s, y: 6 * s)
            // Eyes.
            eye(s).offset(x: -10 * s)
            eye(s).offset(x: 10 * s)
            // Beak.
            beak(s).offset(y: 7 * s)
        }
    }

    @ViewBuilder
    private func eye(_ s: CGFloat) -> some View {
        if blink && mood != .sleeping && mood != .happy {
            Capsule().fill(C.belly).frame(width: 8 * s, height: 1.6 * s)
        } else {
            openOrClosedEye(s)
        }
    }

    @ViewBuilder
    private func openOrClosedEye(_ s: CGFloat) -> some View {
        switch mood {
        case .sleeping, .happy:
            // Closed, smiling arcs.
            Arc(flipped: mood == .happy)
                .stroke(C.belly, style: StrokeStyle(lineWidth: 1.8 * s, lineCap: .round))
                .frame(width: 7 * s, height: 3.5 * s)
        default:
            ZStack {
                Ellipse().fill(C.belly).frame(width: 9 * s, height: 10 * s)
                Circle().fill(C.body)
                    .frame(width: 5 * s)
                    .offset(y: laptop ? (0.5 + 2.2 * lookDown) * s : mood == .listening ? -1.5 * s : (mood == .thinking ? -2 * s : (0.5 + 2.2 * lookDown) * s))
                    .offset(x: mood == .thinking ? 1.5 * s : 0)
                Circle().fill(.white).frame(width: 1.8 * s).offset(x: -1 * s, y: -1.5 * s)
            }
        }
    }

    private func beak(_ s: CGFloat) -> some View {
        let open = max(beakOpen, mood == .listening ? 0.25 : 0)
        return ZStack {
            // Lower beak drops as the mouth opens.
            Capsule()
                .fill(C.orange)
                .frame(width: 10 * s, height: 4 * s)
                .offset(y: (1.5 + 3.5 * open) * s)
            if open > 0.02 {
                Capsule().fill(C.body.opacity(0.9)).frame(width: 7 * s, height: (1 + 3 * open) * s).offset(y: (1.6 + 1.6 * open) * s)
            }
            Capsule()
                .fill(LinearGradient(colors: [C.orangeLight, C.orange], startPoint: .top, endPoint: .bottom))
                .frame(width: 13 * s, height: 5.5 * s)
        }
        .shadow(color: .black.opacity(0.15), radius: 0.8 * s, y: 0.8 * s)
    }

    // MARK: Laptop

    /// A flipper with a light rim, so it reads against the body while typing.
    private func typingWing(_ s: CGFloat) -> some View {
        Capsule()
            .fill(LinearGradient(colors: [C.bodyLight, C.body], startPoint: .top, endPoint: .bottom))
            .overlay(Capsule().strokeBorder(C.bodyLight.opacity(0.9), lineWidth: 1.2 * s))
            .frame(width: 12 * s, height: 30 * s)
            .shadow(color: .black.opacity(0.25), radius: 1 * s, y: 1 * s)
    }

    /// Three short rays, like a key click.
    private func keyTick(_ s: CGFloat) -> some View {
        ZStack {
            ForEach([-40.0, 0, 40], id: \.self) { angle in
                Capsule().fill(C.scarf).frame(width: 2 * s, height: 5.5 * s)
                    .offset(y: -5.5 * s).rotationEffect(.degrees(angle))
            }
        }
    }

    /// The back of an open laptop lid, with a little snowflake where a logo would be.
    private func laptopView(_ s: CGFloat) -> some View {
        ZStack {
            // Base peeking out under the lid.
            RoundedRectangle(cornerRadius: 2 * s, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.78), Color(white: 0.6)], startPoint: .top, endPoint: .bottom))
                .frame(width: 74 * s, height: 4.5 * s)
                .offset(y: 13.5 * s)
            // Lid.
            RoundedRectangle(cornerRadius: 4 * s, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.9), Color(white: 0.74)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 4 * s, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.7), lineWidth: 0.6 * s))
                .frame(width: 66 * s, height: 28 * s)
                .shadow(color: .black.opacity(0.25), radius: 2 * s, y: 1.5 * s)
            Image(systemName: "snowflake")
                .font(.system(size: 8 * s, weight: .bold))
                .foregroundStyle(C.scarfShade)
        }
    }

    // MARK: Pocket and phone

    /// The phone as we see it: an iPhone-style back (Nevi is looking at the screen) with
    /// the square camera bump, and the Telegram logo where the Apple logo would be.
    private func phoneView(_ s: CGFloat) -> some View {
        let lens = Color(red: 0.07, green: 0.08, blue: 0.11)
        func lensView() -> some View {
            Circle().fill(lens)
                .frame(width: 2.3 * s)
                .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.35 * s))
                .overlay(Circle().fill(Color.white.opacity(0.35)).frame(width: 0.55 * s).offset(x: -0.4 * s, y: -0.4 * s))
        }
        return ZStack {
            // Screen light leaking around the phone, toward Nevi.
            RoundedRectangle(cornerRadius: 4 * s, style: .continuous)
                .fill(C.scarf.opacity(0.35 * Double(phone)))
                .frame(width: 16 * s, height: 29 * s)
                .blur(radius: 3 * s)
            // Body: frosted back glass inside a thin metal band.
            RoundedRectangle(cornerRadius: 2.8 * s, style: .continuous)
                .fill(Color(red: 0.55, green: 0.57, blue: 0.62))
                .frame(width: 12.6 * s, height: 25.4 * s)
            RoundedRectangle(cornerRadius: 2.4 * s, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.27, green: 0.30, blue: 0.38), Color(red: 0.17, green: 0.19, blue: 0.25)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 11.8 * s, height: 24.6 * s)
            // Camera bump: three lenses in a triangle and a flash.
            ZStack {
                RoundedRectangle(cornerRadius: 1.5 * s, style: .continuous)
                    .fill(Color(red: 0.32, green: 0.35, blue: 0.43))
                    .overlay(RoundedRectangle(cornerRadius: 1.5 * s, style: .continuous).stroke(Color.black.opacity(0.25), lineWidth: 0.3 * s))
                    .frame(width: 6.2 * s, height: 6.2 * s)
                lensView().offset(x: -1.35 * s, y: -1.35 * s)
                lensView().offset(x: -1.35 * s, y: 1.35 * s)
                lensView().offset(x: 1.35 * s, y: 0)
                Circle().fill(Color(red: 1, green: 0.95, blue: 0.82)).frame(width: 0.9 * s).offset(x: 1.5 * s, y: -1.9 * s)
            }
            .offset(x: -2.2 * s, y: -8.2 * s)
            // Telegram logo, centered like the Apple logo.
            ZStack {
                Circle().fill(C.tgBlue).frame(width: 4.6 * s)
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 2.5 * s, weight: .black))
                    .foregroundStyle(.white)
                    .offset(x: -0.15 * s, y: 0.1 * s)
            }
            .offset(y: 0.5 * s)
        }
        .shadow(color: .black.opacity(0.2), radius: 1 * s, y: 1 * s)
    }

    private func wing(_ s: CGFloat) -> some View {
        Capsule()
            .fill(LinearGradient(colors: [C.bodyLight, C.body], startPoint: .top, endPoint: .bottom))
            .frame(width: 12 * s, height: 32 * s)
    }

    private func foot(_ s: CGFloat) -> some View {
        Capsule()
            .fill(LinearGradient(colors: [C.orangeLight, C.orange], startPoint: .top, endPoint: .bottom))
            .frame(width: 18 * s, height: 7 * s)
            .shadow(color: .black.opacity(0.12), radius: 0.6 * s, y: 0.8 * s)
    }

    private func scarf(_ s: CGFloat) -> some View {
        ZStack {
            Capsule()
                .fill(LinearGradient(colors: [C.scarf, C.scarfShade], startPoint: .top, endPoint: .bottom))
                .frame(width: 54 * s, height: 8 * s)
            RoundedRectangle(cornerRadius: 3 * s, style: .continuous)
                .fill(LinearGradient(colors: [C.scarf, C.scarfShade], startPoint: .top, endPoint: .bottom))
                .frame(width: 8 * s, height: 18 * s)
                .rotationEffect(.degrees(-10))
                .offset(x: 16 * s, y: 9 * s)
        }
        .shadow(color: .black.opacity(0.12), radius: 1 * s, y: 1 * s)
    }
}

/// The phone's trip out of the back pocket: hidden behind the body (p = 0), peeking out
/// past the right side (p = 0.5), then around to the front, held over the belly (p = 1).
private struct PhonePath: ViewModifier {
    let p: CGFloat
    let s: CGFloat
    func body(content: Content) -> some View {
        let x: CGFloat, y: CGFloat, scale: CGFloat, angle: Double
        if p < 0.5 {
            let k = p / 0.5
            x = 14 + 26 * k; y = 22 - 16 * k; scale = 0.8; angle = Double(30 - 45 * k)
        } else {
            let k = (p - 0.5) / 0.5
            x = 40 - 37 * k; y = 6 - 2 * k - 8 * sin(k * .pi); scale = 0.8 + 0.2 * k; angle = Double(-15 + 10 * k)
        }
        return content
            .scaleEffect(scale)
            .rotationEffect(.degrees(angle))
            .offset(x: x * s, y: y * s)
    }
}

/// Right-flipper poses for the back-pocket move.
enum BackPocket {
    /// reach: 0…1 (tucks behind the back), phone: 0…1 (out, around, held in front).
    static func wing(reach: CGFloat, phone: CGFloat) -> (angle: Double, x: CGFloat, y: CGFloat, front: Bool) {
        if phone < 0.5 {
            let k = Double(phone / 0.5)
            // Behind the back (tip inward), then swinging out with the phone.
            let behind = 30.0 * Double(reach)
            let angle = -18 + behind - (behind + 50) * k
            return (angle, 31 - 8 * reach + 8 * CGFloat(k), 8, false)
        } else {
            let k = Double((phone - 0.5) / 0.5)
            // In front, curling under the phone to hold it from the bottom.
            return (-68 + 160 * k, 31 - 4 * CGFloat(k), 8 + 20 * CGFloat(k), true)
        }
    }
}

/// A small arc used for closed eyes.
private struct Arc: Shape {
    var flipped: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        if flipped {
            p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.midX, y: rect.minY - rect.height))
        } else {
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY + rect.height))
        }
        return p
    }
}

#Preview {
    HStack {
        Mascot().frame(width: 160)
        Mascot(mood: .listening).frame(width: 160)
        Mascot(mood: .sleeping).frame(width: 160)
        Mascot(mood: .happy).frame(width: 160)
    }
    .padding()
    .background(Color(red: 0.97, green: 0.96, blue: 0.94))
}
