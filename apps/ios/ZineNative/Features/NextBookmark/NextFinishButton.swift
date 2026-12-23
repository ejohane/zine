import SwiftUI

/// The bookmark page's Complete button. Open, it is a hollow ring with a thin tick; done, a solid
/// green disc with a heavy one, so the two never read alike (Erik, 23 Dec 2026). Finishing an item
/// is celebrated: the disc springs in, a ring and a spray of sparks fly out from behind it, and
/// `ActionRowHaptics.celebrate()` plays in time. Only the tap that finishes celebrates: undoing
/// it, or an item that arrives already finished, does not. With Reduce Motion the colour changes
/// and the haptic plays, and nothing flies.
struct NextFinishButton: View {
    let finished: Bool
    let palette: NextBookmarkPalette
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Counts celebrations: each one replays the pop and draws its own spray.
    @State private var celebrations = 0
    /// When the spray on screen began; nil while there is none, so nothing ticks at rest.
    @State private var sprayStart: Date?

    private static let size: CGFloat = 47

    var body: some View {
        Button {
            if finished {
                sprayStart = nil
            } else {
                ActionRowHaptics.celebrate()
                if !reduceMotion {
                    celebrations += 1
                    sprayStart = .now
                }
            }
            action()
        } label: {
            disc
        }
        .buttonStyle(NextFinishButtonStyle(finished: finished))
        .background {
            if let sprayStart {
                NextFinishSpray(start: sprayStart, seed: UInt64(celebrations))
                    .frame(width: NextFinishSpray.side, height: NextFinishSpray.side)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityAddTraits(finished ? .isSelected : [])
        .accessibilityRemoveTraits(finished ? [] : .isSelected)
        .task(id: celebrations) {
            guard sprayStart != nil else { return }
            try? await Task.sleep(for: .seconds(NextFinishSpray.duration))
            if !Task.isCancelled { sprayStart = nil }
        }
    }

    private var disc: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 18, weight: finished ? .heavy : .medium))
            .foregroundStyle(finished ? ZineNextTokens.Colors.onDone : palette.ink)
            .frame(width: Self.size, height: Self.size)
            .background {
                ZStack {
                    // The page's ink, not its outline: the outline is lost over bright artwork.
                    Circle().fill(palette.bubble)
                        .overlay { Circle().strokeBorder(palette.ink.opacity(0.8), lineWidth: 1.75) }
                        .opacity(finished ? 0 : 1)
                    Circle().fill(ZineNextTokens.Colors.done)
                        .scaleEffect(finished || reduceMotion ? 1 : 0.2)
                        .opacity(finished ? 1 : 0)
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.32, dampingFraction: 0.6), value: finished)
            .keyframeAnimator(initialValue: Pop(), trigger: celebrations) { view, pop in
                view.scaleEffect(pop.scale).rotationEffect(.degrees(pop.tilt))
            } keyframes: { _ in
                // Wind up, spring out on the haptic's big beat, settle.
                KeyframeTrack(\.scale) {
                    CubicKeyframe(0.8, duration: ActionRowHaptics.celebrationBeat)
                    SpringKeyframe(1.34, duration: 0.16, spring: .snappy)
                    SpringKeyframe(1, duration: 0.5, spring: .bouncy)
                }
                KeyframeTrack(\.tilt) {
                    CubicKeyframe(-14, duration: ActionRowHaptics.celebrationBeat)
                    SpringKeyframe(10, duration: 0.16, spring: .snappy)
                    SpringKeyframe(0, duration: 0.5, spring: .bouncy)
                }
            }
            .contentShape(.circle)
    }

    private struct Pop {
        var scale: CGFloat = 1
        var tilt: Double = 0
    }
}

/// The page's press look and haptic, and the celebration's engine woken while the finger is still
/// down, so its first beat is not late.
private struct NextFinishButtonStyle: ButtonStyle {
    let finished: Bool

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .onChange(of: configuration.isPressed) { _, pressed in
                guard pressed && isEnabled else { return }
                ActionRowHaptics.play()
                if !finished { ActionRowHaptics.prepareCelebration() }
            }
    }
}

/// One spray: a ring that widens and thins, and sparks (four-pointed stars and dots) that shoot
/// out, slow, sink a little and twinkle away. All of it is worked out from the time since `start`.
private struct NextFinishSpray: View {
    let start: Date
    let sparks: [Spark]

    static let side: CGFloat = 260
    static let duration: Double = 1.5

    init(start: Date, seed: UInt64) {
        self.start = start
        sparks = Spark.spray(seed: seed)
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSince(start) - ActionRowHaptics.celebrationBeat
                guard time > 0 else { return }
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                drawRing(at: time, centre: centre, in: context)
                for spark in sparks { draw(spark, at: time, centre: centre, in: context) }
            }
        }
    }

    private func drawRing(at time: Double, centre: CGPoint, in context: GraphicsContext) {
        let share = time / 0.5
        guard share < 1 else { return }
        let radius = 22 + 44 * Self.easeOut(share)
        let ring = Path(ellipseIn: CGRect(
            x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        context.stroke(
            ring, with: .color(ZineNextTokens.Colors.done.opacity(0.8 * (1 - share))), lineWidth: 6 * (1 - share))
    }

    private func draw(_ spark: Spark, at time: Double, centre: CGPoint, in context: GraphicsContext) {
        let share = (time - spark.delay) / spark.life
        guard share > 0, share < 1 else { return }
        let reach = 16 + spark.distance * Self.easeOut(share)
        let fade = share < 0.55 ? 1 : (1 - share) / 0.45
        let twinkle = 0.78 + 0.22 * sin(share * 22 + spark.angle * 5)
        let radius = spark.radius * min(1, share * 8) * (1 - 0.5 * share) * twinkle
        var spot = context
        spot.opacity = fade
        spot.translateBy(
            x: centre.x + cos(spark.angle) * reach,
            y: centre.y + sin(spark.angle) * reach + 30 * share * share)
        spot.rotate(by: .radians(spark.spin * share))
        spot.fill(spark.isStar ? Self.star(radius) : Self.dot(radius * 0.45), with: .color(spark.colour))
    }

    private static func easeOut(_ share: Double) -> Double { 1 - pow(1 - share, 3) }

    private static func dot(_ radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
    }

    /// A sparkle: four points with sides curved in to the middle.
    private static func star(_ radius: Double) -> Path {
        Path { path in
            let pinch = radius * 0.14
            path.move(to: CGPoint(x: 0, y: -radius))
            path.addQuadCurve(to: CGPoint(x: radius, y: 0), control: CGPoint(x: pinch, y: -pinch))
            path.addQuadCurve(to: CGPoint(x: 0, y: radius), control: CGPoint(x: pinch, y: pinch))
            path.addQuadCurve(to: CGPoint(x: -radius, y: 0), control: CGPoint(x: -pinch, y: pinch))
            path.addQuadCurve(to: CGPoint(x: 0, y: -radius), control: CGPoint(x: -pinch, y: -pinch))
            path.closeSubpath()
        }
    }

    struct Spark {
        let angle: Double
        let distance: Double
        let radius: Double
        let delay: Double
        let life: Double
        let spin: Double
        let isStar: Bool
        let colour: Color

        /// Evenly spread round the button and then nudged, so no side is left bare.
        static func spray(seed: UInt64, count: Int = 26) -> [Spark] {
            var random = SplitMix(state: seed)
            let colours = [ZineNextTokens.Colors.done, ZineNextTokens.Colors.spark, ZineNextTokens.Colors.done, ZineNextTokens.Colors.accent]
            return (0..<count).map { index in
                let isStar = index % 3 != 2
                return Spark(
                    angle: (Double(index) + .random(in: -0.35...0.35, using: &random)) / Double(count) * 2 * .pi,
                    distance: .random(in: 34...100, using: &random),
                    radius: .random(in: isStar ? 6...13 : 4...8, using: &random),
                    delay: .random(in: 0...0.08, using: &random),
                    life: .random(in: 0.65...1.2, using: &random),
                    spin: .random(in: -2.4...2.4, using: &random),
                    isStar: isStar,
                    colour: colours[index % colours.count])
            }
        }
    }

    /// Seeded, so a spray keeps its sparks when the page redraws under it.
    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }
}
