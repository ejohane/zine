import SwiftUI
import UIKit
import XCTest
@testable import ZineNative

/// New Home draws its own top row, so the tab shell's navigation bar must be hidden over it, with
/// nothing (not even an empty bar) above the filter pills.
@MainActor
final class NextHomeChromeTests: XCTestCase {
    /// The shell as the app builds it, with fixture cards: every navigation bar is hidden and a
    /// touch on the filter row reaches the row, not a bar.
    func testNothingCoversTheFilterRow() async throws {
        let (host, cleanup) = try await host(ScreenshotNextHomeShell())
        defer { cleanup() }
        let navigations = navigationControllers(in: host)
        // SwiftUI may back the shell's stack and Home's own with one controller; every one there is
        // must hide its bar.
        XCTAssertFalse(navigations.isEmpty)
        for navigation in navigations {
            XCTAssertTrue(navigation.isNavigationBarHidden, "\(navigation) shows a bar over New Home")
        }
        let window = try XCTUnwrap(host.view.window)
        let rowY = window.safeAreaInsets.top + NextHomeLayout.tabsTop + NextHomeLayout.tabHeight / 2
        for x in stride(from: CGFloat(30), to: window.bounds.width - 20, by: 40) {
            let hit = try XCTUnwrap(window.hitTest(CGPoint(x: x, y: rowY), with: nil), "x \(x)")
            var view: UIView? = hit
            while let current = view {
                XCTAssertFalse(current is UINavigationBar, "A navigation bar takes touches at x \(x)")
                view = current.superview
            }
        }
    }

    /// Why the root chrome takes the bar's visibility as a parameter: with two conflicting
    /// `toolbarVisibility` modifiers the outer one wins, so the result depends on their order.
    func testConflictingBarVisibilityFollowsModifierOrder() async throws {
        let (outerHidden, cleanupA) = try await host(OrderHarness(hiddenOutside: true))
        XCTAssertTrue(try XCTUnwrap(navigationControllers(in: outerHidden).first).isNavigationBarHidden)
        cleanupA()
        let (innerHidden, cleanupB) = try await host(OrderHarness(hiddenOutside: false))
        XCTAssertFalse(try XCTUnwrap(navigationControllers(in: innerHidden).first).isNavigationBarHidden)
        cleanupB()
    }

    private func host<V: View>(_ view: V) async throws -> (UIViewController, () -> Void) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousKeyWindow = scene.keyWindow
        let host = UIHostingController(rootView: view)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(1200))
        return (host, {
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        })
    }

    private func navigationControllers(in controller: UIViewController) -> [UINavigationController] {
        let own = (controller as? UINavigationController).map { [$0] } ?? []
        return own + controller.children.flatMap { navigationControllers(in: $0) }
    }
}

private struct OrderHarness: View {
    let hiddenOutside: Bool

    var body: some View {
        NavigationStack {
            TabView {
                Tab("Home", systemImage: "house") { Color.orange }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(Bars(hiddenOutside: hiddenOutside))
        }
    }

    private struct Bars: ViewModifier {
        let hiddenOutside: Bool

        func body(content: Content) -> some View {
            if hiddenOutside {
                content.toolbarVisibility(.visible, for: .navigationBar)
                    .toolbarVisibility(.hidden, for: .navigationBar)
            } else {
                content.toolbarVisibility(.hidden, for: .navigationBar)
                    .toolbarVisibility(.visible, for: .navigationBar)
            }
        }
    }
}
