import SwiftUI
import UIKit

/// The bookmark page's button style: the plain look (a press dims the label a little) plus the
/// app's strong haptic as the finger goes down. A disabled button gives none.
struct NextBookmarkButtonStyle: ButtonStyle {
    var haptic: UIImpactFeedbackGenerator.FeedbackStyle = ActionRowHaptics.strong

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .onChange(of: configuration.isPressed) { _, pressed in
                guard pressed && isEnabled else { return }
                ActionRowHaptics.play(style: haptic)
            }
    }
}

extension ButtonStyle where Self == NextBookmarkButtonStyle {
    /// Plain-looking, with the strong haptic on press.
    static var nextBookmark: NextBookmarkButtonStyle { NextBookmarkButtonStyle() }
}
