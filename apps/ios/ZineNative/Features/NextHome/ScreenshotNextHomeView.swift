#if DEBUG
import SwiftUI
import UIKit

/// `-screenshot-next-home-fixture`: new Home inside the same shell as the app (a navigation stack
/// around the tab view, Home's own stack inside its tab, both bars hidden the way `AppRootView`
/// hides them), reading fixture cards from an in-process stub of the new API. No network, no
/// sign-in. Optional self-driving arguments, read by `NextHomeDebugDriver`:
/// `-next-home-select <filter>` taps a pill through the same code path as a finger, and
/// `-next-home-swipe <pages>` drags the pager by that many pages (fractions stop part-way).
struct ScreenshotNextHomeShell: View {
    @State private var tab = 0

    var body: some View {
        NavigationStack {
            TabView(selection: $tab) {
                Tab("Home", systemImage: "house", value: 0) {
                    NavigationStack {
                        NextHomeView(client: NextHomeFixtureServer.client, openSettings: {})
                            .toolbarVisibility(.hidden, for: .navigationBar)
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
        }
    }
}

/// Serves `/v1/home`, `/v1/items` (open saves, by type) and the inbox from fixtures.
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

    override func startLoading() {
        let url = request.url!
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let body: String
        if url.path == "/v1/home" {
            body = Self.home
        } else if query.contains(where: { $0.name == "status" && $0.value == "received" }) {
            body = Self.page(Self.inbox)
        } else {
            let types = query.first { $0.name == "type" }?.value?.split(separator: ",").map(String.init)
            body = Self.page(Self.saves.filter { types == nil || types!.contains($0.type) })
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        // A little latency, as a real answer has.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    private struct Fixture {
        var id: String
        var type: String
        var title: String
        var creator: String
        var status = "saved"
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

    private static let inbox: [Fixture] = (0..<6).map {
        Fixture(id: "inbox-\($0)", type: $0 % 2 == 0 ? "article" : "video",
                title: "Waiting in the inbox, number \($0 + 1)", creator: "Newsletter", status: "received")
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

    private static let home = #"{"sections":[{"id":"missed","kind":"missed","title":"Ones you missed","cards":["#
        + cards(missed, savedAt: "2026-03-01T09:00:00Z").joined(separator: ",") + "]}]}"

    private static func page(_ items: [Fixture]) -> String {
        #"{"items":["# + cards(items).joined(separator: ",") + #"],"nextCursor":null}"#
    }

    /// Items as `/v1/items` writes them; Home's cards read the same fields.
    private static func cards(_ items: [Fixture], savedAt: String? = nil) -> [String] {
        items.enumerated().map { index, item in
            let savedAt = savedAt ?? "2026-12-0\(1 + index % 3)T09:00:00Z"
            let url = item.type == "post"
                ? "https://x.com/ada/status/\(1000 + index)" : "https://example.com/\(item.id)"
            let minutes = item.type == "article" ? #","readMinutes":\#(6 + index % 9)"# : #","durationSeconds":\#(600 + index * 137)"#
            return """
            {"id":"\(item.id)","status":"\(item.status)","archived":false,"savedAt":"\(savedAt)",\
            "progress":{"position":null,"unit":null,"completedAt":null},\
            "content":{"url":"\(url)","type":"\(item.type)","title":"\(item.title)","creator":"\(item.creator)",\
            "preview":"\(item.title)"\(minutes)}}
            """
        }
    }
}

/// Drives new Home from launch arguments in Debug builds, so a shell-only Simulator run can check
/// a tap and a swipe without UI automation. Does nothing without its arguments.
enum NextHomeDebugDriver {
    @MainActor
    static func run(select: (NextContentFilter) -> Void) async {
        let arguments = ProcessInfo.processInfo.arguments
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        guard value("-next-home-select") != nil || value("-next-home-swipe") != nil else { return }
        try? await Task.sleep(for: .seconds(1.5))
        if let name = value("-next-home-select"),
           let filter = NextContentFilter.allCases.first(where: { $0.rawValue == name.lowercased() }) {
            select(filter)
            try? await Task.sleep(for: .seconds(1))
        }
        if let pages = value("-next-home-swipe").flatMap(Double.init) {
            await drag(pages: CGFloat(pages))
        }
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
            if let scroll = view as? UIScrollView, scroll.bounds.height > 400,
               scroll.contentSize.width > scroll.bounds.width * 4 {
                return scroll
            }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }
}
#endif
