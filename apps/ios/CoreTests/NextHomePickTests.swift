import Foundation
import XCTest
@testable import ZineCore

/// Pick for me: one unfinished save from the category Home is on, another each time.
@MainActor
final class NextHomePickTests: XCTestCase {
    override func setUp() {
        super.setUp()
        PickStub.reset()
    }

    private static func card(_ id: String, type: String = "article", position: Double? = nil) -> String {
        #"{"id":"\#(id)","status":"saved","archived":false,"savedAt":"2026-12-01T09:00:00Z","progress":{"position":\#(position.map { "\($0)" } ?? "null"),"unit":"fraction","completedAt":null},"content":{"url":"https://example.com/\#(id)","type":"\#(type)","title":"\#(id)"}}"#
    }

    private static func answer(_ card: String?, total: Int) -> (Int, String) {
        (200, #"{"card":\#(card ?? "null"),"total":\#(total)}"#)
    }

    private func pickedID(_ pick: NextHomePick) -> String? {
        if case let .picked(item) = pick.phase { item.id } else { nil }
    }

    func testAsksForTheCategoryAndSaysWhatItHasShown() async {
        PickStub.answers = [Self.answer(Self.card("itm_a"), total: 2), Self.answer(Self.card("itm_b"), total: 2),
                            Self.answer(Self.card("itm_a"), total: 2)]
        let pick = NextHomePick(client: PickStub.client, filter: .posts)
        XCTAssertEqual(pick.phase, .loading)

        await pick.pick()
        XCTAssertEqual(pickedID(pick), "itm_a")
        XCTAssertEqual(pick.summary, "From 2 unfinished posts")
        XCTAssertTrue(pick.canPickAgain)
        await pick.pick()
        XCTAssertEqual(pickedID(pick), "itm_b")
        await pick.pick()

        XCTAssertEqual(PickStub.queries, ["type=post,thread", "type=post,thread&seen=itm_a", "type=post,thread&seen=itm_a,itm_b"])
        XCTAssertEqual(pick.seen, ["itm_b", "itm_a"], "Shown again, it goes to the back")
    }

    func testAllPicksFromEverything() async {
        PickStub.answers = [Self.answer(Self.card("itm_a"), total: 1)]
        let pick = NextHomePick(client: PickStub.client, filter: .all)
        await pick.pick()
        XCTAssertEqual(PickStub.queries, [""])
        XCTAssertEqual(pick.summary, "The only unfinished save")
        XCTAssertFalse(pick.canPickAgain)
    }

    func testEachTypeKeepsItsOwnPickAndHistory() async {
        PickStub.answers = [Self.answer(Self.card("itm_a"), total: 2), Self.answer(Self.card("itm_v", type: "video"), total: 3),
                            Self.answer(Self.card("itm_b"), total: 2)]
        let picks = NextHomePicks(client: PickStub.client)
        await picks[.articles].pick()
        await picks[.videos].pick()
        XCTAssertEqual(pickedID(picks[.articles]), "itm_a", "Still there after another type's pick")
        XCTAssertEqual(pickedID(picks[.videos]), "itm_v")
        await picks[.articles].pick()
        XCTAssertEqual(PickStub.queries, ["type=article", "type=video", "type=article&seen=itm_a"])
    }

    func testNothingUnfinishedAndFailures() async {
        PickStub.answers = [Self.answer(nil, total: 0), (500, "{}"), Self.answer(Self.card("itm_a"), total: 1)]
        let pick = NextHomePick(client: PickStub.client, filter: .videos)
        await pick.pick()
        XCTAssertEqual(pick.phase, .empty)
        XCTAssertEqual(pick.emptyMessage, "No unfinished videos to pick from.")
        await pick.pick()
        guard case .failed = pick.phase else { return XCTFail("Expected a failure, got \(pick.phase)") }
        await pick.pick()
        XCTAssertEqual(pickedID(pick), "itm_a", "Trying again recovers")
    }

    func testPassesOverASaveItCannotDraw() async {
        PickStub.answers = [Self.answer(Self.card("itm_x", type: "repository"), total: 2),
                            Self.answer(Self.card("itm_a"), total: 2)]
        let pick = NextHomePick(client: PickStub.client, filter: .all)
        await pick.pick()
        XCTAssertEqual(pickedID(pick), "itm_a")
        XCTAssertEqual(PickStub.queries.last, "seen=itm_x")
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
            Self.queries.append(url.query ?? "")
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
