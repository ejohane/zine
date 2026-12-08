#if DEBUG
import ClerkKit
import SwiftUI
import UIKit

/// `-screenshot-app-shell-fixture`: the real `AuthenticatedAppView` (its tab shell, both stacks,
/// new or old Home, the real Settings destination) on fixture APIs. No sign-in and no network:
/// the old API answers from an in-process stub, the new one from `NextHomeFixtureServer`, and
/// Clerk is configured against an unreachable `.invalid` host with its own keychain service, so
/// nothing in Settings (sign out included) can reach a real account or production.
///
/// Arguments, read by `AppShellFixtureDriver`:
/// - `-shell-next-home on|off`, `-shell-next-bookmark on|off`: the preview switches at launch.
/// - `-shell-stage <stage>`: how far to drive, then stay: `home`, `settings` (opened through the
///   same closure as the gear), `subpage` (then Appearance, or `-shell-subpage sources`),
///   `back` (Settings, then Back), `subpage-back` (sub-page, then Back twice), `toggle` (Settings,
///   then flip New Home), `toggle-back` (that, then Back),
///   `toggle-reopen` (that, then the gear again).
/// - `-shell-stage widget`: a Jump Back In widget tap instead (its bookmark on the shell's stack).
/// - `-shell-stage bookmark`: open card A (or `-shell-card <item id>`) and stay (`-shell-scroll
///   <points>|bottom` then scrolls the page down); `bookmark-abc`: open card A, Back, card B, Back, card C, Back, each Back popped
///   on the real navigation controller as the system back button does; `settings-twice`: the gear,
///   Back, the gear, Back, the same way. Each step logs both paths and every controller's depth.
/// - `-shell-vertical-fold`: push the bookmark page as an opened Duo does, on Home's own stack;
///   with `-shell-landscape`, Home also lays out around a fold down the middle of the screen.
///   `-shell-side-strip-fixture` adds a stand-in tab bar at the bottom of the trailing safe area,
///   so Settings shows where it goes on an opened Duo's side strip.
/// - `-shell-landscape`: turn the device first.
/// - `-shell-settings-bottom`: scroll Settings to its end, where the preview switches are.
/// - `-screenshot-light-mode` / `-screenshot-dark-mode`: the appearance, as for other fixtures.
struct ScreenshotAppShellView: View {
    static let isActive = ProcessInfo.processInfo.arguments.contains("-screenshot-app-shell-fixture")

    /// Before any view reads them, and before Clerk is touched.
    @MainActor
    static func prepare() {
        URLProtocol.registerClass(NextHomeFixtureServer.self)
        URLProtocol.registerClass(AppShellFixtureProtocol.self)
        let defaults = UserDefaults.standard
        if let value = AppShellFixtureDriver.value("-shell-next-home") {
            defaults.set(value == "on", forKey: NextHomePreference.key)
        }
        if let value = AppShellFixtureDriver.value("-shell-next-bookmark") {
            defaults.set(value == "on", forKey: NextBookmarkPreference.key)
        }
        // `clerk.fixture.invalid$`: a frontend API that cannot resolve. Telemetry off, and a
        // keychain service of its own so no stored session of the real app is read.
        Clerk.configure(
            publishableKey: "pk_test_Y2xlcmsuZml4dHVyZS5pbnZhbGlkJA==",
            options: .init(telemetryEnabled: false,
                           keychainConfig: .init(service: "app.zine.native.shell-fixture"))
        )
    }

    private static let configuration = AppConfiguration(
        apiBaseURL: URL(string: "https://app-shell-fixture.invalid")!,
        nextAPIBaseURL: URL(string: "https://next-home-fixture.invalid")!,
        nextAPILocalToken: "fixture",
        clerkPublishableKey: "", googleClientID: "", spotifyClientID: "", xClientID: ""
    )

    @State private var session: AuthenticatedAppSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AppShellFixtureProtocol.self]
        return AuthenticatedAppSession(
            baseURL: Self.configuration.apiBaseURL, userID: "app-shell-fixture", tokenProvider: { "fixture" },
            transport: URLSession(configuration: configuration),
            baseDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        )
    }()

    @State private var pendingWidgetURL: URL?

    var body: some View {
        AuthenticatedAppView(configuration: Self.configuration, userID: "app-shell-fixture",
                             userCreatedAt: .distantPast, userEmail: nil, initialSession: session,
                             pendingWidgetURL: $pendingWidgetURL)
            .environment(Clerk.shared)
            .task {
                // `-shell-stage widget`: a Jump Back In widget tap, pushed on the shell's stack.
                guard AppShellFixtureDriver.value("-shell-stage") == "widget" else { return }
                try? await Task.sleep(for: .seconds(2.5))
                NSLog("AppShellFixtureDriver: open widget bookmark")
                pendingWidgetURL = JumpBackInWidgetLink(
                    scope: JumpBackInWidgetScope(userID: "app-shell-fixture", apiBaseURL: Self.configuration.apiBaseURL),
                    bookmarkID: "fixture-widget").url
                try? await Task.sleep(for: .seconds(2))
                AppShellFixtureDriver.logBars("widget bookmark")
            }
    }
}

/// Steps the shell from launch arguments; does nothing outside the fixture.
enum AppShellFixtureDriver {
    @MainActor private static var started = false
    @MainActor private static var pathCounts: () -> (shell: Int, home: Int, library: Int) = { (-1, -1, -1) }
    /// The latest shell's Settings gear action, for in-app tests that host the shell.
    @MainActor private(set) static var openSettings: (() -> Void)?
    /// The latest shell's card action, as a tap on a new Home card calls it.
    @MainActor private(set) static var openBookmark: ((NextCardItem, NextCardSourceID) -> Void)?
    /// The latest shell's action for a Settings row (Appearance, Sources).
    @MainActor private(set) static var openSettingsPage: ((SettingsRoute) -> Void)?
    /// The latest shell's tab bar action by tab name (home, library, search, inbox), as a tap on
    /// the tab calls it, reselection included.
    @MainActor private(set) static var selectTab: ((String) -> Void)?
    /// Pushes the bookmark page as an opened Duo does, on new Home's own stack.
    @MainActor static var forcesVerticalFold = ProcessInfo.processInfo.arguments.contains("-shell-vertical-fold")

    /// The shell's path and new Home's, as the latest shell holds them.
    @MainActor static var paths: (shell: Int, home: Int, library: Int) { pathCounts() }

    static func value(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }

    @MainActor
    static func run(openSettings: @escaping () -> Void, openSettingsPage: ((SettingsRoute) -> Void)?,
                    openBookmark: @escaping (NextCardItem, NextCardSourceID) -> Void, back: () -> Void,
                    pathCounts: @escaping () -> (shell: Int, home: Int, library: Int),
                    selectTab: ((String) -> Void)? = nil) async {
        self.openSettings = openSettings
        self.selectTab = selectTab
        self.openBookmark = openBookmark
        self.openSettingsPage = openSettingsPage
        self.pathCounts = pathCounts
        guard ScreenshotAppShellView.isActive, !started else { return }
        started = true
        let stage = value("-shell-stage") ?? "home"
        func pause(_ seconds: Double = 1.5) async { try? await Task.sleep(for: .seconds(seconds)) }
        await pause(2.5)
        if ProcessInfo.processInfo.arguments.contains("-shell-landscape") {
            // Side safe areas and a wider page, the nearest a shell-driven iPhone gets to an opened Duo.
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?
                .requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { error in
                    NSLog("AppShellFixtureDriver: rotation failed: \(error)")
                }
            await pause()
        }
        logBars("home")
        guard stage != "home", stage != "widget" else { return }
        if stage == "bookmark" {
            // `-shell-card <id>`: that card instead of A (a fixture item id, e.g. perf-article-3).
            let opened = value("-shell-card").map(card) ?? card("A")
            openBookmark(opened, NextCardSourceID(placement: .row, itemID: opened.id))
            await pause(2)
            logBars("opened \(opened.id)")
            if let offset = value("-shell-scroll"), let scroll = tallestScrollView() {
                // `-shell-scroll <points>|bottom`: down the page, for what is below the fold.
                let top = -scroll.adjustedContentInset.top
                let bottom = max(top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
                let y = offset == "bottom" ? bottom : min(bottom, top + (Double(offset) ?? 0))
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
                NSLog("AppShellFixtureDriver: scrolled to \(y) of \(bottom)")
            }
            return
        }
        if stage == "bookmark-abc" || stage == "settings-twice" {
            for round in ["A", "B", "C"].prefix(stage == "bookmark-abc" ? 3 : 2) {
                if stage == "bookmark-abc" {
                    openBookmark(card(round), NextCardSourceID(placement: .row, itemID: card(round).id))
                } else {
                    openSettings()
                }
                await pause(2)
                logBars("opened \(round)")
                NSLog("AppShellFixtureDriver: back from \(round): popped=\(popTopmost())")
                await pause(2)
                logBars("back from \(round)")
            }
            return
        }
        NSLog("AppShellFixtureDriver: open settings")
        openSettings()
        await pause()
        logBars("settings")
        switch stage {
        case "subpage", "subpage-back":
            openSettingsPage?(value("-shell-subpage") == "sources" ? .sources : .appearance)
            await pause()
            logBars("subpage")
            if stage == "subpage-back" {
                back(); await pause()
                logBars("subpage back")
                back(); await pause()
                logBars("home after back")
            }
        case "back":
            back(); await pause()
            logBars("home after back")
        case "toggle", "toggle-back", "toggle-reopen":
            let key = NextHomePreference.key
            UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
            await pause()
            logBars("settings after toggle")
            if stage == "toggle-back" {
                back(); await pause()
                logBars("home after toggle and back")
            } else if stage == "toggle-reopen" {
                openSettings(); await pause()
                logBars("settings reopened after toggle")
            }
        default:
            break
        }
        if ProcessInfo.processInfo.arguments.contains("-shell-settings-bottom"), let scroll = tallestScrollView() {
            let bottom = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
            scroll.setContentOffset(CGPoint(x: 0, y: max(bottom, -scroll.adjustedContentInset.top)), animated: false)
        }
    }

    /// Each navigation controller's bar: hidden or not, its frame, the top item's title and whether
    /// it has a back item.
    @MainActor
    static func logBars(_ label: String) {
        let paths = pathCounts()
        NSLog("AppShellFixtureDriver: \(label): shell path count=\(paths.shell) home path count=\(paths.home) library path count=\(paths.library) depths=\(navigationDepths())")
        for navigation in navigationControllers() {
            let bar = navigation.navigationBar
            NSLog("AppShellFixtureDriver: \(label): nav depth=\(navigation.viewControllers.count) hidden=\(navigation.isNavigationBarHidden) barHidden=\(bar.isHidden) frame=\(bar.frame) title=\(bar.topItem?.title ?? "nil") back=\(bar.backItem != nil)")
        }
    }

    /// Fixture cards A, B and C: open saves `NextHomeFixtureServer` serves.
    static func card(_ name: String) -> NextCardItem {
        let ids = NextPerfFixture.isActive
            ? ["A": "perf-video-1", "B": "perf-podcast_episode-2", "C": "perf-article-0"]
            : ["A": "article-0", "B": "video-1", "C": "podcast_episode-2"]
        let id = ids[name] ?? name
        let kind: NextCardKind = id.hasPrefix("video") ? .video : id.hasPrefix("podcast") ? .podcast : .article
        return NextCardItem(id: id, kind: kind, url: URL(string: "https://example.com/\(id)")!,
                            title: id, creator: .init(name: "Fixture"))
    }

    /// Every navigation controller in the app's windows, outermost first, with its depth.
    @MainActor
    static func navigationDepths() -> [Int] {
        navigationControllers().map(\.viewControllers.count)
    }

    /// Back as the system back button does it: the innermost controller showing a pushed page pops.
    @MainActor
    @discardableResult
    static func popTopmost() -> Bool {
        guard let navigation = navigationControllers().last(where: { $0.viewControllers.count > 1 }) else {
            return false
        }
        NextPerf.backTapped()
        navigation.popViewController(animated: true)
        return true
    }

    @MainActor
    static func navigationControllers() -> [UINavigationController] {
        let roots = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).compactMap(\.rootViewController)
        func walk(_ controller: UIViewController) -> [UINavigationController] {
            ((controller as? UINavigationController).map { [$0] } ?? [])
                + controller.children.flatMap(walk)
        }
        return roots.flatMap(walk)
    }

    @MainActor
    private static func tallestScrollView() -> UIScrollView? {
        var queue: [UIView] = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var best: UIScrollView?
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let scroll = view as? UIScrollView, !scroll.isHidden, scroll.window != nil,
               scroll.contentSize.height > scroll.bounds.height,
               scroll.contentSize.width <= scroll.bounds.width + 1,
               scroll.contentSize.height > (best?.contentSize.height ?? 0) {
                best = scroll
            }
            queue.append(contentsOf: view.subviews)
        }
        return best
    }
}

/// The old API's answers: an empty Home, Inbox, Library and sources.
private final class AppShellFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "app-shell-fixture.invalid"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url!.path
        let data: Data
        if path == "/api/v1/home" {
            data = try! JSONEncoder().encode(HomeResponse(
                recentBookmarks: [], jumpBackIn: [],
                byContentType: HomeContentTypeSections(videos: [], podcasts: [], articles: []),
                customCollections: [], sectionOrder: [], requestId: nil, traceId: nil))
        } else if path.hasPrefix("/api/v1/bookmarks/") {
            let bookmark = Bookmark(
                id: "fixture-widget", itemId: "fixture-widget-item", title: "A bookmark from the widget",
                thumbnailUrl: nil, canonicalUrl: URL(string: "https://app-shell-fixture.invalid/widget")!,
                contentType: .article, provider: .web, creator: "Fixture", creatorImageUrl: nil,
                creatorId: nil, publisher: nil, summary: "Opened from the Jump Back In widget.", duration: nil,
                publishedAt: nil, wordCount: nil, readingTimeMinutes: 4, state: "BOOKMARKED",
                ingestedAt: "2026-12-01T10:00:00Z", bookmarkedAt: "2026-12-01T10:00:00Z",
                lastOpenedAt: nil, progress: nil, isFinished: false, finishedAt: nil, tags: [])
            struct Response: Encodable { let item: Bookmark }
            data = try! JSONEncoder().encode(Response(item: bookmark))
        } else if path == "/api/v1/tags" {
            data = Data(#"{"tags":[]}"#.utf8)
        } else {
            data = Data(#"{"items":[],"nextCursor":null}"#.utf8)
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200,
                                                            httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
#endif
