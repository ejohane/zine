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
    /// The answer to every change, sent after the change has been made.
    var changeAnswer: NextBookmarkServer.Response?
    /// Reads of the item fail with this after the first change has been made.
    var readFailureAfterChange: NextBookmarkServer.Response?
    private var changed = false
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

    /// Per request ("GET /v1/items/x", or "GET /v1/items" for the lists), in place of `delay`.
    var delays: [String: TimeInterval] = [:]

    func answer(_ request: NextBookmarkServer.Request) -> NextBookmarkServer.Response {
        if let failure = lock.withLock({ failures["\(request.method) \(request.path)"] }) { return failure }
        // The state when the request arrives, as a server answers what it had then.
        var response = route(request)
        response.delay = lock.withLock { delays["\(request.method) \(request.path)"] } ?? delay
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
        // Changes answer as the API does (see `NextBookmarkFixture`): partial records, not the
        // item. `changeAnswer`, when set, replaces that body after the change has been made.
        let response: NextBookmarkServer.Response
        switch (request.method, parts.count == 4 ? parts[3] : "") {
        case ("GET", ""):
            if let failure = lock.withLock({ changed ? readFailureAfterChange : nil }) { return failure }
            return .json(json(id)!)
        case ("PATCH", ""):
            if let status = body["status"] as? String {
                if status != item.status { item.archived = false }
                item.status = status
            }
            if let archived = body["archived"] as? Bool { item.archived = archived }
            response = .json(#"{"id":"\#(id)","status":"\#(item.status)","archived":\#(item.archived)}"#)
        case ("PATCH", "progress"):
            if let completed = body["completed"] as? Bool { item.completed = completed }
            let completedAt = item.completed ? #""2026-12-04T02:30:15.728Z""# : "null"
            response = .json(#"{"position":null,"unit":null,"completedAt":\#(completedAt),"updatedAt":"2026-12-04T02:30:15.728Z"}"#)
        case ("POST", "context"):
            let text = body["text"] as? String ?? ""
            item.notes.append(text)
            response = .json(
                #"{"id":"ctx_new","text":"\#(text)","origin":"explicit","contributor":"test-client","createdAt":"2026-12-04T02:30:15.734Z"}"#,
                status: 201)
        default:
            return .error(404)
        }
        self[id] = item
        lock.withLock { changed = true }
        if let changeAnswer = lock.withLock({ changeAnswer }) { return changeAnswer }
        return response
    }
}

/// A `/v1` that knows one blog and whether it is followed.
private final class FakeFollows: @unchecked Sendable {
    private let lock = NSLock()
    private var following = false
    private var failing = false
    var fails: Bool {
        get { lock.withLock { failing } }
        set { lock.withLock { failing = newValue } }
    }

    func answer(_ request: NextBookmarkServer.Request) -> NextBookmarkServer.Response {
        lock.withLock {
            if failing { return .error(500) }
            switch (request.method, request.path) {
            case ("GET", "/v1/following/site"):
                let follow = following
                    ? #"{"id":"sub_1","sourceId":"src_1","createdAt":"2026-12-24T00:00:00.000Z"}"# : "null"
                return .json(#"{"subscription":\#(follow)}"#)
            case ("POST", "/v1/sources/follow"):
                following = true
                return .json(
                    #"{"followed":1,"already":0,"failed":0,"results":[{"url":"u","status":"followed","sourceId":"src_1","subscriptionId":"sub_1"}]}"#)
            case ("DELETE", "/v1/subscriptions/sub_1"):
                following = false
                return .json("", status: 204)
            default:
                return .error(404)
            }
        }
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

    // MARK: Following the blog

    func testTheMenuKnowsAndTogglesTheBlogsFollow() async throws {
        let article = NextBookmarkFixture.item(
            id: "itm_1", status: "saved", archived: false, completed: false, title: "Post", creator: "Maker",
            platform: "web"
        ).replacingOccurrences(of: #""type":"video""#, with: #""type":"article""#)
        let item = try JSONDecoder().decode(NextItem.self, from: Data(article.utf8))
        let server = FakeFollows()
        NextBookmarkServer.reset { server.answer($0) }
        let store = store(preloaded: item)
        XCTAssertNotNil(store.followableSite)

        await store.loadSiteFollow()
        XCTAssertNil(store.siteFollow)
        await store.toggleSiteFollow()
        XCTAssertEqual(store.siteFollow?.id, "sub_1")
        XCTAssertNil(store.failure)

        // Opened again, it still says so.
        let again = self.store(preloaded: item)
        await again.loadSiteFollow()
        XCTAssertEqual(again.siteFollow?.id, "sub_1")

        server.fails = true
        await again.toggleSiteFollow()
        XCTAssertEqual(again.siteFollow?.id, "sub_1")
        XCTAssertNotNil(again.failure)
        server.fails = false
        await again.toggleSiteFollow()
        XCTAssertNil(again.siteFollow)
        XCTAssertNotNil(again.notice)
        await store.loadSiteFollow()
        XCTAssertNil(store.siteFollow)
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
        // The second change starts from what the first left; one read once both have landed.
        XCTAssertEqual(requests, [
            "GET /v1/items/itm_1", #"PATCH /v1/items/itm_1 {"archived":true}"#,
            #"PATCH /v1/items/itm_1 {"archived":false}"#, "GET /v1/items/itm_1",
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

    /// A 2xx means the server changed; an answer this build cannot read must not undo the toggle
    /// or report a failure (the owner's "cannot read" report on un-bookmarking).
    func testAChangeAnsweredWithAnUnexpectedBodyStillLands() async throws {
        for answer: NextBookmarkServer.Response in [.json(""), .json("<html>"), .json(#"{"surprise":[1]}"#), .json("", status: 204)] {
            library["itm_1"] = .init()
            library.changeAnswer = answer
            let store = store(preloaded: try decoded("itm_1"))
            await store.setBookmarked(false)?.value
            XCTAssertNil(store.failure, "\(answer.body)")
            XCTAssertFalse(store.isBookmarked)
            XCTAssertEqual(store.item?.archived, true, "Shows what the server now has")
            XCTAssertEqual(library["itm_1"]?.archived, true)
            await store.setFinished(true)?.value
            XCTAssertNil(store.failure)
            XCTAssertTrue(store.isFinished)
            XCTAssertEqual(library["itm_1"]?.completed, true)
            let noted = await store.addNote("Kept")
            XCTAssertTrue(noted)
            XCTAssertEqual(store.item?.context.map(\.text), ["Kept"])
        }
        library.changeAnswer = .json("??")
        library["f1"] = .init(status: "received")
        let saved = await store().saveSibling(id: "f1")
        XCTAssertTrue(saved)
        XCTAssertEqual(library["f1"]?.status, "saved")
    }

    /// When the change landed but reading the item again fails, the page keeps the change it
    /// knows the server made instead of going back to the old state, and reports nothing.
    func testAChangeThatLandedSurvivesAFailedReread() async throws {
        library["itm_1"] = .init()
        library.readFailureAfterChange = .error(503, message: "Busy")
        let store = store(preloaded: try decoded("itm_1"))
        await store.setBookmarked(false)?.value
        XCTAssertNil(store.failure)
        XCTAssertNil(store.shownBookmarked)
        XCTAssertFalse(store.isBookmarked)
        XCTAssertEqual(store.item?.status, "saved")
        XCTAssertEqual(store.item?.archived, true)
        XCTAssertEqual(library["itm_1"]?.archived, true)
        XCTAssertEqual(requests, ["GET /v1/items/itm_1", #"PATCH /v1/items/itm_1 {"archived":true}"#, "GET /v1/items/itm_1"])

        resetLog()
        library["itm_2"] = .init(status: "received")
        let inbox = self.store("itm_2", preloaded: try decoded("itm_2"))
        // Reads already fail after the change above, so this one fails before any change: reported.
        await inbox.setBookmarked(true)?.value
        XCTAssertEqual(inbox.failure, "Busy · Reference req-9")
        XCTAssertFalse(inbox.isBookmarked)
        XCTAssertEqual(library["itm_2"]?.status, "received")
    }

    func testANoteThatLandedIsNotReportedAsFailedWhenTheRereadFails() async throws {
        library["itm_1"] = .init()
        library.readFailureAfterChange = .error(500)
        let store = store(preloaded: try decoded("itm_1"))
        let added = await store.addNote("Once")
        XCTAssertTrue(added, "Not reported as failed, so it is not sent twice")
        XCTAssertNil(store.failure)
        XCTAssertEqual(library["itm_1"]?.notes, ["Once"])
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

    // MARK: Opening from a card, the cache, and toggles without a first read

    /// A Home card's preview: what the card knew draws at once, the item and the lists are read
    /// at the same time, and the whole item replaces the preview.
    func testAPreviewShowsAtOnceAndReadsItemAndListsTogether() async throws {
        library["itm_1"] = .init(title: "Full")
        library["s1"] = .init()
        library.lists = ["30": ["s1"], "12": []]
        library.delays = ["GET /v1/items/itm_1": 0.2]
        let card = try JSONDecoder().decode(NextHomeCard.self, from: Data(NextItemCacheTests.homeCard.utf8))
        let store = NextBookmarkStore(
            itemID: "itm_1", item: NextItem(preview: card), isPreview: true, client: NextBookmarkServer.client())
        XCTAssertEqual(store.phase, .loaded)
        XCTAssertFalse(store.hasDetail)
        XCTAssertEqual(store.item?.content.title, "From the card")
        XCTAssertEqual(store.layout?.page.title, "From the card", "The hero has its words before any read")
        let loading = Task { await store.load() }
        while NextBookmarkServer.log.filter({ $0.path == "/v1/items" }).count < 3 {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertFalse(store.hasDetail, "The lists were asked for while the item was still on its way")
        await loading.value
        XCTAssertTrue(store.hasDetail)
        XCTAssertEqual(store.item?.content.title, "Full")
        XCTAssertEqual(store.savedSiblings.map(\.id), ["s1"])
        XCTAssertEqual(NextBookmarkServer.log.filter { $0.path == "/v1/items" }.count, 3, "Same creator: not read twice")
    }

    /// The page ends the same whichever of the item and the lists answers first.
    func testTheEndStateDoesNotDependOnWhichReadAnswersFirst() async throws {
        var ends: [[String]] = []
        for (itemDelay, listDelay) in [(0.15, 0.0), (0.0, 0.15)] {
            library = FakeLibrary()
            resetLog()
            library["itm_1"] = .init(title: "Full")
            library["s1"] = .init()
            library["f1"] = .init(status: "received")
            library.lists = ["30": ["s1", "itm_1"], "12": ["f1"]]
            library.delays = ["GET /v1/items/itm_1": itemDelay, "GET /v1/items": listDelay]
            let preview = try decoded("itm_1")
            let store = store(preloaded: preview)
            await store.load()
            ends.append([store.item?.content.title ?? "", "\(store.hasDetail)", "\(store.siblingsLoaded)"]
                + (store.layout?.everything.flatMap(\.rows).map { "\($0.key):\($0.id)" } ?? []))
        }
        XCTAssertEqual(ends[0], ends[1])
        XCTAssertEqual(ends[0], ["Full", "true", "true", "saved:s1", "feed:f1"])
    }

    /// Opened again, the page shows the item and its lists from the cache at once, then reads
    /// both again quietly.
    func testReopeningShowsTheCachedPageAtOnceThenRevalidates() async throws {
        let cache = NextItemCache(userID: "u", directory: nil)
        library["itm_1"] = .init(title: "First")
        library["s1"] = .init()
        library.lists = ["30": ["s1"], "12": []]
        let first = NextBookmarkStore(itemID: "itm_1", client: NextBookmarkServer.client(), cache: cache)
        await first.load()
        resetLog()
        library["itm_1"] = .init(title: "Second")
        let again = NextBookmarkStore(itemID: "itm_1", client: NextBookmarkServer.client(), cache: cache)
        XCTAssertEqual(again.phase, .loaded, "No wait")
        XCTAssertTrue(again.hasDetail)
        XCTAssertEqual(again.item?.content.title, "First")
        XCTAssertTrue(again.siblingsLoaded)
        XCTAssertEqual(again.savedSiblings.map(\.id), ["s1"])
        XCTAssertTrue(NextBookmarkServer.log.isEmpty)
        await again.load()
        XCTAssertEqual(again.item?.content.title, "Second")
        XCTAssertEqual(NextBookmarkServer.log.filter { $0.path == "/v1/items/itm_1" }.count, 1)
        XCTAssertEqual(NextBookmarkServer.log.filter { $0.path == "/v1/items" }.count, 3)
        XCTAssertEqual(cache.item("itm_1")?.content.title, "Second")
    }

    /// A toggle on a page that has read the item sends only the change, then one read.
    func testAToggleAfterTheReadSendsOnlyTheChange() async throws {
        library["itm_1"] = .init()
        let store = store()
        await store.load()
        resetLog()
        await store.setBookmarked(false)?.value
        XCTAssertEqual(requests, [#"PATCH /v1/items/itm_1 {"archived":true}"#, "GET /v1/items/itm_1"])
        resetLog()
        await store.setFinished(true)?.value
        XCTAssertEqual(requests, [#"PATCH /v1/items/itm_1/progress {"completed":true}"#, "GET /v1/items/itm_1"])
    }

    /// A toggle tapped while the page's own read is on its way waits for that read instead of
    /// sending another, and still sends nothing when there is nothing to change.
    func testAToggleDuringTheFirstReadUsesThatRead() async throws {
        library["itm_1"] = .init(status: "received")
        library.delays = ["GET /v1/items/itm_1": 0.15]
        let store = store(preloaded: try decoded("itm_1"))
        let loading = Task { await store.load() }
        while NextBookmarkServer.log.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        library.delays = [:]
        let toggled = store.setBookmarked(true)
        XCTAssertTrue(store.isBookmarked)
        await toggled?.value
        await loading.value
        XCTAssertEqual(
            requests.filter {
                !$0.hasPrefix("GET /v1/items ") && $0 != "GET /v1/items" && !$0.hasPrefix("GET /v1/people")
            },
            ["GET /v1/items/itm_1", #"PATCH /v1/items/itm_1 {"status":"saved"}"#, "GET /v1/items/itm_1"],
            "The lists and people aside, one read before the change and one after")
        XCTAssertTrue(store.isBookmarked)
        XCTAssertEqual(store.item?.status, "saved")
    }

    /// A read that was on its way when the user changed the item answers with the old state; it
    /// must neither undo the toggle on the page nor in the cache, and a page opened again while
    /// the change is still being sent shows the change.
    func testAUserChangeBeatsAStaleResponse() async throws {
        let cache = NextItemCache(userID: "u", directory: nil)
        library["itm_1"] = .init()
        let store = NextBookmarkStore(
            itemID: "itm_1", item: try decoded("itm_1"), client: NextBookmarkServer.client(), cache: cache)
        // The read leaves with the item bookmarked and answers late.
        library.delays = ["GET /v1/items/itm_1": 0.2, "PATCH /v1/items/itm_1": 0.3]
        let loading = Task { await store.load() }
        while NextBookmarkServer.log.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        let off = store.setBookmarked(false)
        XCTAssertFalse(store.isBookmarked)
        XCTAssertEqual(cache.item("itm_1")?.archived, true, "Kept at once")
        await loading.value
        XCTAssertFalse(store.isBookmarked, "The stale read did not undo the tap")
        XCTAssertEqual(store.item?.archived, true, "The read is shown with the change over it")
        XCTAssertEqual(cache.item("itm_1")?.archived, true)
        let reopened = NextBookmarkStore(itemID: "itm_1", client: NextBookmarkServer.client(), cache: cache)
        XCTAssertFalse(reopened.isBookmarked, "Opened again while the change is still on its way")
        library.delays = [:]
        await off?.value
        XCTAssertEqual(library["itm_1"]?.archived, true)
        XCTAssertFalse(store.isBookmarked)
        XCTAssertEqual(cache.item("itm_1")?.archived, true)
        await reopened.load()
        XCTAssertFalse(reopened.isBookmarked)
    }

    func testAFailedChangePutsTheCacheBack() async throws {
        let cache = NextItemCache(userID: "u", directory: nil)
        library["itm_1"] = .init()
        let store = NextBookmarkStore(itemID: "itm_1", client: NextBookmarkServer.client(), cache: cache)
        await store.load()
        library.failures = ["PATCH /v1/items/itm_1": .error(500, message: "No")]
        await store.setBookmarked(false)?.value
        XCTAssertTrue(store.isBookmarked)
        XCTAssertEqual(cache.item("itm_1")?.archived, false)
    }

    func testFinishedListsMoveInTheCacheAtOnce() async throws {
        let cache = NextItemCache(userID: "u", directory: nil)
        library["itm_1"] = .init()
        library["itm_2"] = .init()
        library.lists = ["30": ["itm_1", "itm_2"], "12": []]
        let store = NextBookmarkStore(itemID: "itm_1", client: NextBookmarkServer.client(), cache: cache)
        await store.load()
        let task = store.setFinished(true)
        let lists = try XCTUnwrap(cache.siblings(creator: "Maker", platform: "youtube"))
        XCTAssertEqual(lists.saved.map(\.id), ["itm_2"])
        XCTAssertEqual(lists.finished.map(\.id), ["itm_1"])
        await task?.value
        // Another page of the same creator opens with it finished.
        let other = NextBookmarkStore(itemID: "itm_2", client: NextBookmarkServer.client(), cache: cache)
        XCTAssertEqual(other.finishedSiblings.map(\.id), ["itm_1"])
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
