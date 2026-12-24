#if DEBUG
import SwiftUI
import UIKit

/// `-screenshot-next-home-fixture`: new Home inside the same shell as the app (a navigation stack
/// around the tab view, Home's own stack inside its tab, both bars hidden the way `AppRootView`
/// hides them), reading fixture cards from an in-process stub of the new API. No network, no
/// sign-in. A card opens the real bookmark page on the fixture API, pushed where `AppRootView`
/// pushes it: on the outer stack over the tab view (a phone, a folded Duo), or with
/// `-next-home-duo-path` on Home's own stack (an opened Duo). Optional self-driving arguments, read
/// by `NextHomeDebugDriver`: `-next-home-select <filter>` taps a pill through the same code path as
/// a finger, `-next-home-swipe <pages>` drags the pager by that many pages (fractions stop
/// part-way), and `-next-home-open-then-back` scrolls the selected page down, opens a card, goes
/// back after a while and logs Home's state before and after (`-next-home-scroll <points>` sets how
/// far down; `-next-home-landscape` turns the device first, for side safe areas);
/// `-next-home-rest-scroll <points>` scrolls the shown page down that far and stays, so cards sit
/// under the floating pills.
/// `-next-home-fixture-no-edition` serves Home without an edition (see `NextHomeFixtureServer.home`).
struct ScreenshotNextHomeShell: View {
    @State private var tab = 0
    @State private var path = NavigationPath()
    @State private var homePath = NavigationPath()
    @Namespace private var transition
    private let pushesOnHomeStack = ProcessInfo.processInfo.arguments.contains("-next-home-duo-path")

    var body: some View {
        NavigationStack(path: $path) {
            TabView(selection: $tab) {
                Tab("Home", systemImage: "house", value: 0) {
                    NavigationStack(path: $homePath) {
                        NextHomeView(client: NextHomeFixtureServer.client, transition: transition,
                                     openBookmark: open, openSettings: {})
                            .toolbarVisibility(.hidden, for: .navigationBar)
                            .navigationDestination(for: NextBookmarkRoute.self) { page($0) }
                    }
                }
                Tab("Library", systemImage: "books.vertical", value: 1) {
                    Text("Library")
                }
                Tab("Inbox", systemImage: "tray", value: 2) {
                    Text("Inbox")
                }
            }
            .zineTabShellChrome()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .zineRootNavigationChrome(compactTitle: nil, collapseProgress: 0, barVisibility: .hidden)
            .navigationDestination(for: NextBookmarkRoute.self) { page($0) }
        }
        .task {
            // `-next-bookmark-open <item id>`: opens that item's bookmark page at launch, for
            // screenshots (`-next-bookmark-scroll <points>` then scrolls it).
            guard let id = NextHomeDebugDriver.argument("-next-bookmark-open") else { return }
            try? await Task.sleep(for: .seconds(1))
            let route = NextBookmarkRoute(id: id)
            if pushesOnHomeStack { homePath.append(route) } else { path.append(route) }
        }
    }

    private func open(_ item: NextCardItem, from source: NextCardSourceID) {
        NextPerf.bookmarkOpened(item.id, preloaded: item.seed != nil)
        let route = NextBookmarkRoute(card: item, sourceID: source)
        if pushesOnHomeStack {
            homePath.append(route)
        } else {
            path.append(route)
        }
    }

    private func page(_ route: NextBookmarkRoute) -> some View {
        NextBookmarkView(
            itemID: route.id, item: route.item, isPreview: route.isPreview, client: NextHomeFixtureServer.client)
            .navigationTransition(.zoom(sourceID: route.sourceID, in: transition))
            .zinePushedDestinationChrome()
            .task {
                // `-next-home-open-then-back`: Back, as the system button does it, after a while.
                guard NextHomeDebugDriver.opensThenGoesBack else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                NSLog("NextHomeDebugDriver: back")
                NextPerf.backTapped()
                if pushesOnHomeStack { homePath.removeLast() } else { path.removeLast() }
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    NextHomeDebugDriver.logState("after back")
                }
            }
    }
}

/// Serves `/v1/home`, `/v1/items` (open saves, by type; books only when asked for by type) and the
/// inbox from fixtures.
final class NextHomeFixtureServer: URLProtocol, @unchecked Sendable {
    static let client: NextAPIClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NextHomeFixtureServer.self]
        return NextAPIClient(
            baseURL: URL(string: "https://next-home-fixture.invalid")!, tokenProvider: { "fixture" },
            session: URLSession(configuration: configuration))
    }()

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "next-home-fixture.invalid"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// Whether the app's image pipeline should load through this stub: in the fixtures, whose
    /// pictures (`-next-perf-fixture`) live on the fixture host.
    static let servesImages = ProcessInfo.processInfo.arguments.contains("-screenshot-next-home-fixture")
        || ProcessInfo.processInfo.arguments.contains("-screenshot-app-shell-fixture")

    override func startLoading() {
        if let answer = NextPerfFixture.answer(request) {
            // `-next-perf-fixture`: the production-sized account, with the chosen latencies.
            let response = HTTPURLResponse(
                url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": answer.contentType, "Content-Length": String(answer.body.count)])!
            let delay = (answer.isImage ? NextPerfFixture.imageLatency : NextPerfFixture.apiLatency) / 1000
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: answer.body)
                client?.urlProtocolDidFinishLoading(self)
            }
            return
        }
        let url = request.url!
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in query.first { $0.name == name }?.value }
        let creator = { (item: Fixture) in value("creator").map { $0 == item.creator } ?? true }
        let body: String
        if url.path == "/v1/home" {
            body = Self.home
        } else if url.path.hasPrefix("/v1/items/") {
            // The bookmark page's item; its extra materials are not served.
            let id = String(url.path.dropFirst("/v1/items/".count))
            let all = Self.saves + Self.inbox
            body = Self.book(id) ?? all.firstIndex { $0.id == id }.map { Self.json(all[$0], index: $0) } ?? "{}"
        } else if value("type") == "book" {
            body = Self.books(completed: value("completed") != "false")
        } else if value("completed") == "true" {
            body = Self.page([])
        } else if value("status") == "received" {
            body = Self.page(Self.inbox.filter(creator))
        } else {
            let types = value("type")?.split(separator: ",").map(String.init)
            body = Self.page(Self.saves.filter { (types == nil || types!.contains($0.type)) && creator($0) })
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        // A little latency, as a real answer has (`-next-fixture-latency-ms`, 300 by default).
        DispatchQueue.global().asyncAfter(deadline: .now() + NextPerfFixture.apiLatency / 1000) { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    /// The Books page's saves: the Library fixture's books, whose covers that fixture draws.
    private static func books(completed: Bool) -> String {
        let books = NextLibraryFixtureBooks.items.filter { completed || $0.progress.completedAt == nil }
        return #"{"items":["# + books.compactMap(encoded).joined(separator: ",") + #"],"nextCursor":null}"#
    }

    private static func book(_ id: String) -> String? {
        NextLibraryFixtureBooks.items.first { $0.id == id }.flatMap(encoded)
    }

    private static func encoded(_ item: NextItem) -> String? {
        (try? JSONEncoder().encode(item)).map { String(decoding: $0, as: UTF8.self) }
    }

    private struct Fixture {
        var id: String
        var type: String
        var title: String
        var creator: String
        var status = "saved"
        var summary: String? = nil
    }

    private static let saves: [Fixture] = {
        let kinds: [(String, String, [String])] = [
            ("article", "The Atlantic", ["How cities learned to love the night bus", "The quiet return of the paper map",
                                         "What a lighthouse keeper knows about attention", "Inside the seed vault",
                                         "Why the best bridges look unfinished", "A short history of the footnote",
                                         "The economics of a corner shop"]),
            ("video", "Veritasium", ["The bizarre physics of a falling cat", "Why trains are so hard to stop",
                                     "I built a clock that runs on sand", "How glaciers actually move",
                                     "The world's flattest object", "What happens inside a jet engine",
                                     "A river that flows both ways"]),
            ("podcast_episode", "Hardcore History", ["The fall of the bronze age", "Kings of the steppe",
                                                    "Siege engines, part one", "The long winter",
                                                    "Merchants of the silk road", "A map of the old world",
                                                    "The last legion"]),
            ("post", "Ada", ["Shipped the new pager today. It finally tracks the finger.",
                             "Reminder that the best interface is the one that gets out of the way.",
                             "Folded phones make every layout question twice as interesting.",
                             "Coffee, then code, then more coffee.",
                             "A swipe should never wait for the network.",
                             "Small haptics, big difference.",
                             "Writing tests for scroll offsets is oddly satisfying."]),
        ]
        var out: [Fixture] = []
        for index in 0..<7 {
            for (type, creator, titles) in kinds {
                out.append(Fixture(id: "\(type)-\(index)", type: type, title: titles[index], creator: creator))
            }
        }
        return out
    }()

    /// Titles from one line to far more than a tile shows, some with a description and some
    /// without, so the rail shows every tile is one height with its text in the same places.
    private static let inbox: [Fixture] = [
        ("Short", "A description long enough to run on past a single line of the tile, and further still."),
        ("Why the biggest companies in the world keep getting bigger, and what regulators, founders "
            + "and everyone else should do about it before it is too late", "The full conversation, with questions."),
        ("Waiting in the inbox, number 3", nil),
        ("A title that takes exactly two lines here", "One line of summary."),
        ("Waiting in the inbox, number 5", "Another description that is far too long to fit on one line."),
        ("Waiting in the inbox, number 6", nil),
    ].enumerated().map { index, entry in
        Fixture(id: "inbox-\(index)", type: index % 2 == 0 ? "article" : "video", title: entry.0,
                creator: index == 1 ? "Sharp Tech with Ben Thompson" : "Newsletter", status: "received",
                summary: entry.1)
    }

    /// Old saves never started, resurfaced by Home's `missed` section.
    private static let missed: [Fixture] = [
        ("article", "The New Yorker", "The case for slow mornings"),
        ("video", "Kurzgesagt", "What if the moon disappeared?"),
        ("podcast_episode", "99% Invisible", "The accidental history of the stop sign"),
        ("article", "Aeon", "On keeping a commonplace book"),
        ("video", "Tom Scott", "The bridge that was built backwards"),
        ("article", "Wired", "The last typewriter repair shop"),
    ].enumerated().map { index, entry in
        Fixture(id: "missed-\(index)", type: entry.0, title: entry.2, creator: entry.1)
    }

    /// `/v1/home` with a published edition, in the API's order: Recently opened, Just saved, three
    /// collections (3, 4 and 7 cards, one with a long title) and The ones that got away. Every card
    /// but the missed ones is also an open save, so the page's "Everything else" shows only what
    /// the sections left. `-next-home-fixture-no-edition` serves only the missed section, the
    /// arrangement Home falls back to without an edition.
    private static var home: String {
        let missedSection = section("missed", kind: "missed", title: "The ones that got away",
                                    cards: cards(missed, savedAt: "2026-03-01T09:00:00Z"))
        if ProcessInfo.processInfo.arguments.contains("-next-home-fixture-no-edition") {
            return #"{"sections":["# + missedSection + "]}"
        }
        // A card as its open save is written, so the section and the saves list agree.
        func pick(_ ids: [String], progress: [String: String] = [:]) -> [String] {
            ids.compactMap { id in saves.firstIndex { $0.id == id } }.map { index in
                cards([saves[index]], offset: index, progress: progress[saves[index].id])[0]
            }
        }
        let sections = [
            section("resume", kind: "resume", title: "Recently opened", cards: pick(
                ["video-0", "article-1"],
                progress: ["video-0": #"{"position":300,"unit":"seconds","completedAt":null}"#,
                           "article-1": #"{"position":0.4,"unit":"fraction","completedAt":null}"#])),
            section("recent", kind: "recent", title: "Just saved",
                    cards: pick(["article-6", "video-6", "podcast_episode-6", "post-6", "article-5"])),
            section("hed_fixture-article-0", kind: "collection", title: "Slow reads for a quiet weekend",
                    cards: pick(["article-0", "article-2", "article-3"])),
            section("hed_fixture-video-1", kind: "collection",
                    title: "How things move: trains, glaciers, falling cats and the engines that keep the world turning",
                    cards: pick(["video-1", "video-2", "podcast_episode-0", "podcast_episode-1"])),
            section("hed_fixture-video-3", kind: "collection", title: "History, close up",
                    cards: pick(["video-3", "video-4", "post-0", "post-1", "article-4",
                                 "podcast_episode-2", "podcast_episode-3"])),
            missedSection,
        ]
        return #"{"editionId":"hed_fixture","sections":["# + sections.joined(separator: ",") + "]}"
    }

    private static func section(_ id: String, kind: String, title: String, cards: [String]) -> String {
        #"{"id":"\#(id)","kind":"\#(kind)","title":"\#(title)","cards":["# + cards.joined(separator: ",") + "]}"
    }

    private static func page(_ items: [Fixture]) -> String {
        #"{"items":["# + cards(items).joined(separator: ",") + #"],"nextCursor":null}"#
    }

    /// Items as `/v1/items` writes them; Home's cards read the same fields.
    private static func cards(
        _ items: [Fixture], savedAt: String? = nil, offset: Int = 0, progress: String? = nil
    ) -> [String] {
        items.enumerated().map { position, item in
            let index = position + offset
            let savedAt = savedAt ?? "2026-12-0\(1 + index % 3)T09:00:00Z"
            let progress = progress ?? #"{"position":null,"unit":null,"completedAt":null}"#
            let url = item.type == "post"
                ? "https://x.com/ada/status/\(1000 + index)" : "https://example.com/\(item.id)"
            let minutes = item.type == "article" ? #","readMinutes":\#(6 + index % 9)"# : #","durationSeconds":\#(600 + index * 137)"#
            let summary = item.summary.map { #","summary":"\#($0)""# } ?? ""
            return """
            {"id":"\(item.id)","status":"\(item.status)","archived":false,"savedAt":"\(savedAt)",\
            "progress":\(progress),\
            "content":{"url":"\(url)","type":"\(item.type)","title":"\(item.title)","creator":"\(item.creator)",\
            "preview":"\(item.title)"\(minutes)\(summary)}}
            """
        }
    }

    private static func json(_ item: Fixture, index: Int) -> String {
        let url = item.type == "post"
            ? "https://x.com/ada/status/\(1000 + index)" : "https://example.com/\(item.id)"
        let minutes = item.type == "article" ? #","readMinutes":\#(6 + index % 9)"# : #","durationSeconds":\#(600 + index * 137)"#
        return """
        {"id":"\(item.id)","status":"\(item.status)","archived":false,"savedAt":"2026-12-0\(1 + index % 3)T09:00:00Z",\
        "progress":{"position":null,"unit":null,"completedAt":null},\
        "content":{"url":"\(url)","type":"\(item.type)","title":"\(item.title)","creator":"\(item.creator)",\
        "preview":"\(item.title)"\(minutes)}}
        """
    }
}

/// Drives new Home from launch arguments in Debug builds, so a shell-only Simulator run can check
/// a tap and a swipe without UI automation. Does nothing without its arguments.
enum NextHomeDebugDriver {
    static let opensThenGoesBack = ProcessInfo.processInfo.arguments.contains("-next-home-open-then-back")

    /// The launch argument after `name`, if any.
    static func argument(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }
    /// Home's task runs again each time Home reappears; the drive happens once.
    @MainActor private static var started = false

    /// `open` opens the card at this index of the selected page, as a tap on it would.
    @MainActor
    static func run(select: (NextContentFilter) -> Void, open: (Int) -> Void) async {
        let arguments = ProcessInfo.processInfo.arguments
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        let restScroll = value("-next-home-rest-scroll").flatMap(Double.init)
        guard !started, value("-next-home-select") != nil || value("-next-home-swipe") != nil || opensThenGoesBack
            || restScroll != nil
        else { return }
        started = true
        if arguments.contains("-next-home-landscape") {
            // Side safe areas, as the opened Duo's side tab bar gives Home.
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?
                .requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        }
        try? await Task.sleep(for: .seconds(1.5))
        if let name = value("-next-home-select"),
           let filter = NextContentFilter.allCases.first(where: { $0.rawValue == name.lowercased() }) {
            select(filter)
            try? await Task.sleep(for: .seconds(1))
        }
        if let pages = value("-next-home-swipe").flatMap(Double.init) {
            await drag(pages: CGFloat(pages))
        }
        // `-next-home-rest-scroll <points>`: the shown page scrolled down that far and left there,
        // so cards sit under the filter pills for a screenshot.
        if let restScroll {
            // After the shell's own turn (`-shell-landscape`), which would move the page back.
            try? await Task.sleep(for: .seconds(3))
            if let page = shownPageScrollView() {
                page.setContentOffset(CGPoint(x: 0, y: page.contentOffset.y + restScroll), animated: false)
            }
        }
        guard opensThenGoesBack else { return }
        // Down the page a known way (`-next-home-scroll <points>`, 700 by default), so a return to
        // the top shows.
        if let page = shownPageScrollView() {
            let distance = value("-next-home-scroll").flatMap(Double.init) ?? 700
            page.setContentOffset(CGPoint(x: 0, y: page.contentOffset.y + distance), animated: false)
        }
        try? await Task.sleep(for: .seconds(2))
        logState("before open")
        try? await Task.sleep(for: .seconds(2))
        NSLog("NextHomeDebugDriver: open")
        // The fifth card down the page: without an edition the hero of the second block, on
        // screen after the scroll above.
        open(4)
    }

    // MARK: Performance drive

    /// `-next-perf-drive`: the scripted journey the performance measurements time (see
    /// `apps/ios/README.md`, "Performance measurements"). Waits for Home, scrolls the "All" page
    /// down and back, taps every pill, swipes the pager, opens three cards with Back between them,
    /// opens the first again, then flips the finished and bookmark toggles on a fourth and goes
    /// back. Each step's hitches are logged as a window. Ends with `NEXTPERF driver.done`.
    static let drivesPerf = ProcessInfo.processInfo.arguments.contains("-next-perf-drive")
    /// Posted to the bookmark page on screen: `object` is "finished" or "bookmarked".
    static let toggleNotification = Notification.Name("NextHomeDebugDriver.toggle")
    @MainActor private static var perfStarted = false

    @MainActor
    static func perfDrive(select: (NextContentFilter) -> Void, open: (Int) -> Void, loaded: () -> Bool) async {
        guard drivesPerf, !perfStarted else { return }
        perfStarted = true
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        while !loaded() { await pause(0.1) }
        await pause(3)
        NextPerfFrames.window("launch")
        await pause(1)
        NextPerfFrames.window("idle")

        // Down the "All" page at about 1900 points a second, then back up.
        await scrollPage(by: 5000)
        NextPerfFrames.window("home.scroll.down")
        await pause(1)
        await scrollPage(by: -5000)
        NextPerfFrames.window("home.scroll.up")
        await pause(1)

        // Swipes first, so pages past the neighbour have not loaded yet: three pages right, back.
        for pages in [1.0, 1, 1, -1, -1, -1] {
            await swipe(pages: CGFloat(pages))
            await pause(1.5)
        }
        NextPerfFrames.window("pager.swipes")

        for filter in [NextContentFilter.videos, .podcasts, .articles, .posts, .all] {
            select(filter)
            await pause(1.5)
        }
        NextPerfFrames.window("pager.taps")
        select(.all)
        await pause(1.5)
        NextPerfFrames.window("idle")

        // An inbox card and two saves (past the 24-card inbox rail), Back between them, the first
        // save again; then the toggles on a fourth.
        for (index, card) in [4, 30, 40, 30].enumerated() {
            open(card)
            await pause(4)
            NextPerfFrames.window("bookmark.open.\(index)")
            AppShellFixtureDriver.popTopmost()
            await pause(2.5)
            NextPerfFrames.window("bookmark.back.\(index)")
        }
        open(35)
        await pause(4)
        for toggle in ["finished", "finished", "bookmarked", "bookmarked"] {
            NotificationCenter.default.post(name: toggleNotification, object: toggle)
            await pause(3)
        }
        NextPerfFrames.window("bookmark.toggles")
        AppShellFixtureDriver.popTopmost()
        await pause(2.5)
        NextPerf.enterScreen("done")
        NextPerf.event("driver.done", ms: 0)
    }

    /// A swipe of the pager: dragged a frame at a time past the midpoint, then let go and carried
    /// to the page by an animated scroll, as a flick ends.
    @MainActor
    private static func swipe(pages: CGFloat) async {
        guard let scrollView = pagerScrollView() else { return }
        let width = scrollView.bounds.width - scrollView.adjustedContentInset.left
            - scrollView.adjustedContentInset.right
        let start = scrollView.contentOffset.x
        for step in 1...12 {
            let x = start + pages * width * 0.6 * CGFloat(step) / 12
            scrollView.setContentOffset(CGPoint(x: x, y: scrollView.contentOffset.y), animated: false)
            try? await Task.sleep(for: .milliseconds(16))
        }
        scrollView.setContentOffset(CGPoint(x: start + pages * width, y: scrollView.contentOffset.y), animated: true)
    }

    /// Scrolls the page on screen by `distance` points, 30 points a step every 16 ms.
    @MainActor
    private static func scrollPage(by distance: CGFloat) async {
        guard let page = shownPageScrollView() else {
            NSLog("NextHomeDebugDriver: no page scroll view found")
            return
        }
        let steps = Int(abs(distance) / 30)
        for _ in 0..<steps {
            let maxY = max(0, page.contentSize.height - page.bounds.height + page.adjustedContentInset.bottom)
            let y = min(maxY, max(-page.adjustedContentInset.top, page.contentOffset.y + (distance > 0 ? 30 : -30)))
            page.setContentOffset(CGPoint(x: page.contentOffset.x, y: y), animated: false)
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    /// The pager's offset and the vertical offset of the page on screen.
    @MainActor
    static func logState(_ label: String) {
        let pager = pagerScrollView()
        let page = shownPageScrollView()
        NSLog("NextHomeDebugDriver: \(label): pager x=\(pager?.contentOffset.x ?? -1), shown page y=\(page?.contentOffset.y ?? -1)")
    }

    /// Moves the pager's scroll view as a finger would, a frame at a time, without letting go.
    @MainActor
    private static func drag(pages: CGFloat) async {
        guard let scrollView = pagerScrollView() else {
            NSLog("NextHomeDebugDriver: no pager scroll view found")
            return
        }
        let width = scrollView.bounds.width - scrollView.adjustedContentInset.left
            - scrollView.adjustedContentInset.right
        let start = scrollView.contentOffset.x
        let steps = 40
        for step in 1...steps {
            let x = start + pages * width * CGFloat(step) / CGFloat(steps)
            scrollView.setContentOffset(CGPoint(x: x, y: scrollView.contentOffset.y), animated: false)
            try? await Task.sleep(for: .milliseconds(16))
        }
        NSLog("NextHomeDebugDriver: dragged pager to x=\(scrollView.contentOffset.x) (page width \(width))")
    }

    /// The horizontal pager: a scroll view far wider than it is, and taller than the inbox rail.
    @MainActor
    private static func pagerScrollView() -> UIScrollView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var queue: [UIView] = windows
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let scroll = view as? UIScrollView, scroll.bounds.height > 250,
               scroll.contentSize.width > scroll.bounds.width * 4 {
                return scroll
            }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }

    /// The vertical scroll view of the page the pager shows: taller content than it is, inside the
    /// pager, at the pager's visible leading edge (the window's, or a side safe area's).
    @MainActor
    private static func shownPageScrollView() -> UIScrollView? {
        guard let pager = pagerScrollView() else { return nil }
        let leading = pager.convert(CGPoint(x: pager.bounds.minX + pager.adjustedContentInset.left, y: 0), to: nil).x
        var queue: [UIView] = pager.subviews
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let scroll = view as? UIScrollView, scroll.bounds.height > 250,
               scroll.contentSize.height > scroll.bounds.height,
               abs(scroll.convert(scroll.bounds.origin, to: nil).x - leading) < 2 {
                return scroll
            }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }
}
#endif
