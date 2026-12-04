import SwiftUI
import UIKit
import XCTest
@testable import ZineNative

/// The real shell with new Home and the new bookmark page on. A page opened from Home and closed
/// with Back, as the system back button pops it, must leave nothing behind: opening the next card
/// and going Back once returns to Home, never to a page visited before.
@MainActor
final class NextHomeBackStackTests: XCTestCase {
    private var restore: [() -> Void] = []

    override func setUp() async throws {
        let defaults = UserDefaults.standard
        for key in [NextHomePreference.key, NextBookmarkPreference.key] {
            let previous = defaults.object(forKey: key)
            defaults.set(true, forKey: key)
            restore.append { defaults.set(previous, forKey: key) }
        }
        ScreenshotAppShellView.prepare()
    }

    override func tearDown() async throws {
        AppShellFixtureDriver.forcesVerticalFold = false
        restore.forEach { $0() }
        restore = []
    }

    /// A phone: the page zooms out of the card, full screen over the tab bar.
    func testBackFromEachCardReturnsHome() async throws {
        try await openAndGoBackThreeTimes()
    }

    /// An opened Duo: the page is pushed inside the Home tab, beside the tab bar.
    func testBackFromEachCardReturnsHomeOnOpenedDuo() async throws {
        AppShellFixtureDriver.forcesVerticalFold = true
        try await openAndGoBackThreeTimes()
    }

    /// Settings from new Home's gear, twice, each closed with Back.
    func testSettingsFromNewHomeTwiceReturnsHome() async throws {
        let (host, cleanup) = try await host(ScreenshotAppShellView())
        defer { cleanup() }
        let openSettings = try XCTUnwrap(AppShellFixtureDriver.openSettings)
        for round in 1...2 {
            openSettings()
            try await Task.sleep(for: .milliseconds(1500))
            XCTAssertEqual(depths(host).max(), 2, "round \(round): Settings is pushed once")
            XCTAssertEqual(topTitle(host), "Settings", "round \(round)")
            try await back(host)
            assertHome(host, "after Settings round \(round)")
        }
    }

    /// Settings, then Appearance, then Back twice: one level each, then Home.
    func testSettingsSubPageBackReturnsOneLevelThenHome() async throws {
        let (host, cleanup) = try await host(ScreenshotAppShellView())
        defer { cleanup() }
        try XCTUnwrap(AppShellFixtureDriver.openSettings)()
        try await Task.sleep(for: .milliseconds(1500))
        try XCTUnwrap(AppShellFixtureDriver.openSettingsPage)(.appearance)
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(depths(host).max(), 3)
        try await back(host)
        XCTAssertEqual(depths(host).max(), 2)
        XCTAssertEqual(topTitle(host), "Settings")
        try await back(host)
        assertHome(host, "after the sub-page and Settings")
        try XCTUnwrap(AppShellFixtureDriver.openSettings)()
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(depths(host).max(), 2, "Settings reopens alone")
        try await back(host)
        assertHome(host, "after reopening Settings")
    }

    /// A "More from" row pushes one bookmark page on another outside any path (a view-destination
    /// `NavigationLink`); Back returns one level, then Home with both paths empty. The push here is
    /// the controller's own, standing in for the link's: the fixture serves no siblings to tap.
    func testMoreFromPushReturnsOneLevelThenHome() async throws {
        let (host, cleanup) = try await host(ScreenshotAppShellView())
        defer { cleanup() }
        let open = try XCTUnwrap(AppShellFixtureDriver.openBookmark)
        let card = AppShellFixtureDriver.card("A")
        open(card, NextCardSourceID(placement: .row, itemID: card.id))
        try await Task.sleep(for: .milliseconds(2000))
        let navigation = try XCTUnwrap(navigationControllers(in: host).last { $0.viewControllers.count == 2 })
        // The rows' `NavigationLink { NextBookmarkView(…) }`, as a tap pushes it.
        let sibling = UIHostingController(rootView: Color.clear)
        navigation.pushViewController(sibling, animated: true)
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(depths(host).max(), 3)
        try await back(host)
        XCTAssertEqual(depths(host).max(), 2, "Back from the sibling shows the first page")
        try await back(host)
        assertHome(host, "after the first page")
    }

    private func openAndGoBackThreeTimes() async throws {
        let (host, cleanup) = try await host(ScreenshotAppShellView())
        defer { cleanup() }
        assertHome(host, "at launch")
        let open = try XCTUnwrap(AppShellFixtureDriver.openBookmark)
        for name in ["A", "B", "C"] {
            let card = AppShellFixtureDriver.card(name)
            open(card, NextCardSourceID(placement: .row, itemID: card.id))
            try await Task.sleep(for: .milliseconds(2000))
            let paths = AppShellFixtureDriver.paths
            XCTAssertEqual(paths.shell + paths.home, 1, "\(name) is the only page in the paths: \(paths)")
            XCTAssertEqual(depths(host).max(), 2, "\(name) is pushed on Home alone: \(depths(host))")
            try await back(host)
            assertHome(host, "after Back from \(name)")
        }
    }

    /// Back as the system back button does it: the controller showing the page pops it.
    private func back(_ host: UIViewController) async throws {
        let navigation = try XCTUnwrap(navigationControllers(in: host).last { $0.viewControllers.count > 1 },
                                       "a page to go back from")
        navigation.popViewController(animated: true)
        try await Task.sleep(for: .milliseconds(1500))
    }

    private func assertHome(_ host: UIViewController, _ label: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        let paths = AppShellFixtureDriver.paths
        XCTAssertEqual(paths.shell, 0, "\(label): shell path", file: file, line: line)
        XCTAssertEqual(paths.home, 0, "\(label): Home's path", file: file, line: line)
        XCTAssertEqual(depths(host).filter { $0 != 1 }, [], "\(label): every stack at its root \(depths(host))",
                       file: file, line: line)
    }

    private func depths(_ host: UIViewController) -> [Int] {
        navigationControllers(in: host).map(\.viewControllers.count)
    }

    private func topTitle(_ host: UIViewController) -> String? {
        navigationControllers(in: host).last { $0.viewControllers.count > 1 }?.navigationBar.topItem?.title
    }

    private func host<V: View>(_ view: V) async throws -> (UIViewController, () -> Void) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousKeyWindow = scene.keyWindow
        let host = UIHostingController(rootView: view)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(1500))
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
