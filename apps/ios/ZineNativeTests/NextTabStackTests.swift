import SwiftUI
import UIKit
import XCTest
@testable import ZineNative

/// The real shell with new Home, new Library and the new bookmark page on, driven through the
/// real SwiftUI links (activated as VoiceOver does) and the tab bar's own action. Each Back pops
/// the navigation controller showing the page, as the system back button does. After any mix of
/// tabs and pages, Back removes exactly the page it shows and never uncovers a page closed before.
@MainActor
final class NextTabStackTests: XCTestCase {
    private var restore: [() -> Void] = []
    private var host: UIViewController!
    private var window: UIWindow!
    private var cleanup: (() -> Void)?

    override func setUp() async throws {
        let defaults = UserDefaults.standard
        for key in [NextHomePreference.key, NextBookmarkPreference.key] {
            let previous = defaults.object(forKey: key)
            defaults.set(true, forKey: key)
            restore.append { defaults.set(previous, forKey: key) }
        }
        // The production-sized fixture account: "More from" lists, creators and a full Library.
        let wasActive = NextPerfFixture.isActive
        NextPerfFixture.isActive = true
        restore.append { NextPerfFixture.isActive = wasActive }
        ScreenshotAppShellView.prepare()
        Self.enableAccessibility()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousKeyWindow = scene.keyWindow
        let host = UIHostingController(rootView: ScreenshotAppShellView())
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.host = host
        self.window = window
        cleanup = {
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        }
        try await Task.sleep(for: .milliseconds(2500))
    }

    override func tearDown() async throws {
        cleanup?()
        cleanup = nil
        host = nil
        window = nil
        restore.forEach { $0() }
        restore = []
    }

    /// Erik's report: the Library tab shown once (nothing opened there), then Home: card A, Back,
    /// card C, Back must land on Home, not on A.
    func testVisitingLibraryThenHomeCardsBackToHome() async throws {
        try await select("library")
        try await select("home")
        try await openCardsAndGoBack(["A", "C", "B"])
    }

    /// A page opened in Library, Home chosen with it still open, cards opened and closed there,
    /// then Library again: its page is still the one shown, and Back from it shows Library.
    func testLibraryPageKeptWhileHomeCardsOpenAndClose() async throws {
        try await select("library")
        let title = try await tapLibraryRow(0)
        try await select("home")
        try await openCardsAndGoBack(["A", "C"])
        try await select("library")
        XCTAssertEqual(heading(), title, "Library still shows its page")
        try await back()
        XCTAssertEqual(heading(), "Library")
        assertStacksAtRoot("Library after Back")
        try await select("home")
        try await openCardsAndGoBack(["B"])
    }

    /// Library rows one after another, each closed with Back, then Home's cards.
    func testLibraryRowsThenHomeCards() async throws {
        try await select("library")
        for index in 0..<3 {
            _ = try await tapLibraryRow(index)
            try await back()
            XCTAssertEqual(heading(), "Library", "row \(index)")
            assertStacksAtRoot("Library after row \(index)")
        }
        try await select("home")
        try await openCardsAndGoBack(["A", "C"])
    }

    /// Card A, a "More from" row (the page's own link), Back twice, then card C and Back: one level
    /// each, then Home. Repeated, with the Library tab visited between rounds.
    func testMoreFromThenOtherCardsReturnHome() async throws {
        for round in 1...2 {
            try await openCard("A")
            try await tapMoreFromRow()
            XCTAssertEqual(visibleDepth(), 3, "round \(round): the sibling over A")
            try await back()
            XCTAssertEqual(visibleDepth(), 2, "round \(round): Back shows A")
            try await back()
            assertHome("round \(round): after A")
            try await openCardsAndGoBack(["C"])
            try await select("library")
            try await select("home")
        }
    }

    /// Card A, its creator line (the page's own link to the creator page), Back twice, card C.
    func testCreatorFromBookmarkThenOtherCardReturnsHome() async throws {
        try await select("library")
        try await select("home")
        try await openCard("A")
        let creator = try XCTUnwrap(elements().first { ($0.value(forKey: "accessibilityIdentifier") as? String) == "next-bookmark-creator" }
            ?? elements().first { $0.accessibilityLabel == "Veritasium" && $0.accessibilityTraits.contains(.button) })
        XCTAssertTrue(creator.accessibilityActivate())
        try await Task.sleep(for: .milliseconds(2500))
        XCTAssertEqual(visibleDepth(), 3, "the creator page over A")
        try await back()
        try await back()
        assertHome("after the creator page and A")
        try await openCardsAndGoBack(["C"])
    }

    /// Erik, 8 Dec 2026: on an opened Duo, Back from a card left Settings in the filter row. A page
    /// on a tab's own stack hides the tab bar, and Back lays Home out before the bar returns; the
    /// reader takes a hidden bar as "hold where it was", not as no bar, and reads it again after.
    func testTabBarReaderHoldsWhileAPageHidesTheBar() async throws {
        XCTAssertTrue(isShown(NextHomeTabBarReader.Probe.tabBar(in: window)), "Home shows the tab bar")
        try await openCard("A")
        XCTAssertEqual(NextHomeTabBarReader.Probe.tabBar(in: window), .hidden, "the page hides the bar")
        try await back()
        XCTAssertTrue(isShown(NextHomeTabBarReader.Probe.tabBar(in: window)), "Back shows the bar again")
    }

    private func isShown(_ reading: NextHomeTabBarReader.Probe.Reading) -> Bool {
        if case .shown(let frame) = reading { return !frame.isEmpty }
        return false
    }

    // MARK: Steps

    private func openCardsAndGoBack(_ names: [String], file: StaticString = #filePath, line: UInt = #line) async throws {
        for name in names {
            try await openCard(name)
            XCTAssertEqual(AppShellFixtureDriver.paths.home, 1, "\(name) alone on Home's path", file: file, line: line)
            XCTAssertEqual(visibleDepth(), 2, "\(name) is the only page shown over Home", file: file, line: line)
            try await back()
            assertHome("after Back from \(name)", file: file, line: line)
        }
    }

    private func openCard(_ name: String) async throws {
        let card = AppShellFixtureDriver.card(name)
        try XCTUnwrap(AppShellFixtureDriver.openBookmark)(card, NextCardSourceID(placement: .row, itemID: card.id))
        try await Task.sleep(for: .milliseconds(2500))
    }

    private func select(_ tab: String) async throws {
        try XCTUnwrap(AppShellFixtureDriver.selectTab)(tab)
        try await Task.sleep(for: .milliseconds(2000))
    }

    /// The Library page's Recently saved rows: a button whose label starts with a title, then the
    /// creator. Returns the page's heading once open.
    private func tapLibraryRow(_ index: Int) async throws -> String? {
        var rows: [NSObject] = []
        // Library's lists arrive from the fixture a moment after the tab first shows.
        for _ in 0..<25 {
            rows = elements().filter {
                $0.accessibilityTraits.contains(.button) && !($0.accessibilityLabel ?? "").hasPrefix("More for ")
                    && ($0.accessibilityLabel ?? "").contains(" teaches us, part ")
            }
            if rows.count > index { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertGreaterThan(rows.count, index, "Library rows")
        guard rows.count > index else { return nil }
        let label = rows[index].accessibilityLabel ?? "?"
        XCTAssertTrue(rows[index].accessibilityActivate(), label)
        try await Task.sleep(for: .milliseconds(2500))
        XCTAssertEqual(visibleDepth(), 2, "the row's page over Library: \(label), now \(heading() ?? "-") \(depths())")
        return heading()
    }

    private func tapMoreFromRow() async throws {
        let all = elements()
        let header = try XCTUnwrap(all.firstIndex { ($0.accessibilityLabel ?? "").hasPrefix("More from") }, "More from")
        let row = try XCTUnwrap(all[(header + 1)...].first { $0.accessibilityTraits.contains(.button) })
        XCTAssertTrue(row.accessibilityActivate())
        try await Task.sleep(for: .milliseconds(2500))
    }

    /// Back as the system back button does it: the controller showing the page pops it.
    private func back() async throws {
        let navigation = try XCTUnwrap(visibleNavigationControllers().last { $0.viewControllers.count > 1 },
                                       "a page to go back from")
        navigation.popViewController(animated: true)
        try await Task.sleep(for: .milliseconds(1500))
    }

    // MARK: Checks

    private func assertHome(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let paths = AppShellFixtureDriver.paths
        XCTAssertEqual(paths.home, 0, "\(label): Home's path \(paths)", file: file, line: line)
        XCTAssertEqual(paths.shell, 0, "\(label): shell path \(paths)", file: file, line: line)
        assertStacksAtRoot(label, file: file, line: line)
        XCTAssertEqual(heading(), "Just saved", "\(label): Home shows", file: file, line: line)
    }

    private func assertStacksAtRoot(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(visibleDepth(), 1, "\(label): shown stack at its root \(depths())", file: file, line: line)
    }

    private func heading() -> String? {
        elements().first { $0.accessibilityTraits.contains(.header) }?.accessibilityLabel
    }

    private func visibleDepth() -> Int {
        visibleNavigationControllers().map(\.viewControllers.count).max() ?? 0
    }

    private func depths() -> [Int] {
        AppShellFixtureDriver.navigationControllers().map(\.viewControllers.count)
    }

    /// The stacks on screen: a tab not shown has its controller's view out of the window.
    private func visibleNavigationControllers() -> [UINavigationController] {
        func walk(_ controller: UIViewController) -> [UINavigationController] {
            ((controller as? UINavigationController).map { [$0] } ?? []) + controller.children.flatMap(walk)
        }
        return walk(host).filter { $0.viewIfLoaded?.window != nil && !$0.view.isHidden }
    }

    private func elements() -> [NSObject] {
        Self.accessibilityElements(in: window)
    }

    /// SwiftUI builds its accessibility tree only while accessibility is on; turn it on as
    /// in-process UI test tools do.
    static func enableAccessibility() {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW) else { return }
        for name in ["_AXSApplicationAccessibilitySetEnabled", "_AXSSetAutomationEnabled"] {
            if let symbol = dlsym(handle, name) {
                typealias Setter = @convention(c) (Bool) -> Void
                unsafeBitCast(symbol, to: Setter.self)(true)
            }
        }
    }

    /// Every accessibility element on screen, in reading order.
    static func accessibilityElements(in root: NSObject) -> [NSObject] {
        var out: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if let view = object as? UIView, view.isHidden || (view.window == nil && !(view is UIWindow)) { return }
            if object.isAccessibilityElement { out.append(object) }
            if let elements = object.accessibilityElements as? [NSObject] {
                elements.forEach { visit($0, depth: depth + 1) }
            } else {
                let count = object.accessibilityElementCount()
                if count != NSNotFound, count > 0 {
                    for index in 0..<count {
                        if let element = object.accessibilityElement(at: index) as? NSObject {
                            visit(element, depth: depth + 1)
                        }
                    }
                }
            }
            if let view = object as? UIView { view.subviews.forEach { visit($0, depth: depth + 1) } }
        }
        visit(root, depth: 0)
        return out
    }
}
