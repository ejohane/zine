import Foundation
import XCTest
@testable import ZineCore

/// `NextItemCache` on its own, and the preview a Home card hands the bookmark page.
@MainActor
final class NextItemCacheTests: XCTestCase {
    /// A Home card as `GET /v1/home` now sends it: with status, archived, description,
    /// publishedAt and `enrichment.fields.thread`.
    static let homeCard = #"""
    {"id":"itm_1","status":"received","archived":false,"savedAt":"2026-11-23T10:00:00.000Z",
     "progress":{"position":120,"unit":"seconds","completedAt":null},
     "content":{"url":"https://example.com/itm_1","platform":"youtube","type":"video","title":"From the card",
       "creator":"Maker","creatorImageUrl":"https://example.com/a.jpg","thumbnail":"https://example.com/t.jpg",
       "durationSeconds":600,"summary":"Zine's words","description":"The creator's words",
       "publishedAt":"2026-11-20T08:00:00.000Z","preview":"Opening"},
     "enrichment":{"fields":{"thread":{"source":"x"}}}}
    """#

    private func decode<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private func item(_ id: String, title: String = "Title", status: String = "saved", archived: Bool = false) throws -> NextItem {
        try decode(NextBookmarkFixture.item(id: id, status: status, archived: archived, title: title))
    }

    // MARK: The card's preview

    func testAHomeCardBecomesAPreviewItem() throws {
        let card: NextHomeCard = try decode(Self.homeCard)
        let preview = NextItem(preview: card)
        XCTAssertEqual(preview.id, "itm_1")
        XCTAssertEqual(preview.status, "received")
        XCTAssertFalse(preview.archived)
        XCTAssertEqual(preview.content.title, "From the card")
        XCTAssertEqual(preview.creatorName, "Maker")
        XCTAssertEqual(preview.content.description, "The creator's words")
        XCTAssertEqual(preview.content.publishedAt, "2026-11-20T08:00:00.000Z")
        XCTAssertEqual(preview.progress.position, 120)
        XCTAssertTrue(preview.hasThread)
        XCTAssertFalse(NextBookmarkChange.isBookmarked(preview), "An inbox card opens unbookmarked")
        // The hero's words come out as they will for the whole item.
        let page = NextBookmarkPage(item: preview, isFinished: false, siblingsLoaded: false, siblingCount: 0)
        XCTAssertEqual(page.title, "From the card")
        XCTAssertEqual(page.left, "8 min")
        XCTAssertEqual(page.about, "The creator's words")
        XCTAssertTrue(page.meta.contains { $0.hasPrefix("Published ") })
        // The card hands it over.
        let cardItem = try XCTUnwrap(NextCardItem(card))
        XCTAssertEqual(cardItem.seed?.card, card)
    }

    /// From a server that does not send the new fields yet: an open save with no conversation,
    /// until the item has been read.
    func testACardWithoutTheNewFieldsIsTakenForAnOpenSave() throws {
        let old = #"{"id":"a","savedAt":null,"progress":{},"content":{"url":"https://example.com/a","type":"article"}}"#
        let preview = NextItem(preview: try decode(old))
        XCTAssertEqual(preview.status, "saved")
        XCTAssertFalse(preview.archived)
        XCTAssertFalse(preview.hasThread)
        // A surprise in the new fields costs nothing.
        let odd = #"{"id":"a","status":7,"archived":"no","enrichment":[1],"progress":{},"content":{"url":"https://example.com/a","type":"article"}}"#
        XCTAssertEqual(NextItem(preview: try decode(odd)).status, "saved")
    }

    /// A list item shown as a card keeps its state on the way back to an item.
    func testAListItemRoundTripsThroughACard() throws {
        let archived = try item("x", status: "saved", archived: true)
        let back = NextItem(preview: archived.asHomeCard)
        XCTAssertTrue(back.archived)
        XCTAssertEqual(back.status, "saved")
    }

    // MARK: Reads and changes

    func testAChangeBeatsAReadThatStartedBeforeIt() throws {
        let cache = NextItemCache(userID: "u", directory: nil)
        let before = cache.beginRead()
        var mine = try item("a")
        mine.archived = true
        cache.changeStarted(mine, isComplete: true)
        let stale = try item("a", title: "Fresh words")
        let shown = cache.accept(stale, readAt: before)
        XCTAssertTrue(shown.archived, "The change's state wins")
        XCTAssertEqual(shown.content.title, "Fresh words", "Everything else is the read's")
        // A read that starts while the change is still being sent loses too.
        let during = cache.beginRead()
        XCTAssertTrue(cache.accept(stale, readAt: during).archived)
        cache.changeFinished("a", item: mine, isComplete: true)
        // A read sent after the change landed is the truth again.
        let after = cache.beginRead()
        var undone = stale
        undone.archived = false
        XCTAssertFalse(cache.accept(undone, readAt: after).archived)
        XCTAssertEqual(cache.item("a")?.archived, false)
    }

    func testAPreviewNeverReplacesTheWholeItem() throws {
        let cache = NextItemCache(userID: "u", directory: nil)
        var whole = try item("a", title: "Whole")
        whole.context = [NextContextEntry(id: "n", text: "Note", origin: "explicit")]
        cache.accept(whole, readAt: cache.beginRead())
        var preview = try item("a", title: "Preview")
        preview.archived = true
        // A change made from a preview page keeps the detail and takes the state.
        cache.changeStarted(preview, isComplete: false)
        let entry = try XCTUnwrap(cache.entry("a"))
        XCTAssertTrue(entry.isComplete)
        XCTAssertEqual(entry.item.context.map(\.text), ["Note"])
        XCTAssertTrue(entry.item.archived)
    }

    func testListsAreKeptAndAdjustedForChanges() throws {
        let cache = NextItemCache(userID: "u", directory: nil)
        let stamp = cache.beginRead()
        var done = try item("s2")
        done.progress.completedAt = "2026-12-01T00:00:00.000Z"
        cache.changeStarted(done, isComplete: true)
        let pages = NextSiblingPages(saved: [try item("s1"), try item("s2")], feed: [], finished: [])
        let kept = cache.acceptSiblings(pages, creator: "Maker", platform: "youtube", readAt: stamp)
        XCTAssertEqual(kept.saved.map(\.id), ["s1"], "Finished since the read left")
        XCTAssertEqual(kept.finished.map(\.id), ["s2"])
        XCTAssertEqual(cache.siblings(creator: "Maker", platform: "youtube"), kept)
        XCTAssertEqual(cache.item("s1")?.id, "s1", "List items are kept as details too")
        XCTAssertNil(cache.siblings(creator: "Other", platform: "youtube"))
        cache.remove("s1")
        XCTAssertNil(cache.item("s1"))
        XCTAssertEqual(cache.siblings(creator: "Maker", platform: "youtube")?.saved.map(\.id), [])
    }

    func testMemoryIsBoundedLeastRecentlyUsedFirst() throws {
        var limits = NextItemCache.Limits()
        limits.items = 10
        let cache = NextItemCache(userID: "u", directory: nil, limits: limits)
        for index in 0..<10 { cache.accept(try item("i\(index)"), readAt: cache.beginRead()) }
        _ = cache.item("i0")  // used again
        cache.accept(try item("i10"), readAt: cache.beginRead())
        XCTAssertNotNil(cache.item("i0"))
        XCTAssertNotNil(cache.item("i10"))
        XCTAssertNil(cache.item("i1"), "The least recently used went first")
        XCTAssertLessThanOrEqual((0...10).filter { cache.entry("i\($0)") != nil }.count, 10)
    }

    // MARK: Disk and sign-out

    func testDiskKeepsItemsPerUserAndSignOutClearsThem() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "next-item-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = NextItemCache(userID: "user_a", directory: directory)
        cache.accept(try item("a", title: "Kept"), readAt: cache.beginRead())
        _ = cache.acceptSiblings(
            NextSiblingPages(saved: [try item("s")], feed: [], finished: []), creator: "Maker", platform: "youtube",
            readAt: cache.beginRead())
        cache.saveNow()
        await cache.waitForDisk()

        let relaunched = NextItemCache(userID: "user_a", directory: directory)
        await relaunched.waitUntilLoaded()
        XCTAssertEqual(relaunched.item("a")?.content.title, "Kept")
        XCTAssertEqual(relaunched.entry("a")?.isComplete, true)
        XCTAssertEqual(relaunched.siblings(creator: "Maker", platform: "youtube")?.saved.map(\.id), ["s"])

        let someoneElse = NextItemCache(userID: "user_b", directory: directory)
        await someoneElse.waitUntilLoaded()
        XCTAssertNil(someoneElse.item("a"), "Another user never sees it")

        relaunched.removeAll()
        XCTAssertNil(relaunched.item("a"))
        await relaunched.waitForDisk()
        let afterSignOut = NextItemCache(userID: "user_a", directory: directory)
        await afterSignOut.waitUntilLoaded()
        XCTAssertNil(afterSignOut.item("a"))
        XCTAssertNil(afterSignOut.siblings(creator: "Maker", platform: "youtube"))
    }

    func testAnItemSurvivesTheDiskRoundTripWhole() throws {
        let full: NextItem = try decode(NextBookmarkFixture.fullItem)
        let again = try JSONDecoder().decode(NextItem.self, from: JSONEncoder().encode(full))
        XCTAssertEqual(again, full)
    }

    // MARK: Prefetch

    func testPrefetchIsBoundedSkipsWhatIsKnownAndRunsTwoAtATime() async throws {
        let counter = InFlight()
        NextBookmarkServer.reset { request in
            counter.started()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) { counter.finished() }
            let id = String(request.path.dropFirst("/v1/items/".count))
            return .json(NextBookmarkFixture.item(id: id), delay: 0.1)
        }
        let cache = NextItemCache(userID: "u", directory: nil)
        cache.accept(try item("p0"), readAt: cache.beginRead())
        let ids = (0..<10).map { "p\($0)" }
        let task = cache.prefetch(ids: ids + ["p1"], using: NextBookmarkServer.client())
        await task?.value
        XCTAssertEqual(Set(NextBookmarkServer.log.map(\.path)), Set((1...6).map { "/v1/items/p\($0)" }), "Six; p0 known")
        XCTAssertEqual(NextBookmarkServer.log.count, 6)
        XCTAssertEqual(Set(NextBookmarkServer.log.prefix(2).map(\.path)), ["/v1/items/p1", "/v1/items/p2"], "In order")
        XCTAssertLessThanOrEqual(counter.most, 2)
        for index in 1...6 { XCTAssertNotNil(cache.item("p\(index)")) }
        XCTAssertNil(cache.item("p7"))
        // Everything known and fresh: nothing to do.
        XCTAssertNil(cache.prefetch(ids: Array(ids.prefix(7)), using: NextBookmarkServer.client()))
    }

    func testPrefetchStopsWhenCancelledOrReplaced() async throws {
        NextBookmarkServer.reset { request in
            .json(NextBookmarkFixture.item(id: String(request.path.dropFirst("/v1/items/".count))), delay: 0.15)
        }
        let cache = NextItemCache(userID: "u", directory: nil)
        let task = cache.prefetch(ids: ["a", "b", "c", "d"], using: NextBookmarkServer.client())
        try await Task.sleep(nanoseconds: 50_000_000)
        cache.cancelPrefetch()
        await task?.value
        XCTAssertEqual(NextBookmarkServer.log.count, 2, "Only the two already sent")
        XCTAssertNil(cache.item("c"))
        // A new batch replaces the old one.
        NextBookmarkServer.reset { request in
            .json(NextBookmarkFixture.item(id: String(request.path.dropFirst("/v1/items/".count))), delay: 0.1)
        }
        let first = cache.prefetch(ids: ["e", "f", "g", "h"], using: NextBookmarkServer.client())
        try await Task.sleep(nanoseconds: 30_000_000)
        let second = cache.prefetch(ids: ["x"], using: NextBookmarkServer.client())
        await first?.value
        await second?.value
        XCTAssertNotNil(cache.item("x"))
        XCTAssertNil(cache.item("g"), "The replaced batch did not go on")
        // A change on its way is never prefetched over.
        cache.changeStarted(try item("y"), isComplete: true)
        NextBookmarkServer.reset { _ in .error(500) }
        XCTAssertNil(cache.prefetch(ids: ["y"], using: NextBookmarkServer.client()))
    }
}

/// Counts requests in flight at once.
private final class InFlight: @unchecked Sendable {
    private let lock = NSLock()
    private var now = 0
    private(set) var most = 0

    func started() { lock.withLock { now += 1; most = max(most, now) } }
    func finished() { lock.withLock { now -= 1 } }
}
