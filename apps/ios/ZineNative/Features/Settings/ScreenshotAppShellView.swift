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
    @MainActor private static var pathCount: () -> Int = { -1 }
    /// The latest shell's Settings gear action, for in-app tests that host the shell.
    @MainActor private(set) static var openSettings: (() -> Void)?

    static func value(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }

    @MainActor
    static func run(openSettings: @escaping () -> Void, openSettingsPage: ((SettingsRoute) -> Void)?, back: () -> Void,
                    pathCount: @escaping () -> Int) async {
        self.openSettings = openSettings
        guard ScreenshotAppShellView.isActive, !started else { return }
        started = true
        self.pathCount = pathCount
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
        NSLog("AppShellFixtureDriver: \(label): shell path count=\(pathCount())")
        for navigation in navigationControllers() {
            let bar = navigation.navigationBar
            NSLog("AppShellFixtureDriver: \(label): nav depth=\(navigation.viewControllers.count) hidden=\(navigation.isNavigationBarHidden) barHidden=\(bar.isHidden) frame=\(bar.frame) title=\(bar.topItem?.title ?? "nil") back=\(bar.backItem != nil)")
        }
    }

    @MainActor
    private static func navigationControllers() -> [UINavigationController] {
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
