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
        let rowY = window.safeAreaInsets.top + NextHomeLayout.tabsTop(safeAreaTop: window.safeAreaInsets.top)
            + NextHomeLayout.tabHeight / 2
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

    /// The real shell with new Home on, Settings opened by the gear's own action: Settings is
    /// pushed with its bar, title and Back. New Home's own stack inside the Home tab used to hide
    /// the shell's destinations, so the push showed a blank page with a warning sign.
    func testSettingsFromNewHomeHasItsBarTitleAndBack() async throws {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: NextHomePreference.key)
        defaults.set(true, forKey: NextHomePreference.key)
        defer { defaults.set(previous, forKey: NextHomePreference.key) }
        ScreenshotAppShellView.prepare()
        let (host, cleanup) = try await host(ScreenshotAppShellView())
        defer { cleanup() }
        let navigation = try XCTUnwrap(navigationControllers(in: host).first)
        XCTAssertTrue(navigation.isNavigationBarHidden, "New Home shows no bar of its own")

        let openSettings = try XCTUnwrap(AppShellFixtureDriver.openSettings)
        openSettings()
        try await Task.sleep(for: .milliseconds(1500))

        let shown = try XCTUnwrap(navigationControllers(in: host).first { $0.viewControllers.count == 2 })
        XCTAssertFalse(shown.isNavigationBarHidden, "Settings has a navigation bar")
        XCTAssertFalse(shown.navigationBar.isHidden)
        XCTAssertNotNil(shown.navigationBar.backItem, "Settings has a Back button")
        XCTAssertEqual(shown.navigationBar.topItem?.title, "Settings")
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
