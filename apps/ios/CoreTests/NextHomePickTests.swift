import Foundation
import XCTest
@testable import ZineCore

/// Pick for me: a deck of unfinished saves, narrowed by swiping.
@MainActor
final class NextHomePickTests: XCTestCase {
    override func setUp() {
        super.setUp()
        PickStub.reset()
    }

    private static func card(_ id: String, type: String = "article", position: Double? = nil) -> String {
        #"{"id":"\#(id)","status":"saved","archived":false,"savedAt":"2026-12-01T09:00:00Z","progress":{"position":\#(position.map { "\($0)" } ?? "null"),"unit":"fraction","completedAt":null},"content":{"url":"https://example.com/\#(id)","type":"\#(type)","title":"\#(id)"}}"#
    }

    private static func asking(
        _ id: String, type: String = "article", like: String? = nil, pass: String? = nil, left: Int = 20, leaning: String = ""
    ) -> (Int, String) {
        let next = { (id: String?) in id.map { card($0) } ?? "null" }
        return (200, #"{"total":40,"left":\#(left),"leaning":[\#(leaning)],"card":\#(card(id, type: type)),"onLike":\#(next(like)),"onPass":\#(next(pass)),"finalists":[],"liked":[]}"#)
    }

    private static func found(_ ids: [String], liked: [String] = [], total: Int = 40) -> (Int, String) {
        let list = { (ids: [String]) in ids.map { card($0) }.joined(separator: ",") }
        return (200, #"{"total":\#(total),"left":\#(ids.count),"leaning":[],"card":null,"onLike":null,"onPass":null,"finalists":[\#(list(ids))],"liked":[\#(list(liked))]}"#)
    }

    private func pick(_ filter: NextContentFilter = .all) -> NextHomePick {
        var seed = 6
        return NextHomePick(client: PickStub.client, filter: filter) { seed += 1; return seed }
    }

    private func top(_ pick: NextHomePick) -> NextCardItem? {
        if case let .asking(item) = pick.phase { item } else { nil }
    }

    private func swipe(_ pick: NextHomePick, liked: Bool) async throws {
        await pick.swipe(try XCTUnwrap(top(pick)), liked: liked)
    }

    func testEachSwipeIsSentWithTheOnesBeforeUntilAFewAreLeft() async throws {
        PickStub.answers = [
            Self.asking("itm_a", like: "itm_b", pass: "itm_c", left: 40),
            Self.asking("itm_c", left: 28),
            Self.asking("itm_d", left: 14, leaning: #""Videos","Over an hour""#),
            Self.found(["itm_e", "itm_f"], liked: ["itm_d", "itm_c"]),
        ]
        let pick = pick(.posts)
        XCTAssertEqual(pick.phase, .loading)
        await pick.open()
        XCTAssertEqual(top(pick)?.id, "itm_a")
        XCTAssertEqual(pick.nextIfLiked?.id, "itm_b")
        XCTAssertEqual(pick.nextIfPassed?.id, "itm_c")
        XCTAssertEqual(pick.summary, "40 unfinished. In the mood for this one?")
        XCTAssertFalse(pick.canUndo)

        try await swipe(pick, liked: false)
        XCTAssertEqual(top(pick)?.id, "itm_c")
        XCTAssertEqual(pick.summary, "28 left")
        try await swipe(pick, liked: true)
        XCTAssertEqual(pick.summaries, ["14 left · Videos · Over an hour", "14 left · Videos", "14 left"])
        try await swipe(pick, liked: true)
        guard case let .found(items, liked) = pick.phase else { return XCTFail("Expected matches, got \(pick.phase)") }
        XCTAssertEqual(items.map(\.id), ["itm_e", "itm_f"])
        XCTAssertEqual(liked.map(\.id), ["itm_d", "itm_c"])
        XCTAssertEqual(pick.summary, "Your best matches")

        let start = PickStub.queries[0]
        XCTAssertTrue(start.hasPrefix("seed="))
        XCTAssertTrue(start.hasSuffix("&type=post,thread"))
        XCTAssertEqual(PickStub.queries.dropFirst().map { $0.replacingOccurrences(of: start, with: "") }, [
            "&swipes=itm_a:pass", "&swipes=itm_a:pass,itm_c:like", "&swipes=itm_a:pass,itm_c:like,itm_d:like",
        ], "The same deck throughout")
    }

    func testTheNextCardIsThereBeforeTheAnswerIs() async throws {
        PickStub.answers = [Self.asking("itm_a", like: "itm_b"), (500, "{}")]
        let pick = pick()
        await pick.open()
        let item = try XCTUnwrap(top(pick))
        let swiping = Task { await pick.swipe(item, liked: true) }
        while pick.swipes.isEmpty { await Task.yield() }
        XCTAssertEqual(top(pick)?.id, "itm_b")
        await swiping.value
        // A second swipe on a card already gone does nothing.
        await pick.swipe(item, liked: true)
        XCTAssertEqual(pick.swipes.count, 1)
    }

    func testUndoGoesBackToTheCard() async throws {
        PickStub.answers = [Self.asking("itm_a"), Self.asking("itm_b"), Self.asking("itm_a")]
        let pick = pick()
        await pick.open()
        try await swipe(pick, liked: true)
        XCTAssertTrue(pick.canUndo)
        await pick.undo()
        XCTAssertEqual(top(pick)?.id, "itm_a")
        XCTAssertFalse(pick.canUndo)
        XCTAssertEqual(PickStub.queries[2], PickStub.queries[0])
    }

    func testADeckLeftAMomentAgoGoesOnAndALaterOneIsNew() async throws {
        PickStub.answers = [Self.asking("itm_a"), Self.asking("itm_b")]
        let pick = pick()
        let now = Date()
        await pick.open(now: now)
        await pick.swipe(try XCTUnwrap(top(pick)), liked: true, now: now)
        await pick.open(now: now.addingTimeInterval(60))
        XCTAssertEqual(pick.swipes.count, 1)
        await pick.open(now: now.addingTimeInterval(60 + NextHomePick.keeps + 1))
        XCTAssertEqual(pick.swipes, [])
        XCTAssertNotEqual(PickStub.queries.last, PickStub.queries.first, "Another deck")
    }

    func testNothingUnfinishedAHandfulAndFailures() async {
        PickStub.answers = [Self.found([], total: 0), (500, "{}"), Self.found(["itm_a"], total: 1)]
        let pick = pick(.videos)
        await pick.open()
        XCTAssertEqual(pick.phase, .empty)
        XCTAssertEqual(pick.emptyMessage, "No unfinished videos to pick from.")
        await pick.load()
        guard case .failed = pick.phase else { return XCTFail("Expected a failure, got \(pick.phase)") }
        await pick.load()
        guard case let .found(items, _) = pick.phase else { return XCTFail("Trying again recovers, got \(pick.phase)") }
        XCTAssertEqual(items.map(\.id), ["itm_a"])
        XCTAssertEqual(pick.summary, "All that's unfinished")
    }

    func testPassesOverASaveItCannotDraw() async {
        PickStub.answers = [Self.asking("itm_x", type: "repository"), Self.asking("itm_a")]
        let pick = pick()
        await pick.open()
        XCTAssertEqual(top(pick)?.id, "itm_a")
        XCTAssertEqual(PickStub.queries.last?.hasSuffix("swipes=itm_x:pass"), true)
        XCTAssertFalse(pick.canUndo, "Nothing was shown to go back to")
    }

    func testTheOpenButtonSaysWhatYouDoWithIt() async throws {
        func title(_ type: String, _ position: Double? = nil) throws -> String {
            let data = Data(Self.card("itm_a", type: type, position: position).utf8)
            let item = try XCTUnwrap(NextCardItem(JSONDecoder().decode(NextHomeCard.self, from: data)))
            return NextHomePick.openTitle(item)
        }
        XCTAssertEqual(try title("video"), "Watch")
        XCTAssertEqual(try title("podcast_episode", 0.4), "Keep listening")
        XCTAssertEqual(try title("article", 0.4), "Keep reading")
        XCTAssertEqual(try title("book"), "Read")
    }
}

private final class PickStub: URLProtocol, @unchecked Sendable {
    /// Status and body, in order; the last repeats.
    nonisolated(unsafe) static var answers: [(Int, String)] = []
    nonisolated(unsafe) static var queries: [String] = []
    private static let lock = NSLock()

    static let client: NextAPIClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PickStub.self]
        return NextAPIClient(
            baseURL: URL(string: "https://home-pick.invalid")!, tokenProvider: { "t" },
            session: URLSession(configuration: configuration))
    }()

    static func reset() { lock.withLock { answers = []; queries = [] } }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "home-pick.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let (status, body): (Int, String) = Self.lock.withLock {
            Self.queries.append(url.query(percentEncoded: false) ?? "")
            let next = Self.answers.first ?? (404, "{}")
            if Self.answers.count > 1 { Self.answers.removeFirst() }
            return next
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
