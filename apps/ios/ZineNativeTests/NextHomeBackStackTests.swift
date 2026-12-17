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

    // MARK: The tab bar comes back with Home

    /// A phone: each card's page covers the tab bar, and Back brings it back.
    func testTabBarReturnsAfterBackFromEachCard() async throws {
        try await openCardsAndCheckTabBar()
    }

    /// An opened Duo: the page sits beside the tab bar, which is there again after Back.
    func testTabBarReturnsAfterBackFromEachCardOnOpenedDuo() async throws {
        AppShellFixtureDriver.forcesVerticalFold = true
        try await openCardsAndCheckTabBar()
    }

    /// A tap on Home's tab while a page is open empties Home's stack, and the bar is there.
    func testTabBarReturnsWhenHomeTabEmptiesTheStack() async throws {
        let (host, cleanup) = try await host(ScreenshotAppShellView())
        defer { cleanup() }
        let card = AppShellFixtureDriver.card("A")
        try XCTUnwrap(AppShellFixtureDriver.openBookmark)(card, NextCardSourceID(placement: .row, itemID: card.id))
        try await Task.sleep(for: .milliseconds(2000))
        try XCTUnwrap(AppShellFixtureDriver.selectTab)("home")
        try await Task.sleep(for: .milliseconds(2500))
        assertHome(host, "after the Home tab")
        try assertTabBarShown(host, "after the Home tab")
    }

    /// Settings, a sub-page, then Back twice: the bar is there on Home.
    func testTabBarReturnsAfterSettingsAndSubPage() async throws {
        let (host, cleanup) = try await host(ScreenshotAppShellView())
        defer { cleanup() }
        try XCTUnwrap(AppShellFixtureDriver.openSettings)()
        try await Task.sleep(for: .milliseconds(1500))
        try assertTabBarHidden(host, "on Settings")
        try XCTUnwrap(AppShellFixtureDriver.openSettingsPage)(.appearance)
        try await Task.sleep(for: .milliseconds(1500))
        try assertTabBarHidden(host, "on Appearance")
        try await back(host)
        try assertTabBarHidden(host, "back on Settings")
        try await back(host)
        try await Task.sleep(for: .milliseconds(1000))
        assertHome(host, "after Settings")
        try assertTabBarShown(host, "after Settings")
    }

    /// A bar left hidden over Home (as a swipe back let go of half way could leave it) shows again
    /// the next time Home comes on screen.
    func testHiddenTabBarIsRestoredWhenHomeReturns() async throws {
        let (host, cleanup) = try await host(ScreenshotAppShellView())
        defer { cleanup() }
        let tabs = try XCTUnwrap(tabBarController(in: host))
        tabs.setTabBarHidden(true, animated: false)
        let select = try XCTUnwrap(AppShellFixtureDriver.selectTab)
        select("library")
        try await Task.sleep(for: .milliseconds(1000))
        select("home")
        try await Task.sleep(for: .milliseconds(2500))
        try assertTabBarShown(host, "after Library, then Home")
        // And a page opened after that still covers it.
        let card = AppShellFixtureDriver.card("A")
        try XCTUnwrap(AppShellFixtureDriver.openBookmark)(card, NextCardSourceID(placement: .row, itemID: card.id))
        try await Task.sleep(for: .milliseconds(2000))
        try assertTabBarHidden(host, "on a page opened after the bar came back")
        try await back(host)
        try await Task.sleep(for: .milliseconds(1000))
        try assertTabBarShown(host, "after Back from that page")
    }

    /// Pages opened from Library and People cover the tab bar too, and Back brings it back.
    func testPagesFromOtherTabsCoverTheTabBar() async throws {
        let (host, cleanup) = try await host(ScreenshotAppShellView())
        defer { cleanup() }
        let select = try XCTUnwrap(AppShellFixtureDriver.selectTab)
        for tab in ["library", "people"] {
            select(tab)
            try await Task.sleep(for: .milliseconds(1500))
            try assertTabBarShown(host, "on \(tab)")
            try XCTUnwrap(AppShellFixtureDriver.openSettings)()
            try await Task.sleep(for: .milliseconds(1500))
            try assertTabBarHidden(host, "on Settings from \(tab)")
            try await back(host)
            try await Task.sleep(for: .milliseconds(1000))
            try assertTabBarShown(host, "back on \(tab)")
        }
    }

    private func openCardsAndCheckTabBar() async throws {
        let (host, cleanup) = try await host(ScreenshotAppShellView())
        defer { cleanup() }
        try assertTabBarShown(host, "at launch")
        let open = try XCTUnwrap(AppShellFixtureDriver.openBookmark)
        for name in ["A", "B", "C"] {
            let card = AppShellFixtureDriver.card(name)
            open(card, NextCardSourceID(placement: .row, itemID: card.id))
            try await Task.sleep(for: .milliseconds(2000))
            if !AppShellFixtureDriver.forcesVerticalFold {
                // A phone: the page covers the tab bar.
                try assertTabBarHidden(host, "on \(name)'s page")
            }
            try await back(host)
            try await Task.sleep(for: .milliseconds(1000))
            assertHome(host, "after Back from \(name)")
            try assertTabBarShown(host, "after Back from \(name)")
        }
    }

    private func assertTabBarShown(_ host: UIViewController, _ label: String,
                                   file: StaticString = #filePath, line: UInt = #line) throws {
        let tabs = try XCTUnwrap(tabBarController(in: host), "\(label): a tab bar controller", file: file, line: line)
        XCTAssertFalse(tabs.isTabBarHidden, "\(label): isTabBarHidden", file: file, line: line)
        XCTAssertFalse(tabs.tabBar.isHidden, "\(label): tabBar.isHidden", file: file, line: line)
    }

    private func assertTabBarHidden(_ host: UIViewController, _ label: String,
                                    file: StaticString = #filePath, line: UInt = #line) throws {
        let tabs = try XCTUnwrap(tabBarController(in: host), "\(label): a tab bar controller", file: file, line: line)
        XCTAssertTrue(tabs.isTabBarHidden || tabs.tabBar.isHidden || tabs.tabBar.window == nil,
                      "\(label): the tab bar should be hidden", file: file, line: line)
    }

    private func tabBarController(in controller: UIViewController) -> UITabBarController? {
        if let tabs = controller as? UITabBarController { return tabs }
        for child in controller.children {
            if let tabs = tabBarController(in: child) { return tabs }
        }
        return controller.presentedViewController.flatMap { tabBarController(in: $0) }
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
