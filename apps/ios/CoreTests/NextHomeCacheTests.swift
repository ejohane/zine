import Foundation
import Observation
import XCTest
@testable import ZineCore

/// New Home is cache first: the last answers are kept per user, shown before anything loads,
/// refreshed behind the cards, and a card that left Home never comes back from a cached copy or
/// from an answer that was already on its way, not even after a relaunch.
@MainActor
final class NextHomeCacheTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        super.setUp()
        CacheStub.reset()
        root = FileManager.default.temporaryDirectory.appending(path: "next-home-cache-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private static let edition = CacheStub.home([
        CacheStub.section("recent", "recent", ["n0", "n1"]),
        CacheStub.section("lead", "collection", ["c0", "c1", "c2"]),
        CacheStub.section("missed", "missed", ["m0", "m1", "m2"]),
    ], inboxCount: 3)

    private func serve() {
        CacheStub.saves = ["n0", "n1", "c0", "c1", "c2", "s0", "s1", "s2", "s3"]
        CacheStub.inbox = ["i0", "i1", "i2"]
        CacheStub.homeBody = Self.edition
    }

    /// A store on a fresh cache for `user`, as a relaunch makes one.
    private func relaunch(_ user: String = "user_a", filter: NextContentFilter = .all,
                          center: NotificationCenter = NotificationCenter()) -> (NextHomeCache, NextHomeStore) {
        let cache = NextHomeCache(userID: user, root: root, changes: center)
        return (cache, NextHomeStore(client: CacheStub.client, filter: filter, changes: center, cache: cache))
    }

    private func ids(_ store: NextHomeStore) -> [String] { store.elements.flatMap(\.cards).map(\.id) }

    func testARelaunchShowsTheLastPageAtOnceForTheSameUser() async {
        serve()
        let (cache, first) = relaunch()
        XCTAssertEqual(first.phase, .idle, "Nothing cached yet")
        await first.load()
        cache.flush()

        let (_, again) = relaunch()
        XCTAssertEqual(again.phase, .loaded, "Cards before any request")
        XCTAssertNil(again.fetchedAt, "Only the cached copy so far")
        XCTAssertTrue(again.needsRefresh())
        XCTAssertEqual(again.elements, first.elements)
        XCTAssertEqual(again.inboxCards.map(\.id), ["i0", "i1", "i2"])

        let (_, articles) = relaunch(filter: .articles)
        XCTAssertEqual(articles.phase, .idle, "Articles was never loaded, so it has no copy")
    }

    func testAnotherUserNeverSeesTheCacheAndItIsDeleted() async {
        serve()
        let (cache, first) = relaunch("user_a")
        await first.load()
        cache.flush()
        let other = NextHomeCache(userID: "user_b", root: root, changes: NotificationCenter())
        XCTAssertNil(other.snapshot(for: .all))
        other.flush()
        let folders = try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: "v\(NextHomeCache.version)").path())
        XCTAssertEqual(folders, [], "The other user's folder is gone")
        XCTAssertNil(NextHomeCache(userID: "user_a", root: root, changes: NotificationCenter()).snapshot(for: .all))
    }

    func testSigningOutDeletesEverything() async {
        serve()
        let cache = NextHomeCache.shared(for: "user_a", root: root)
        let store = NextHomeStore(client: CacheStub.client, cache: cache)
        await store.load()
        cache.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path()))

        NextHomeCache.signOut(root: root)

        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path()))
        XCTAssertNil(cache.snapshot(for: .all), "The old instance stops answering")
        XCTAssertNil(NextHomeCache.shared(for: "user_a", root: root).snapshot(for: .all))
        NextHomeCache.signOut(root: root)
    }

    func testAFreshCopyEqualToTheCachedOnePublishesNothing() async {
        serve()
        let (cache, first) = relaunch()
        await first.load()
        cache.flush()
        let (_, store) = relaunch()
        let revision = store.layoutRevision
        var changed = false
        withObservationTracking {
            _ = store.elements
            _ = store.home
            _ = store.saves
            _ = store.inbox
            _ = store.inboxCards
            _ = store.phase
            _ = store.nextCursor
        } onChange: {
            changed = true
        }

        await store.load()

        XCTAssertFalse(changed, "Nothing the page reads was set again")
        XCTAssertEqual(store.layoutRevision, revision)
        XCTAssertNotNil(store.fetchedAt)
        XCTAssertFalse(store.needsRefresh())
    }

    func testAFreshCopyThatDiffersReplacesTheCachedOneInPlace() async {
        serve()
        let (cache, first) = relaunch()
        await first.load()
        cache.flush()
        let (_, store) = relaunch()
        let before = store.elements.map(\.id)
        CacheStub.saves = ["n0", "n1", "c0", "c1", "c2", "s9", "s0", "s1", "s2", "s3"]

        await store.load()

        XCTAssertEqual(Array(store.elements.map(\.id).prefix(before.count)), before,
                       "The same sections and blocks keep their ids; the longer tail adds a block")
        XCTAssertEqual(store.elements.count, before.count + 1)
        XCTAssertTrue(ids(store).contains("s9"))
    }

    func testAFinishedCardLeavesTheCacheAtOnceAndAfterARelaunch() async {
        serve()
        let center = NotificationCenter()
        let (cache, store) = relaunch(center: center)
        await store.load()
        cache.flush()

        NextItemChange(id: "c1", isOpenSave: false, isWaitingInInbox: false).post(to: center)
        NextItemChange(id: "i1", isOpenSave: true, isWaitingInInbox: false).post(to: center)
        XCTAssertFalse(cache.snapshot(for: .all)!.saves.items.contains { $0.id == "c1" }, "In memory at once")
        cache.flush()

        let (_, again) = relaunch()
        XCTAssertFalse(ids(again).contains("c1"))
        XCTAssertFalse(again.home!.sections.flatMap(\.cards).contains { $0.id == "c1" })
        XCTAssertEqual(again.inbox.map(\.id), ["i0", "i2"])
        XCTAssertTrue(ids(again).contains("c0"), "Everything else is still there")
    }

    func testAnAnswerAlreadyOnItsWayIsCachedWithoutTheFinishedCard() async {
        serve()
        let center = NotificationCenter()
        let (cache, store) = relaunch(center: center)
        await store.load()
        CacheStub.delay = 200
        async let reload: Void = store.load()
        try? await Task.sleep(for: .milliseconds(50))
        NextItemChange(id: "c1", isOpenSave: false, isWaitingInInbox: false).post(to: center)
        await reload
        cache.flush()
        XCTAssertFalse(ids(store).contains("c1"))

        let (_, again) = relaunch()
        XCTAssertFalse(ids(again).contains("c1"), "Neither the stale answer nor its cached copy brings it back")
        XCTAssertFalse(again.saves.contains { $0.id == "c1" })
    }

    func testHomeShowsItsSectionsBeforeTheSavesArriveAndKeepsTheInboxRailsPlace() async throws {
        serve()
        CacheStub.pathDelays = ["saves": 300, "inbox": 300]
        let store = NextHomeStore(client: CacheStub.client, changes: NotificationCenter())
        let load = Task { await store.load() }
        try await waitUntil { store.phase == .loaded }
        XCTAssertTrue(store.saves.isEmpty, "Shown before the saves answered")
        XCTAssertEqual(store.elements.first?.id, "recent-recent", "Just saved leads")
        XCTAssertEqual(store.elements.dropFirst().first, .rail(id: "inbox", title: "Inbox", cards: []),
                       "The inbox rail's place is kept, under Just saved")
        let shown = ids(store)
        XCTAssertTrue(shown.contains("c0") && shown.contains("n0"))
        let sectionIDs = store.elements.map(\.id)
        await load.value
        XCTAssertEqual(Array(store.elements.map(\.id).prefix(sectionIDs.count)), sectionIDs,
                       "Everything shown stays where it was; the tail follows")
        XCTAssertEqual(store.inboxCards.map(\.id), ["i0", "i1", "i2"])
        XCTAssertTrue(ids(store).contains("s0"))
    }

    func testLoadsAskedForTogetherShareOneSetOfRequests() async {
        serve()
        CacheStub.delay = 50
        let store = NextHomeStore(client: CacheStub.client, filter: .videos, changes: NotificationCenter())
        async let first: Void = store.load()
        async let second: Void = store.load()
        async let third: Void = store.revalidate()
        _ = await (first, second, third)
        XCTAssertEqual(CacheStub.urls.count, 1)
        await store.revalidate()
        XCTAssertEqual(CacheStub.urls.count, 1, "Fresh: not read again")
        await store.revalidate(maxAge: 0)
        XCTAssertEqual(CacheStub.urls.count, 2, "Stale: read again")
    }

    func testRemovingItemsKeepsEveryOtherField() throws {
        let page = Data(#"{"items":[{"id":"a","x":1},{"id":"b","x":2}],"nextCursor":"next"}"#.utf8)
        let trimmed = try XCTUnwrap(NextHomeCache.removing(["a"], from: page, entry: .saves(.all)))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: trimmed) as? [String: Any])
        XCTAssertEqual((object["items"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["b"])
        XCTAssertEqual(object["nextCursor"] as? String, "next")
        let home = Data(#"{"editionId":"e","sections":[{"id":"s","cards":[{"id":"a"},{"id":"b"}]}]}"#.utf8)
        let trimmedHome = try XCTUnwrap(NextHomeCache.removing(["b"], from: home, entry: .home))
        XCTAssertEqual(try JSONDecoder().decode(NextHomeIDs.self, from: trimmedHome).sections.first?.cards.map(\.id), ["a"])
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition())
    }
}

private struct NextHomeIDs: Decodable {
    struct Section: Decodable { var cards: [Card] }
    struct Card: Decodable { var id: String }
    var sections: [Section]
}

/// The section's id holds when its first card leaves, so the section is not made again.
final class NextHomeSectionIdentityTests: XCTestCase {
    private func card(_ id: String) -> NextHomeCard {
        NextHomeCard(id: id, savedAt: nil, progress: NextProgress(),
                     content: NextContent(url: "https://example.com/\(id)", type: "article", title: id))
    }

    func testFinishingASectionsFirstCardKeepsItsIdentity() {
        let before = NextHome(sections: [
            NextHomeSection(id: "lead", kind: "collection", title: "Lead", cards: ["c0", "c1", "c2"].map(card)),
            NextHomeSection(id: "recent", kind: "recent", title: "Just saved", cards: ["n0", "n1", "n2", "n3", "n4", "n5"].map(card)),
        ])
        var after = before
        after.sections[0].cards.removeFirst()
        after.sections[1].cards.removeFirst()
        let old = NextHomeFeed.page(home: before, saves: [], inbox: [], filter: .all)
        let new = NextHomeFeed.page(home: after, saves: [], inbox: [], filter: .all)
        XCTAssertEqual(old.map(\.id), ["recent-recent", "collection-lead"], "Just saved leads")
        XCTAssertEqual(new.map(\.id), old.map(\.id))
        guard case let .section(_, _, blocks, _) = new[0], case let .section(_, _, oldBlocks, _) = old[0] else {
            return XCTFail("Sections expected")
        }
        XCTAssertEqual(oldBlocks.map(\.id), ["recent-recent-0"])
        XCTAssertEqual(blocks.map(\.id), ["recent-recent-0"], "Blocks are their place in the section")
        XCTAssertEqual(oldBlocks[0].spread.rows.count, 3, "A big card and three rows")
        XCTAssertEqual(Set(([blocks[0].spread.hero] + blocks[0].spread.rows).map(\.id)), ["n1", "n2", "n3", "n4"],
                       "The backlog's next card moves up")
    }
}

/// The token is fetched once for many requests, and again only near its expiry.
final class NextTokenCacheTests: XCTestCase {
    private static func jwt(expiresIn seconds: TimeInterval, from now: Date) -> String {
        let claims = #"{"exp":\#(Int(now.timeIntervalSince1970 + seconds)),"sid":"s"}"#
        let payload = Data(claims.utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        return "eyJhbGciOiJub25lIn0.\(payload).sig"
    }

    func testConcurrentRequestsShareOneFetchAndReuseTheToken() async throws {
        let counter = Counter()
        let now = Date()
        let cache = NextTokenCache(now: { now }) {
            counter.increment()
            try await Task.sleep(for: .milliseconds(30))
            return Self.jwt(expiresIn: 60, from: now)
        }
        async let a = cache.token()
        async let b = cache.token()
        async let c = cache.token()
        let tokens = try await [a, b, c]
        XCTAssertEqual(Set(tokens).count, 1)
        _ = try await cache.token()
        XCTAssertEqual(counter.value, 1)
    }

    func testATokenCloseToExpiryIsFetchedAgain() async throws {
        let counter = Counter()
        let clock = Clock()
        let cache = NextTokenCache(now: { clock.now }) {
            counter.increment()
            return Self.jwt(expiresIn: 60, from: clock.now)
        }
        _ = try await cache.token()
        clock.advance(40)
        _ = try await cache.token()
        XCTAssertEqual(counter.value, 1, "45 s left: still good")
        clock.advance(10)
        _ = try await cache.token()
        XCTAssertEqual(counter.value, 2, "Within the margin: fetched again")
        cache.invalidate()
        _ = try await cache.token()
        XCTAssertEqual(counter.value, 3)
    }

    func testAnUnreadableTokenIsNotKept() async throws {
        let counter = Counter()
        let cache = NextTokenCache {
            counter.increment()
            return "fixture"
        }
        _ = try await cache.token()
        _ = try await cache.token()
        XCTAssertEqual(counter.value, 2)
    }

    func testEachUserGetsTheirOwnCache() {
        let a = NextTokenCache.shared(for: "user_a") { "a" }
        XCTAssertTrue(NextTokenCache.shared(for: "user_a") { "x" } === a)
        XCTAssertFalse(NextTokenCache.shared(for: "user_b") { "b" } === a)
        NextTokenCache.reset()
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date()
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
}

private final class CacheStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var saves: [String] = []
    nonisolated(unsafe) static var inbox: [String] = []
    nonisolated(unsafe) static var homeBody = #"{"sections":[]}"#
    /// Milliseconds before every answer, and per kind (`home`, `saves`, `inbox`).
    nonisolated(unsafe) static var delay = 0
    nonisolated(unsafe) static var pathDelays: [String: Int] = [:]
    nonisolated(unsafe) static var urls: [String] = []
    private static let lock = NSLock()

    static let client: NextAPIClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CacheStub.self]
        return NextAPIClient(
            baseURL: URL(string: "https://home-cache.invalid")!, tokenProvider: { "t" },
            session: URLSession(configuration: configuration))
    }()

    static func reset() {
        lock.withLock { saves = []; inbox = []; homeBody = #"{"sections":[]}"#; delay = 0; pathDelays = [:]; urls = [] }
    }

    static func item(_ id: String, status: String = "saved") -> String {
        #"{"id":"\#(id)","status":"\#(status)","archived":false,"savedAt":"2026-12-01T09:00:00.000Z","progress":{"position":null,"unit":null,"completedAt":null},"content":{"url":"https://example.com/\#(id)","type":"article","title":"\#(id)","thumbnail":"https://img.example/\#(id).jpg"}}"#
    }

    static func section(_ id: String, _ kind: String, _ ids: [String]) -> String {
        #"{"id":"\#(id)","kind":"\#(kind)","title":"\#(id)","cards":["# + ids.map { item($0) }.joined(separator: ",") + "]}"
    }

    static func home(_ sections: [String], inboxCount: Int) -> String {
        #"{"editionId":"ed","sections":["# + sections.joined(separator: ",")
            + #"],"counts":{"saved":9,"inbox":\#(inboxCount),"savedByType":{}}}"#
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "home-cache.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let (body, delay): (String, Int) = Self.lock.withLock {
            Self.urls.append(url.absoluteString)
            if url.path == "/v1/home" { return (Self.homeBody, Self.delay + (Self.pathDelays["home"] ?? 0)) }
            let received = url.query?.contains("status=received") == true
            let ids = received ? Self.inbox : Self.saves
            let items = ids.map { Self.item($0, status: received ? "received" : "saved") }
            let body = #"{"items":["# + items.joined(separator: ",") + #"],"nextCursor":null}"#
            return (body, Self.delay + (Self.pathDelays[received ? "inbox" : "saves"] ?? 0))
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(delay)) { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
