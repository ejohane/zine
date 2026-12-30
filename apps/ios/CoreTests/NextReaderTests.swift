import Foundation
import XCTest
@testable import ZineCore

@MainActor
final class NextReaderTests: XCTestCase {
    static let document = #"""
    {"itemId":"itm_1","url":"https://example.com/p/thick","title":"I like 'em thick","creator":"Adam","creatorImageUrl":"https://api.example/v1/img/x/adam",
     "readMinutes":15,"status":"available","source":"saved","coverage":"unknown","blocks":[
      {"kind":"paragraph","spans":[{"text":"There is such thing as "},{"text":"thickness","em":true},{"text":"."}]},
      {"kind":"heading","level":2,"spans":[{"text":"SORRY TO BUTT IN"}]},
      {"kind":"quote","spans":[{"text":"Nothing could be less true."}]},
      {"kind":"list","ordered":true,"items":[[{"text":"One"}],[{"text":"Two","href":"https://example.com/two"}]]},
      {"kind":"image","url":"https://img.example/a.jpg","caption":"A painting"},
      {"kind":"image","url":"http://img.example/insecure.jpg"},
      {"kind":"code","text":"let x = 1"},
      {"kind":"rule"},
      {"kind":"video","url":"https://example.com/v"}
     ]}
    """#

    override func setUp() async throws {
        NextReaderStore.forgetKept()
        NextBookmarkServer.reset { _ in .json(Self.document) }
    }

    func testDecodesBlocksAndSkipsWhatThisBuildCannotShow() throws {
        let document = try JSONDecoder().decode(NextReaderDocument.self, from: Data(Self.document.utf8))
        XCTAssertEqual(document.blocks, [
            .paragraph([.init(text: "There is such thing as "), .init(text: "thickness", em: true), .init(text: ".")]),
            .heading(level: 2, spans: [.init(text: "SORRY TO BUTT IN")]),
            .quote([.init(text: "Nothing could be less true.")]),
            .list(ordered: true, items: [[.init(text: "One")], [.init(text: "Two", href: "https://example.com/two")]]),
            .image(url: URL(string: "https://img.example/a.jpg")!, caption: "A painting"),
            .code("let x = 1"),
            .rule,
        ], "An http image and an unknown kind are dropped")
        XCTAssertEqual(document.creatorImageUrl, "https://api.example/v1/img/x/adam")
        XCTAssertTrue(document.isReadable)
        XCTAssertFalse(document.isPreviewOnly)
        XCTAssertEqual(document.blocks[3].plainText, "One\nTwo")
    }

    func testAnUnavailableAnswerIsNotReadable() throws {
        let json = #"{"itemId":"itm_1","url":"https://example.com","status":"unavailable","reasonCode":"source_access_restricted","blocks":[]}"#
        let document = try JSONDecoder().decode(NextReaderDocument.self, from: Data(json.utf8))
        XCTAssertFalse(document.isReadable)
        XCTAssertEqual(document.reasonCode, "source_access_restricted")
    }

    func testLoadsOnceAndKeepsTheDocumentForTheSession() async throws {
        let store = NextReaderStore(itemID: "itm_1", client: NextBookmarkServer.client())
        await store.load()
        XCTAssertEqual(store.document?.title, "I like 'em thick")
        XCTAssertEqual(NextBookmarkServer.log, [.init("GET", "/v1/items/itm_1/reader")])
        let again = NextReaderStore(itemID: "itm_1", client: NextBookmarkServer.client())
        XCTAssertNotNil(again.document, "A second open shows at once")
        await again.load()
        XCTAssertEqual(NextBookmarkServer.log.count, 1)
    }

    func testNoReaderVersionIsReportedWithItsReason() async throws {
        NextBookmarkServer.reset { _ in
            .json(#"{"itemId":"itm_2","url":"https://example.com","status":"unavailable","reasonCode":"not_an_article","blocks":[]}"#)
        }
        let store = NextReaderStore(itemID: "itm_2", client: NextBookmarkServer.client())
        await store.load()
        XCTAssertEqual(store.phase, .unavailable("not_an_article"))
    }

    func testAFailureCanBeRetried() async throws {
        NextBookmarkServer.reset { _ in .error(500) }
        let store = NextReaderStore(itemID: "itm_3", client: NextBookmarkServer.client())
        await store.load()
        guard case .failed = store.phase else { return XCTFail("Expected a failure, got \(store.phase)") }
        NextBookmarkServer.reset { _ in .json(Self.document) }
        await store.load()
        XCTAssertNotNil(store.document)
    }

    func testOpensWhereTheLastReadingInTheReaderStopped() {
        let client = NextBookmarkServer.client()
        func start(_ progress: NextProgress) -> Double? {
            NextReaderStore(itemID: "itm_x", progress: progress, client: client).startFraction
        }
        XCTAssertEqual(start(NextProgress(position: 0.4, unit: "fraction")), 0.4)
        XCTAssertNil(start(NextProgress(position: 120, unit: "seconds")), "A position in seconds is not the reader's")
        XCTAssertNil(start(NextProgress(position: 0.995, unit: "fraction")), "Read to the end opens at the top")
        XCTAssertNil(start(NextProgress(position: 0.4, unit: "fraction", completedAt: "2026-12-01T00:00:00Z")))
    }

    func testSendsThePositionWhenItHasMovedEnoughAndOnClose() async throws {
        NextBookmarkServer.reset { _ in .json(#"{"position":0.2,"unit":"fraction"}"#) }
        let store = NextReaderStore(itemID: "itm_1", client: NextBookmarkServer.client())
        store.reached(0.02)
        store.reached(0.2)
        store.reached(0.22)
        await store.waitForPendingPosition()
        store.flush()
        await store.waitForPendingPosition()
        // The test server re-serializes bodies with JSONSerialization, which may print 0.2 as
        // 0.20000000000000001, so compare the decoded values rather than the text.
        let log = NextBookmarkServer.log
        XCTAssertEqual(log.map { "\($0.method) \($0.path)" }, Array(repeating: "PATCH /v1/items/itm_1/progress", count: 3))
        let bodies = log.compactMap { request in
            request.body.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        }
        XCTAssertEqual(bodies.compactMap { $0["position"] as? Double }, [0.02, 0.2, 0.22])
        XCTAssertEqual(bodies.compactMap { $0["unit"] as? String }, ["fraction", "fraction", "fraction"])
    }

    func testDeleteRemovesTheItemAndShowsThePageAsGone() async throws {
        NextBookmarkServer.reset { request in
            request.method == "DELETE" ? .json("", status: 204) : .json(NextBookmarkFixture.item(id: "itm_1"))
        }
        let page = NextBookmarkStore(itemID: "itm_1", client: NextBookmarkServer.client())
        await page.load()
        let deleted = await page.deleteItem()
        XCTAssertTrue(deleted)
        XCTAssertEqual(page.phase, .gone)
        XCTAssertTrue(NextBookmarkServer.log.contains(.init("DELETE", "/v1/items/itm_1")))
    }
}
