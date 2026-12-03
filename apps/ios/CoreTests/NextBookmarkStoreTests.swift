import Foundation
import XCTest
@testable import ZineCore

/// A tiny in-memory `/v1` for the store: items that change when patched, and sibling lists.
private final class FakeLibrary: @unchecked Sendable {
    struct Item {
        var status = "saved"
        var archived = false
        var completed = false
        var title = "Title"
        var creator: String? = "Maker"
        var platform: String? = "youtube"
        var notes: [String] = []
    }

    private let lock = NSLock()
    private var items: [String: Item] = [:]
    /// Old id → the id it was merged into.
    private var aliases: [String: String] = [:]
    /// `GET /v1/items` answers by `limit` (30 saved, 12 feed or finished, as the store asks).
    var lists: [String: [String]] = [:]
    var listsFail = false
    /// A request ("PATCH /v1/items/x") that answers with this failure instead.
    var failures: [String: NextBookmarkServer.Response] = [:]
    var delay: TimeInterval = 0

    subscript(id: String) -> Item? {
        get { lock.withLock { items[id] } }
        set { lock.withLock { items[id] = newValue } }
    }

    func alias(_ old: String, to new: String) { lock.withLock { aliases[old] = new } }

    func json(_ id: String) -> String? {
        guard let item = self[id] else { return nil }
        var json = NextBookmarkFixture.item(
            id: id, status: item.status, archived: item.archived, completed: item.completed,
            title: item.title, creator: item.creator, platform: item.platform)
        let notes = item.notes.enumerated().map { #"{"id":"ctx_\#($0.offset)","text":"\#($0.element)","origin":"explicit"}"# }
        json = json.replacingOccurrences(of: #""context":[]"#, with: #""context":[\#(notes.joined(separator: ","))]"#)
        return json
    }

    func answer(_ request: NextBookmarkServer.Request) -> NextBookmarkServer.Response {
        if let failure = lock.withLock({ failures["\(request.method) \(request.path)"] }) { return failure }
        var response = route(request)
        response.delay = delay
        return response
    }

    private func route(_ request: NextBookmarkServer.Request) -> NextBookmarkServer.Response {
        let parts = request.path.split(separator: "/").map(String.init)
        if request.path == "/v1/items" {
            if listsFail { return .error(500) }
            let ids = lists[request.query["limit"] ?? ""] ?? []
            let entries = ids.compactMap { json($0) }.joined(separator: ",")
            return .json(#"{"items":[\#(entries)],"nextCursor":null}"#)
        }
        guard parts.count >= 3 else { return .error(404) }
        let id = lock.withLock { aliases[parts[2]] ?? parts[2] }
        guard var item = self[id] else { return .error(404, code: "not_found", message: "Item not found") }
        let body = request.body.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
        switch (request.method, parts.count == 4 ? parts[3] : "") {
        case ("GET", ""):
            break
        case ("PATCH", ""):
            if let status = body["status"] as? String {
                if status != item.status { item.archived = false }
                item.status = status
            }
            if let archived = body["archived"] as? Bool { item.archived = archived }
        case ("PATCH", "progress"):
            if let completed = body["completed"] as? Bool { item.completed = completed }
        case ("POST", "context"):
            item.notes.append(body["text"] as? String ?? "")
            self[id] = item
            return .json(#"{"id":"ctx_new","text":"\#(body["text"] as? String ?? "")","origin":"explicit"}"#, status: 201)
        default:
            return .error(404)
        }
        self[id] = item
        return .json(json(id)!)
    }
}

@MainActor
final class NextBookmarkStoreTests: XCTestCase {
    private var library: FakeLibrary!

    override func setUp() async throws {
        library = FakeLibrary()
        resetLog()
    }

    /// Starts a fresh request log, still answered by the same library.
    private func resetLog() {
        let library = library!
        NextBookmarkServer.reset { library.answer($0) }
    }

    private func store(_ id: String = "itm_1", preloaded: NextItem? = nil) -> NextBookmarkStore {
        NextBookmarkStore(itemID: id, item: preloaded, client: NextBookmarkServer.client())
    }

    private func decoded(_ id: String) throws -> NextItem {
        try JSONDecoder().decode(NextItem.self, from: Data(XCTUnwrap(library.json(id)).utf8))
    }

    private var requests: [String] {
        NextBookmarkServer.log.map { "\($0.method) \($0.path)\($0.body.map { " \($0)" } ?? "")" }
    }

    // MARK: Loading

    func testPreloadedItemShowsAtOnceThenRefreshesWithSiblingsOfTheSameCreator() async throws {
        library["itm_1"] = .init(title: "Old")
        let preloaded = try decoded("itm_1")
        library["itm_1"] = .init(title: "Fresh")
        library["s1"] = .init()
        library["other"] = .init(creator: "Someone else")
        library["f1"] = .init(status: "received")
        library["d1"] = .init(completed: true)
        library.lists = ["30": ["s1", "other", "itm_1"], "12": ["f1", "d1"]]
        let store = store(preloaded: preloaded)
        XCTAssertEqual(store.phase, .loaded)
        XCTAssertEqual(store.item?.content.title, "Old")
        await store.load()
        XCTAssertEqual(store.phase, .loaded)
        XCTAssertEqual(store.item?.content.title, "Fresh")
        XCTAssertTrue(store.siblingsLoaded)
        XCTAssertEqual(store.savedSiblings.map(\.id), ["s1", "itm_1"], "Only exact creator matches are kept")
        XCTAssertEqual(store.feedSiblings.map(\.id), ["f1", "d1"])
        XCTAssertEqual(store.finishedSiblings.map(\.id), ["f1", "d1"])
        let lists = NextBookmarkServer.log.filter { $0.path == "/v1/items" }
        XCTAssertEqual(lists.count, 3, "The refreshed item names the same creator, so the lists are not read twice")
        XCTAssertTrue(lists.allSatisfy { $0.query["creator"] == "Maker" && $0.query["platform"] == "youtube" })
    }

    func testWithoutPreloadTheItemLoadsFirst() async {
        library["itm_1"] = .init()
        let store = store()
        XCTAssertEqual(store.phase, .idle)
        XCTAssertNil(store.item)
        await store.load()
        XCTAssertEqual(store.phase, .loaded)
        XCTAssertEqual(store.item?.id, "itm_1")
        XCTAssertEqual(NextBookmarkServer.log.first?.path, "/v1/items/itm_1")
        XCTAssertTrue(store.siblingsLoaded)
    }

    func testSiblingsSkippedWithoutCreatorOrPlatform() async {
        library["itm_1"] = .init(creator: nil)
        let store = store()
        await store.load()
        XCTAssertFalse(store.siblingsLoaded)
        library["itm_2"] = .init(platform: nil)
        let other = self.store("itm_2")
        await other.load()
        XCTAssertFalse(other.siblingsLoaded)
        XCTAssertFalse(NextBookmarkServer.log.contains { $0.path == "/v1/items" })
    }

    func testSiblingFailureLeavesEmptyLists() async {
        library["itm_1"] = .init()
        library.listsFail = true
        let store = store()
        await store.load()
        XCTAssertEqual(store.phase, .loaded)
        XCTAssertTrue(store.siblingsLoaded)
        XCTAssertEqual(store.savedSiblings + store.feedSiblings + store.finishedSiblings, [])
        XCTAssertNil(store.failure, "The page stands without the list")
    }

    func testMergedItemIdIsAdopted() async throws {
        library["itm_new"] = .init(status: "received")
        library.alias("itm_old", to: "itm_new")
        let store = store("itm_old")
        await store.load()
        XCTAssertEqual(store.itemID, "itm_new")
        XCTAssertEqual(store.item?.id, "itm_new")
        await store.setBookmarked(true)?.value
        XCTAssertTrue(NextBookmarkServer.log.contains { $0.method == "PATCH" && $0.path == "/v1/items/itm_new" })
    }

    func testMissingItemIsGone() async throws {
        for status in [403, 404, 410] {
            library["itm_1"] = .init()
            let preloaded = try decoded("itm_1")
            library.failures = ["GET /v1/items/itm_1": .error(status)]
            let store = store(preloaded: preloaded)
            await store.load()
            XCTAssertEqual(store.phase, .gone, "\(status)")
            XCTAssertNil(store.item)
            XCTAssertNil(store.setBookmarked(true), "Nothing to change on a gone item")
        }
    }

    func testOtherFailuresKeepWhatIsShown() async throws {
        library.failures = ["GET /v1/items/itm_1": .error(500, message: "Broken")]
        let empty = store()
        await empty.load()
        XCTAssertEqual(empty.phase, .failed("Broken · Reference req-9"))

        library["itm_1"] = .init()
        let preloaded = try decoded("itm_1")
        let shown = store(preloaded: preloaded)
        await shown.load()
        XCTAssertEqual(shown.phase, .loaded)
        XCTAssertEqual(shown.item?.id, "itm_1")
        XCTAssertEqual(shown.failure, "Broken · Reference req-9")
    }

    func testAnOlderLoadNeverReplacesANewerOne() async throws {
        library["itm_1"] = .init(title: "First")
        library.delay = 0.3
        let store = store()
        let first = Task { await store.load() }
        while NextBookmarkServer.log.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        library.delay = 0
        library["itm_1"] = .init(title: "Second")
        await store.load()
        XCTAssertEqual(store.item?.content.title, "Second")
        await first.value
        XCTAssertEqual(store.item?.content.title, "Second", "The slow, older answer arrives last and is dropped")
        XCTAssertEqual(store.phase, .loaded)
    }

    // MARK: Toggles

    func testBookmarkShowsAtOnceThenSavesAndRereads() async throws {
        library["itm_1"] = .init(status: "received")
        let store = store(preloaded: try decoded("itm_1"))
        XCTAssertFalse(store.isBookmarked)
        let task = store.setBookmarked(true)
        XCTAssertTrue(store.isBookmarked)
        XCTAssertEqual(store.shownBookmarked, true)
        await task?.value
        XCTAssertNil(store.shownBookmarked)
        XCTAssertTrue(store.isBookmarked)
        XCTAssertEqual(store.item?.status, "saved")
        XCTAssertEqual(requests, ["GET /v1/items/itm_1", #"PATCH /v1/items/itm_1 {"status":"saved"}"#, "GET /v1/items/itm_1"])
    }

    func testUnbookmarkArchivesAndRebookmarkRestores() async throws {
        library["itm_1"] = .init()
        let store = store(preloaded: try decoded("itm_1"))
        library.delay = 0.05
        let off = store.setBookmarked(false)
        let on = store.setBookmarked(true)
        XCTAssertTrue(store.isBookmarked, "The second tap shows at once")
        await off?.value
        XCTAssertEqual(store.shownBookmarked, true, "Still showing the tap while the second change is on its way")
        XCTAssertTrue(store.hasPendingChanges)
        await on?.value
        XCTAssertNil(store.shownBookmarked)
        XCTAssertFalse(store.hasPendingChanges)
        XCTAssertTrue(store.isBookmarked)
        XCTAssertEqual(store.item?.archived, false)
        XCTAssertEqual(requests, [
            "GET /v1/items/itm_1", #"PATCH /v1/items/itm_1 {"archived":true}"#, "GET /v1/items/itm_1",
            "GET /v1/items/itm_1", #"PATCH /v1/items/itm_1 {"archived":false}"#, "GET /v1/items/itm_1",
        ])
    }

    func testNothingIsSentWhenTheItemIsAlreadyThere() async throws {
        library["itm_1"] = .init(status: "received")
        let store = store(preloaded: try decoded("itm_1"))
        library["itm_1"] = .init()  // saved meanwhile, elsewhere
        await store.setBookmarked(true)?.value
        XCTAssertEqual(requests, ["GET /v1/items/itm_1", "GET /v1/items/itm_1"])
        XCTAssertTrue(store.isBookmarked)
    }

    func testAFailedChangeRevertsWithAMessage() async throws {
        library["itm_1"] = .init(status: "received")
        let store = store(preloaded: try decoded("itm_1"))
        library.failures = ["PATCH /v1/items/itm_1": .error(409, message: "Not now")]
        let first = store.setBookmarked(true)
        let second = store.setBookmarked(false)
        await first?.value
        XCTAssertNil(store.shownBookmarked, "A failure clears the override at once")
        XCTAssertFalse(store.isBookmarked)
        XCTAssertEqual(store.failure, "Not now · Reference req-9")
        await second?.value
        XCTAssertFalse(store.isBookmarked)
        XCTAssertEqual(store.item?.status, "received")
    }

    func testFinishedOnlyForSavesAndSendsProgress() async throws {
        library["itm_1"] = .init(status: "received")
        let inbox = store(preloaded: try decoded("itm_1"))
        XCTAssertFalse(inbox.canFinish)
        XCTAssertNil(inbox.setFinished(true))
        XCTAssertTrue(NextBookmarkServer.log.isEmpty)
        inbox.setBookmarked(true)
        XCTAssertTrue(inbox.canFinish, "Allowed once the bookmark is on its way")
        await inbox.waitForPendingChanges()

        resetLog()
        library["itm_2"] = .init()
        let save = store("itm_2", preloaded: try decoded("itm_2"))
        let task = save.setFinished(true)
        XCTAssertTrue(save.isFinished)
        await task?.value
        XCTAssertNil(save.shownFinished)
        XCTAssertTrue(save.isFinished)
        XCTAssertNotNil(save.item?.progress.completedAt)
        XCTAssertEqual(requests, [
            "GET /v1/items/itm_2", #"PATCH /v1/items/itm_2/progress {"completed":true}"#, "GET /v1/items/itm_2",
        ])
    }

    func testAChangeToAGoneItemMarksItGone() async throws {
        library["itm_1"] = .init()
        let store = store(preloaded: try decoded("itm_1"))
        library["itm_1"] = nil
        await store.setFinished(true)?.value
        XCTAssertEqual(store.phase, .gone)
        XCTAssertNotNil(store.failure)
        XCTAssertFalse(store.isFinished)
    }

    // MARK: Sibling actions and notes

    func testSiblingSaveAndFinishReloadTheLists() async throws {
        library["itm_1"] = .init()
        library["f1"] = .init(status: "received")
        library["s1"] = .init()
        library.lists = ["30": ["s1"], "12": ["f1"]]
        let store = store()
        await store.load()
        resetLog()

        let saved = await store.saveSibling(id: "f1")
        XCTAssertTrue(saved)
        XCTAssertEqual(store.notice, "Saved to your Zine.")
        XCTAssertEqual(library["f1"]?.status, "saved")
        let finished = await store.finishSibling(id: "s1")
        XCTAssertTrue(finished)
        XCTAssertEqual(store.notice, "Marked as finished.")
        XCTAssertEqual(library["s1"]?.completed, true)
        let changes = NextBookmarkServer.log.filter { $0.method != "GET" }.map(\.description)
        XCTAssertEqual(changes, [#"PATCH /v1/items/f1 {"status":"saved"}"#, #"PATCH /v1/items/s1/progress {"completed":true}"#])
        XCTAssertEqual(NextBookmarkServer.log.filter { $0.path == "/v1/items" }.count, 6, "Each action reads the three lists again")

        library.failures = ["PATCH /v1/items/f1": .error(500, message: "Nope")]
        let failed = await store.saveSibling(id: "f1")
        XCTAssertFalse(failed)
        XCTAssertEqual(store.failure, "Nope · Reference req-9")
        XCTAssertEqual(store.phase, .loaded, "A sibling's failure does not touch the page")
    }

    func testAddNotePostsThenShowsIt() async throws {
        library["itm_1"] = .init()
        let store = store(preloaded: try decoded("itm_1"))
        let empty = await store.addNote("   ")
        XCTAssertFalse(empty)
        XCTAssertTrue(NextBookmarkServer.log.isEmpty)
        let added = await store.addNote("  Good bit \n")
        XCTAssertTrue(added)
        XCTAssertFalse(store.isSavingNote)
        XCTAssertEqual(store.notice, "Note saved to Zine.")
        XCTAssertEqual(store.item?.context.map(\.text), ["Good bit"])
        XCTAssertEqual(requests, [#"POST /v1/items/itm_1/context {"origin":"explicit","text":"Good bit"}"#, "GET /v1/items/itm_1"])
    }

    func testMessagesMatchTheWeb() {
        XCTAssertEqual(
            NextBookmarkStore.message(NextAPIError.service(status: 401, code: "x", message: "y", requestID: nil)),
            "Your session has ended. Sign out and sign in again.")
        XCTAssertEqual(
            NextBookmarkStore.message(NextAPIError.service(status: 429, code: "x", message: "y", requestID: nil)),
            "Zine is receiving too many requests. Your saves are safe; try again shortly.")
        XCTAssertEqual(
            NextBookmarkStore.message(NextAPIError.transport(path: "/v1", code: -1009, description: "offline")),
            "Could not reach Zine. Check your connection and try again.")
    }
}
