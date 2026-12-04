import Foundation
import XCTest
@testable import ZineCore

/// A card finished or archived on the bookmark page leaves Home at once, and Home is read again
/// quietly so the edition can fill the place.
@MainActor
final class NextHomeStoreChangeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ChangeStub.reset()
    }

    private static func card(_ id: String, status: String = "saved") -> String {
        #"{"id":"\#(id)","status":"\#(status)","archived":false,"savedAt":"2026-12-01T09:00:00Z","progress":{"position":null,"unit":null,"completedAt":null},"content":{"url":"https://example.com/\#(id)","type":"article","title":"\#(id)"}}"#
    }

    private static func section(_ id: String, _ kind: String, _ ids: [String]) -> String {
        #"{"id":"\#(id)","kind":"\#(kind)","title":"\#(id)","cards":["# + ids.map { card($0) }.joined(separator: ",") + "]}"
    }

    private static func home(_ sections: [String]) -> String {
        #"{"editionId":"hed","sections":["# + sections.joined(separator: ",") + "]}"
    }

    private static let edition = home([
        section("recent", "recent", ["n0", "n1"]),
        section("lead", "collection", ["c0", "c1", "c2"]),
        section("pair", "collection", ["p0", "p1"]),
        section("missed", "missed", ["m0", "m1", "m2"]),
    ])

    private static let saveIDs = ["n0", "n1", "c0", "c1", "c2", "p0", "p1", "s0", "s1", "s2", "s3", "s4"]

    private func store(filter: NextContentFilter = .all, center: NotificationCenter) async -> NextHomeStore {
        ChangeStub.saves = Self.saveIDs
        ChangeStub.inbox = ["i0", "i1", "i2"]
        ChangeStub.homes = [(Self.edition, 0)]
        let store = NextHomeStore(client: ChangeStub.client, filter: filter, changes: center)
        await store.load()
        ChangeStub.urls = []
        return store
    }

    private func finished(_ id: String) -> NextItemChange {
        NextItemChange(id: id, isOpenSave: false, isWaitingInInbox: false)
    }

    func testAFinishedCardLeavesEverySectionAndTheRestKeepOrderAndIDs() async {
        let center = NotificationCenter()
        let store = await store(center: center)
        let before = store.elements
        XCTAssertTrue(before.flatMap(\.cards).contains { $0.id == "c1" })
        ChangeStub.homes = [(Self.home([]), 10)] // A refill that is still on its way.

        finished("c1").post(to: center)

        let after = store.elements
        XCTAssertFalse(after.flatMap(\.cards).contains { $0.id == "c1" })
        XCTAssertFalse(store.saves.contains { $0.id == "c1" })
        XCTAssertEqual(after.map(\.id), before.map(\.id), "Every element keeps its place and id")
        XCTAssertEqual(after.flatMap(\.cards).map(\.id), before.flatMap(\.cards).map(\.id).filter { $0 != "c1" })
    }

    func testACollectionLeftWithOneCardDisappearsAndItsCardMovesToTheTail() async {
        let center = NotificationCenter()
        let store = await store(center: center)
        ChangeStub.homes = [(Self.home([]), 10)]
        XCTAssertTrue(store.elements.contains { $0.id == "collection-pair" })

        finished("p0").post(to: center)

        XCTAssertFalse(store.elements.contains { $0.id.hasPrefix("collection-pair") })
        let shown = store.elements.flatMap(\.cards).map(\.id)
        XCTAssertTrue(shown.contains("p1"))
        XCTAssertEqual(shown.count, Set(shown).count)
    }

    func testTheMissedRailBelowThreeDisappears() async {
        let center = NotificationCenter()
        let store = await store(center: center)
        ChangeStub.homes = [(Self.home([]), 10)]
        finished("m1").post(to: center)
        XCTAssertFalse(store.elements.contains { $0.id.hasPrefix("missed") })
    }

    /// A section shows a big card and three rows; finishing one brings its backlog's next card in
    /// at once, before Home is read again.
    func testFinishingAShownCardBringsTheBacklogsNextOneIn() async {
        let center = NotificationCenter()
        ChangeStub.saves = ["n0", "n1", "n2", "n3", "n4", "p0", "p1", "s0"]
        ChangeStub.inbox = []
        ChangeStub.homes = [(Self.home([Self.section("recent", "recent", ["n0", "n1", "n2", "n3", "n4"]),
                                        Self.section("pair", "collection", ["p0", "p1"])]), 0)]
        let store = NextHomeStore(client: ChangeStub.client, filter: .all, changes: center)
        await store.load()
        ChangeStub.homes = [(Self.home([]), 10)]
        XCTAssertEqual(store.elements.first?.cards.map(\.id), ["n0", "n1", "n2", "n3"])
        XCTAssertFalse(store.elements.flatMap(\.cards).contains { $0.id == "n4" }, "n4 waits, not in the tail")

        finished("n1").post(to: center)

        XCTAssertEqual(store.elements.first?.cards.map(\.id), ["n0", "n2", "n3", "n4"])
    }

    func testFormatPagesDropTheCardWithoutReadingHome() async {
        let center = NotificationCenter()
        let articles = await store(filter: .articles, center: center)
        finished("s2").post(to: center)
        XCTAssertFalse(articles.saves.contains { $0.id == "s2" })
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(ChangeStub.urls.filter { $0.contains("/v1/home") }, [])
    }

    func testAChangeReadsHomeAgainButNotTheSaves() async throws {
        let center = NotificationCenter()
        let store = await store(center: center)
        let refilled = Self.home([
            Self.section("recent", "recent", ["n0", "n1"]),
            Self.section("lead", "collection", ["c0", "c2", "s4"]),
        ])
        ChangeStub.homes = [(refilled, 0)]
        let saves = store.saves.map(\.id)

        finished("c1").post(to: center)
        try await waitUntil { store.home?.sections.count == 2 }

        XCTAssertEqual(store.home?.sections[1].cards.map(\.id), ["c0", "c2", "s4"])
        XCTAssertEqual(store.saves.map(\.id), saves.filter { $0 != "c1" }, "The saves are not read again")
        XCTAssertEqual(ChangeStub.urls.count, 1)
        XCTAssertTrue(ChangeStub.urls[0].contains("/v1/home"))
        XCTAssertEqual(store.phase, .loaded)
    }

    func testAnOlderHomeAnswerIsIgnored() async throws {
        let center = NotificationCenter()
        let store = await store(center: center)
        let slow = Self.home([Self.section("slow", "collection", ["c0", "c2"])])
        let fast = Self.home([Self.section("fast", "collection", ["c0", "c2"])])
        ChangeStub.homes = [(slow, 300), (fast, 0)]

        async let first: Void = store.refreshHome()
        try await waitUntil { ChangeStub.urls.count == 1 }
        await store.refreshHome()
        XCTAssertEqual(store.home?.sections.map(\.id), ["fast"])
        await first
        XCTAssertEqual(store.home?.sections.map(\.id), ["fast"], "The slower, older answer is dropped")
    }

    func testALoadAlreadyOnItsWayDoesNotBringAFinishedCardBack() async {
        let center = NotificationCenter()
        let store = await store(center: center)
        ChangeStub.homes = [(Self.edition, 200), (Self.edition, 200)]
        async let reload: Void = store.load()
        try? await Task.sleep(for: .milliseconds(50))
        finished("c1").post(to: center)
        await reload
        XCTAssertFalse(store.saves.contains { $0.id == "c1" })
        XCTAssertFalse(store.elements.flatMap(\.cards).contains { $0.id == "c1" })

        await store.load()
        XCTAssertTrue(store.saves.contains { $0.id == "c1" }, "A later load has the server's word")
    }

    func testSavingFromTheInboxLeavesTheRailOnly() async {
        let center = NotificationCenter()
        let store = await store(center: center)
        NextItemChange(id: "i1", isOpenSave: true, isWaitingInInbox: false).post(to: center)
        XCTAssertEqual(store.inbox.map(\.id), ["i0", "i2"])
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(ChangeStub.urls, [], "Nothing left Home's sections, so nothing is read")
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition())
    }
}

private final class ChangeStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var saves: [String] = []
    nonisolated(unsafe) static var inbox: [String] = []
    /// Answers to `/v1/home`, in order, each with a delay in milliseconds; the last repeats.
    nonisolated(unsafe) static var homes: [(String, Int)] = []
    nonisolated(unsafe) static var urls: [String] = []
    private static let lock = NSLock()

    static let client: NextAPIClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ChangeStub.self]
        return NextAPIClient(
            baseURL: URL(string: "https://home-change.invalid")!, tokenProvider: { "t" },
            session: URLSession(configuration: configuration))
    }()

    static func reset() {
        lock.withLock { saves = []; inbox = []; homes = []; urls = [] }
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "home-change.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let (body, delay): (String, Int) = Self.lock.withLock {
            Self.urls.append(url.absoluteString)
            if url.path == "/v1/home" {
                let next = Self.homes.first ?? (#"{"sections":[]}"#, 0)
                if Self.homes.count > 1 { Self.homes.removeFirst() }
                return next
            }
            let received = url.query?.contains("status=received") == true
            let ids = received ? Self.inbox : Self.saves
            let items = ids.map { id in
                #"{"id":"\#(id)","status":"\#(received ? "received" : "saved")","archived":false,"savedAt":"2026-12-01T09:00:00Z","progress":{"position":null,"unit":null,"completedAt":null},"content":{"url":"https://example.com/\#(id)","type":"article","title":"\#(id)"}}"#
            }
            return (#"{"items":["# + items.joined(separator: ",") + #"],"nextCursor":null}"#, 0)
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
