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
