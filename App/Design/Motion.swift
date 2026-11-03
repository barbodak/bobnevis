import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
//  Toy-like motion. All springs and playful effects live here so they can be
//  tuned (or toned down) in one place.
// ─────────────────────────────────────────────────────────────────────────────

enum Motion {
    /// Bouncy, toy-like spring (overshoots a little).
    static let boing = Animation.spring(response: 0.42, dampingFraction: 0.55)
    /// Very wobbly, for presses and pops.
    static let jelly = Animation.spring(response: 0.32, dampingFraction: 0.38)
    /// Calm spring for layout changes.
    static let settle = Animation.spring(response: 0.5, dampingFraction: 0.8)
}

/// The mascot, alive: breathes, blinks, sways; bounces to the voice when listening;
/// hops with a squash-and-stretch when happy.
struct LivelyMascot: View {
    var mood: Mascot.Mood = .idle
    /// Audio level 0…1 while listening (drives bounce and beak).
    var level: Float = 0
    /// Shows the belly pocket (with a Telegram phone inside).
    var pocket = false
    /// Takes the phone out and scrolls it; set back to false to put it away.
    var usingPhone = false
    @State private var hopStart: Date?
    @State private var phoneChange: (date: Date, out: Bool)?

    /// Take-out / put-away length.
    static let phoneDuration = 1.25

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let pose = Self.pose(t: t, mood: mood, level: Double(level), hopStart: hopStart)
            let ph = phonePose(now: context.date, t: t)
            Mascot(mood: mood, blink: pose.blink, beakOpen: pose.beak, wingFlap: pose.wing,
                   showsPocket: pocket, phone: ph.phone, reach: ph.reach, phoneScroll: ph.scroll, lookDown: ph.look)
                .scaleEffect(x: pose.scaleX, y: pose.scaleY, anchor: .bottom)
                .rotationEffect(.degrees(pose.tilt * (1 - Double(ph.phone) * 0.6) + Double(ph.phone) * 2.5), anchor: .bottom)
                .offset(y: pose.lift)
        }
        .onChange(of: mood) { _, new in
            if new == .happy { hopStart = Date() }
        }
        .onChange(of: usingPhone) { _, new in phoneChange = (Date(), new) }
        .onAppear {
            if mood == .happy { hopStart = Date() }
            // Arriving with the phone wanted: take it out right away.
            if usingPhone { phoneChange = (Date(), true) }
        }
    }

    /// Reach for the pocket, pull the phone up, then idle-scroll (and the reverse).
    private func phonePose(now: Date, t: Double) -> (phone: CGFloat, reach: CGFloat, scroll: CGFloat, look: CGFloat) {
        guard pocket else { return (0, 0, 0, 0) }
        var k: Double // 0 = in pocket, 1 = out and idle
        if let change = phoneChange {
            let dt = min(1, now.timeIntervalSince(change.date) / Self.phoneDuration)
            k = change.out ? dt : 1 - dt
        } else {
            k = usingPhone ? 1 : 0
        }
        func ease(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
        // 0…0.35: flipper reaches down to the pocket; 0.35…1: phone comes up with it.
        let reach = ease(min(1, k / 0.35))
        let phone = ease(max(0, (k - 0.35) / 0.65))
        // Idle: thumb-scrolls in little flicks with pauses.
        let flick = t * 0.45
        let scroll = floor(flick) + ease(min(1, (flick - floor(flick)) / 0.35))
        return (CGFloat(phone), CGFloat(reach), CGFloat(scroll * phone), CGFloat(phone * 0.7))
    }

    struct Pose {
        var scaleX = 1.0, scaleY = 1.0, tilt = 0.0, lift = 0.0, wing = 0.0, beak: CGFloat = 0
        var blink = false
    }

    static func pose(t: Double, mood: Mascot.Mood, level: Double, hopStart: Date?) -> Pose {
        var p = Pose()
        // Breathing.
        let breath = sin(t * 2.1) * 0.018
        p.scaleY = 1 + breath
        p.scaleX = 1 - breath * 0.6
        // Blink roughly every 3.7 s (a double blink now and then).
        let cycle = t.truncatingRemainder(dividingBy: 3.7)
        p.blink = cycle < 0.13 || (Int(t / 3.7) % 4 == 0 && cycle > 0.25 && cycle < 0.36)

        switch mood {
        case .idle:
            p.tilt = sin(t * 1.1) * 2.2
        case .sleeping:
            p.scaleY = 1 + sin(t * 1.2) * 0.03
            p.tilt = -4
        case .thinking:
            p.tilt = sin(t * 3.0) * 6
            p.wing = 6 + sin(t * 6) * 4
        case .listening:
            let l = min(1, level * 2.4)
            let bounce = abs(sin(t * 9)) * l
            p.lift = -bounce * 6
            p.scaleY = 1 + bounce * 0.06
            p.scaleX = 1 - bounce * 0.04
            p.beak = CGFloat(l * (0.5 + 0.5 * abs(sin(t * 13))))
            p.wing = l * 14 * abs(sin(t * 7))
            p.tilt = sin(t * 2) * 3
        case .happy:
            if let start = hopStart {
                let dt = Date().timeIntervalSince(start)
                if dt < 0.9 {
                    // Squash → stretch up → land squash → settle.
                    let jump = max(0, sin(min(1, dt / 0.55) * .pi))
                    p.lift = -jump * 16
                    let squash = dt < 0.12 ? sin(dt / 0.12 * .pi) * 0.12
                        : (dt > 0.55 && dt < 0.75 ? sin((dt - 0.55) / 0.2 * .pi) * 0.1 : 0)
                    p.scaleY = 1 - squash + jump * 0.08
                    p.scaleX = 1 + squash - jump * 0.05
                    p.wing = jump * 30
                }
            }
            p.tilt = sin(t * 1.6) * 3
        }
        return p
    }
}

/// Cards land like a toy dropped on a table: from slightly above, tilted, then bounce.
struct ToyDrop: ViewModifier {
    var active: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(active ? 0.9 : 1, anchor: .bottom)
            .rotationEffect(.degrees(active ? -2.5 : 0))
            .offset(y: active ? -28 : 0)
            .opacity(active ? 0 : 1)
    }
}

extension AnyTransition {
    static var toyDrop: AnyTransition {
        .asymmetric(insertion: .modifier(active: ToyDrop(active: true), identity: ToyDrop(active: false)),
                    removal: .scale(scale: 0.85).combined(with: .opacity))
    }
}

/// Pulsing rings around a recording button.
struct PulseRings: View {
    var color: Color
    var active: Bool

    var body: some View {
        TimelineView(.animation(paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0 ..< 2, id: \.self) { i in
                    let phase = (t * 0.8 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .stroke(color.opacity(active ? (1 - phase) * 0.5 : 0), lineWidth: 2)
                        .scaleEffect(1 + phase * 0.7)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Wiggle when `trigger` changes (e.g. a card was copied).
struct Wiggle: ViewModifier {
    var trigger: Int
    @State private var angle = 0.0
    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(angle))
            .onChange(of: trigger) { _, _ in
                withAnimation(.spring(response: 0.12, dampingFraction: 0.2)) { angle = 3 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    withAnimation(Motion.jelly) { angle = 0 }
                }
            }
    }
}

/// Gentle falling snow for empty, welcoming screens.
struct SnowFall: View {
    var count = 34
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                for i in 0 ..< count {
                    let seed = Double(i) * 12.9898
                    let r = 1.5 + (sin(seed) * 0.5 + 0.5) * 2.5
                    let speed = 12 + (cos(seed * 1.7) * 0.5 + 0.5) * 18
                    let x0 = (sin(seed * 3.1) * 0.5 + 0.5) * size.width
                    let y = (t * speed + seed * 40).truncatingRemainder(dividingBy: size.height + 20) - 10
                    let x = x0 + sin(t * 0.6 + seed) * 14
                    let rect = CGRect(x: x, y: y, width: r * 2, height: r * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(Theme.Palette.ice.opacity(0.55)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Transcription progress as "text being written": placeholder lines fill in reading order
/// (right-to-left for Persian) up to `fraction`, with a soft glowing head that sweeps along
/// the line currently being worked on. The fill eases toward new progress values.
struct TranscribingPlaceholder: View {
    var fraction: Double
    var lines = 5
    var rightToLeft = true
    @State private var shown: Double = 0

    private static let widths: [CGFloat] = [1, 0.94, 0.98, 0.9, 0.62, 0.96, 0.85, 0.7]

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            VStack(alignment: rightToLeft ? .trailing : .leading, spacing: 12) {
                ForEach(0 ..< lines, id: \.self) { i in
                    line(i, t: t)
                }
            }
            .frame(maxWidth: .infinity, alignment: rightToLeft ? .trailing : .leading)
            // Geometry here is explicit (rightToLeft flag), so don't let the window's RTL flip it again.
            .environment(\.layoutDirection, .leftToRight)
        }
        .onAppear { withAnimation(.easeOut(duration: 0.8)) { shown = fraction } }
        .onChange(of: fraction) { _, new in withAnimation(.spring(response: 1.1, dampingFraction: 0.9)) { shown = new } }
        .allowsHitTesting(false)
    }

    private func line(_ i: Int, t: Double) -> some View {
        let width = Self.widths[i % Self.widths.count]
        let position = shown * Double(lines)           // e.g. 2.4 → lines 0,1 full, line 2 at 40%
        let fill = min(1, max(0, position - Double(i)))
        let isCurrent = fill > 0 && fill < 1 || (i == Int(position) && fill == 0 && shown < 1)
        return GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: rightToLeft ? .trailing : .leading) {
                Capsule().fill(Theme.line.opacity(0.55))
                Capsule()
                    .fill(LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.accent.opacity(0.18)],
                                         startPoint: rightToLeft ? .trailing : .leading,
                                         endPoint: rightToLeft ? .leading : .trailing))
                    .frame(width: w * fill)
                if isCurrent {
                    // Eased back-and-forth glow around the writing head.
                    let wobble = (sin(t * 2.2) + 1) / 2
                    let eased = wobble * wobble * (3 - 2 * wobble)  // smoothstep
                    let head = w * max(fill, 0.04)
                    Capsule()
                        .fill(LinearGradient(colors: [.clear, Theme.accent.opacity(0.65), .clear],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: 70)
                        .offset(x: (rightToLeft ? -1 : 1) * (head - 35 - 18 + 36 * eased))
                        .blendMode(.plusLighter)
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 9)
        .frame(maxWidth: .infinity)
        .scaleEffect(x: width, anchor: rightToLeft ? .trailing : .leading)
    }
}

extension AnyTransition {
    /// Pops in from slightly small and low (toy-like), shrinks away when leaving.
    static var toyPop: AnyTransition {
        .asymmetric(insertion: .scale(scale: 0.85, anchor: .top).combined(with: .offset(y: 10)).combined(with: .opacity),
                    removal: .scale(scale: 0.9, anchor: .top).combined(with: .opacity))
    }
}
