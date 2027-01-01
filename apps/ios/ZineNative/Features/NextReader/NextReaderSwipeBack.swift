import SwiftUI

/// Swipe back for the full-screen reader (Erik, 31 Dec 2026). The reader is a cover, not a page on
/// a navigation stack, so it has no swipe of its own: a sideways drag from anywhere on the page
/// moves the reader with the finger, showing the screen it was opened from underneath, and letting
/// go past the middle (or with a flick) closes it.
struct NextReaderSwipeBack: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Kept here rather than in the reader, so a drag does not lay the article out again.
    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 1
    /// Off the screen and closing: a second swipe must not bring it back.
    @State private var isLeaving = false

    func body(content: Content) -> some View {
        content
            .background {
                // Under the page's left edge while it moves, so it reads as lying on top.
                Rectangle().fill(.black)
                    .shadow(color: .black.opacity(0.35), radius: 14)
                    .opacity(offset > 0 ? 1 : 0)
                    .ignoresSafeArea()
            }
            // Drawn moved but laid out in place: the reader reads the safe area to decide where its
            // controls go, and that must not change halfway through a swipe.
            .modifier(Slide(x: offset).ignoredByLayout())
            .background {
                Color.black
                    .opacity(offset > 0 ? 0.3 * (1 - min(1, offset / width)) : 0)
                    .ignoresSafeArea()
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing
            } action: { width = max(1, $0) }
            .gesture(NextReaderBackPan(isEnabled: !isLeaving, onChanged: dragged, onEnded: ended))
            // The screen underneath stays drawn only behind a clear cover.
            .presentationBackground(.clear)
    }

    private func dragged(_ x: CGFloat) { offset = max(0, x) }

    private func ended(_ x: CGFloat, _ velocity: CGFloat) {
        guard Self.closes(x: x, velocity: velocity, width: width) else {
            withAnimation(reduceMotion ? nil : .snappy) { offset = 0 }
            return
        }
        isLeaving = true
        withAnimation(.easeOut(duration: reduceMotion ? 0.1 : 0.22)) {
            offset = width
        } completion: {
            // Already off the screen, so the cover goes without its own slide down.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { dismiss() }
        }
    }

    /// Whether letting go here goes back: past the middle, or on its way there with a flick. A
    /// flick to the left takes it back even from past the middle.
    static func closes(x: CGFloat, velocity: CGFloat, width: CGFloat) -> Bool {
        x > 0 && x + velocity * 0.25 > width / 2
    }

    private struct Slide: GeometryEffect {
        var x: CGFloat

        var animatableData: CGFloat {
            get { x }
            set { x = newValue }
        }

        func effectValue(size: CGSize) -> ProjectionTransform {
            ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
        }
    }
}

/// A pan that only starts when the finger moves right, more sideways than up or down. The article
/// waits for that before it scrolls, so one drag never does both.
private struct NextReaderBackPan: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let onChanged: (CGFloat) -> Void
    let onEnded: (CGFloat, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        // Measured in the window, which stays put while the page moves.
        let x = recognizer.translation(in: recognizer.view?.window).x
        switch recognizer.state {
        case .began, .changed: onChanged(x)
        case .ended: onEnded(x, recognizer.velocity(in: recognizer.view?.window).x)
        case .cancelled, .failed: onEnded(0, 0)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            let velocity = pan.velocity(in: view)
            guard velocity.x > 0, velocity.x > abs(velocity.y) * 1.4 else { return false }
            // A wide code block scrolled along goes back to its start first.
            var touched = view.hitTest(pan.location(in: view), with: nil)
            while let current = touched, current !== view {
                if let scroll = current as? UIScrollView,
                   scroll.contentSize.width > scroll.bounds.width + 1,
                   scroll.contentOffset.x > 1 - scroll.adjustedContentInset.left {
                    return false
                }
                touched = current.superview
            }
            return true
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
