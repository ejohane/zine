import CoreHaptics
import SwiftUI
import UIKit

/// The app's one source of haptics. Zine is meant to feel firmly physical: every tap, press,
/// open, toggle and selection lands a heavy impact at full intensity, so nothing in the app is a
/// faint tick. Call `ActionRowHaptics.play()` from an action, put `.strongTapHaptic()` on a view
/// whose tap the system owns (a NavigationLink, Menu or ShareLink), or use
/// `ZineHapticButtonStyle` for a plain-looking button that plays as the finger goes down.
enum ActionRowHaptics {
    /// The weight every haptic in the app uses.
    static let strong: UIImpactFeedbackGenerator.FeedbackStyle = .heavy

    static func play(style: UIImpactFeedbackGenerator.FeedbackStyle = strong) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred(intensity: 1)
    }

    /// Seconds from `celebrate()` to its big beat; the Complete button's pop lands on it.
    static let celebrationBeat: Double = 0.1

    /// Finishing an item: a quick swell into one big hit, then a scatter of fading sparks. The one
    /// haptic in the app that is more than a single impact.
    static func celebrate() { CelebrationHaptic.shared.play() }

    /// Wakes the haptic engine ahead of `celebrate()`.
    static func prepareCelebration() { CelebrationHaptic.shared.prepare() }
}

/// Plays the celebration through Core Haptics, off the main thread (starting the engine blocks).
/// Where that fails, the system's success haptic stands in.
private final class CelebrationHaptic: @unchecked Sendable {
    static let shared = CelebrationHaptic()

    private let queue = DispatchQueue(label: "app.zine.celebration-haptic", qos: .userInteractive)
    /// Touched only on `queue`.
    private var engine: CHHapticEngine?

    func prepare() {
        queue.async { [self] in _ = try? startedEngine() }
    }

    func play() {
        queue.async { [self] in
            do {
                let player = try startedEngine().makePlayer(with: Self.pattern())
                try player.start(atTime: CHHapticTimeImmediate)
            } catch {
                engine = nil
                DispatchQueue.main.async {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            }
        }
    }

    private func startedEngine() throws -> CHHapticEngine {
        let engine = try self.engine ?? CHHapticEngine()
        if self.engine == nil {
            // No sound of its own, so an episode or the reader's voice plays on.
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = true
            engine.resetHandler = { [weak self] in
                guard let self else { return }
                queue.async { self.engine = nil }
            }
            self.engine = engine
        }
        try engine.start()
        return engine
    }

    private static func pattern() throws -> CHHapticPattern {
        func event(
            _ type: CHHapticEvent.EventType, at time: Double, _ intensity: Float, _ sharpness: Float,
            duration: Double = 0
        ) -> CHHapticEvent {
            CHHapticEvent(
                eventType: type,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
                ],
                relativeTime: time, duration: duration)
        }
        let beat = ActionRowHaptics.celebrationBeat
        var events = [
            event(.hapticContinuous, at: 0, 0.6, 0.3, duration: beat),
            // Two at once, dull and sharp: the heaviest hit the phone gives.
            event(.hapticTransient, at: beat, 1, 0.2),
            event(.hapticTransient, at: beat, 1, 0.8),
            event(.hapticContinuous, at: beat, 0.8, 0.1, duration: 0.12),
        ]
        let sparks: [(Double, Float)] = [(0.2, 0.8), (0.28, 0.65), (0.35, 0.7), (0.45, 0.5), (0.53, 0.4), (0.66, 0.3)]
        events += sparks.map { event(.hapticTransient, at: beat + $0.0, $0.1, 1) }
        return try CHHapticPattern(events: events, parameters: [])
    }
}

/// Native ShareLink and Menu own their actions, so trigger feedback when pressed.
struct ActionRowHapticButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var enabled = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, pressed in
                guard pressed && enabled && isEnabled else { return }
                ActionRowHaptics.play()
            }
    }
}

/// A plain-looking button (a press dims the label a little) that plays the strong haptic as the
/// finger goes down. A disabled button gives none.
struct ZineHapticButtonStyle: ButtonStyle {
    var pressedOpacity: Double = 0.75

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .onChange(of: configuration.isPressed) { _, pressed in
                guard pressed && isEnabled else { return }
                ActionRowHaptics.play()
            }
    }
}

extension ButtonStyle where Self == ZineHapticButtonStyle {
    /// Plain-looking, with the strong haptic on press.
    static var zineHaptic: ZineHapticButtonStyle { ZineHapticButtonStyle() }
}

private struct ActionRowHapticModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    let style: UIImpactFeedbackGenerator.FeedbackStyle
    let enabled: Bool

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            TapGesture()
                .onEnded {
                    guard enabled && isEnabled else { return }
                    ActionRowHaptics.play(style: style)
                }
        )
    }
}

extension View {
    func actionRowHaptic(style: UIImpactFeedbackGenerator.FeedbackStyle = ActionRowHaptics.strong, enabled: Bool = true) -> some View {
        modifier(ActionRowHapticModifier(style: style, enabled: enabled))
    }

    /// Plays the strong haptic when the view is tapped, alongside whatever the tap already does.
    /// For controls whose action the system owns: NavigationLink, Menu, ShareLink, list rows.
    func strongTapHaptic(enabled: Bool = true) -> some View {
        actionRowHaptic(enabled: enabled)
    }

    /// Plays the strong haptic whenever `value` changes (a tab, filter, sort or toggle changing).
    func strongHaptic<V: Equatable>(on value: V) -> some View {
        sensoryFeedback(.impact(weight: .heavy, intensity: 1), trigger: value)
    }
}
