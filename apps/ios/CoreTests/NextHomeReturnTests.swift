import Foundation
import XCTest
@testable import ZineCore

/// A small `/v1` for Home and the bookmark page together: `/v1/home` with what you have started,
/// open saves by type (newest first, as `apps/api/src/query.ts` orders them), the inbox, one item,
/// the creator lists and the page's two changes.
private final class FakeAccount: @unchecked Sendable {
    struct Item {
        var id: String
        var type: String
        var creator: String
        var status = "saved"
        var archived = false
        var completed = false
        var started = false
        var picture = true
    }

    private let lock = NSLock()
    private var items: [Item]

    init() {
        let types = ["article", "video", "podcast_episode", "post"]
        // Fewer than a page (30), so a reload has nothing further to bring in.
        var items = (0..<24).map { index in
            Item(id: "itm_\(index)", type: types[index % 4], creator: "Maker \(index % 3)",
                 started: index == 6 || index == 9, picture: index % 5 != 2)
        }
        items += (0..<5).map { Item(id: "inb_\($0)", type: "article", creator: "Newsletter", status: "received") }
        self.items = items
    }

    private func json(_ item: Item) -> String {
        let completedAt = item.completed ? #""2026-12-03T10:00:00.000Z""# : "null"
        let position = item.started ? "0.4" : "null"
        let unit = item.started ? #""fraction""# : "null"
        let thumbnail = item.picture ? #","thumbnail":"https://img.example.com/\#(item.id).jpg""# : ""
        let url = item.type == "post" ? "https://x.com/maker/status/\(1000 + (Int(item.id.dropFirst(4)) ?? 0))" : "https://example.com/\(item.id)"
        return #"""
        {"id":"\#(item.id)","status":"\#(item.status)","archived":\#(item.archived),"savedAt":"2026-11-\#(10 + (Int(item.id.dropFirst(4)) ?? 0) % 20)T09:00:00Z",
         "progress":{"position":\#(position),"unit":\#(unit),"completedAt":\#(completedAt)},
         "content":{"url":"\#(url)","type":"\#(item.type)","platform":"web","title":"Title \#(item.id)","creator":{"name":"\#(item.creator)"}\#(thumbnail)}}
        """#
    }

    private func page(_ items: [Item]) -> NextBookmarkServer.Response {
        .json(#"{"items":[\#(items.map(json).joined(separator: ","))],"nextCursor":null}"#)
    }

    func answer(_ request: NextBookmarkServer.Request) -> NextBookmarkServer.Response {
        lock.withLock {
            let parts = request.path.split(separator: "/").map(String.init)
            let query = request.query
            if request.path == "/v1/home" {
                let started = items.filter { $0.started && $0.status == "saved" && !$0.archived && !$0.completed }
                let resume = started.map { #"{"id":"\#($0.id)","savedAt":null,"progress":{"position":0.4,"unit":"fraction","completedAt":null},"content":\#(contentJSON($0))}"# }
                return .json(#"{"sections":[{"id":"resume","kind":"resume","title":"Jump back in","cards":[\#(resume.joined(separator: ","))]}]}"#)
            }
            if request.path == "/v1/items" {
                var list = items
                if let status = query["status"] { list = list.filter { $0.status == status } }
                if let archived = query["archived"] { list = list.filter { String($0.archived) == archived } }
                if let completed = query["completed"] { list = list.filter { String($0.completed) == completed } }
                if let types = query["type"]?.split(separator: ",").map(String.init) { list = list.filter { types.contains($0.type) } }
                if let creator = query["creator"] { list = list.filter { $0.creator == creator } }
                return page(Array(list.prefix(Int(query["limit"] ?? "30") ?? 30)))
            }
            guard parts.count >= 3, let index = items.firstIndex(where: { $0.id == parts[2] }) else { return .error(404) }
            switch (request.method, parts.count == 4 ? parts[3] : "") {
            case ("GET", ""):
                return .json(json(items[index]))
            case ("PATCH", ""):
                if request.body?.contains(#""archived":true"#) == true { items[index].archived = true }
                if request.body?.contains(#""archived":false"#) == true { items[index].archived = false }
                return .json(#"{"id":"\#(items[index].id)","status":"\#(items[index].status)","archived":\#(items[index].archived)}"#)
            case ("PATCH", "progress"):
                items[index].completed = request.body?.contains(#""completed":true"#) == true
                return .json(#"{"position":null,"unit":null,"completedAt":null,"updatedAt":"2026-12-03T10:00:00.000Z"}"#)
            default:
                return .error(404)
            }
        }
    }

    private func contentJSON(_ item: Item) -> String {
        let thumbnail = item.picture ? #","thumbnail":"https://img.example.com/\#(item.id).jpg""# : ""
        return #"{"url":"https://example.com/\#(item.id)","type":"\#(item.type)","title":"Title \#(item.id)","creator":{"name":"\#(item.creator)"}\#(thumbnail)}"#
    }
}

/// New Home → a card → the bookmark page → Back. Home keeps one store per filter for its whole
/// life and loads a store only while it has never loaded (`NextHomeView.load`), so coming back
/// shows the same cards in the same order; only a reload (pull to refresh, Try again) reads the
/// API again, and then only what changed on the server moves.
@MainActor
final class NextHomeReturnTests: XCTestCase {
    private var account: FakeAccount!

    override func setUp() async throws {
        let account = FakeAccount()
        self.account = account
        NextBookmarkServer.reset { account.answer($0) }
    }

    /// What Home does when it appears, the first time or again after Back.
    private func appear(_ stores: [NextHomeStore]) async {
        for store in stores where store.phase == .idle { await store.load() }
    }

    private func shown(_ store: NextHomeStore) -> [String] {
        store.spreads.flatMap { [$0.hero.id] + $0.rows.map(\.id) }
    }

    private var homeReads: Int {
        NextBookmarkServer.log.filter { $0.path == "/v1/home" || ($0.path == "/v1/items" && $0.query["creator"] == nil) }.count
    }

    func testBackFromAPlainOpenShowsTheSameCardsInTheSameOrder() async throws {
        let client = NextBookmarkServer.client()
        let stores = NextContentFilter.allCases.map { NextHomeStore(client: client, filter: $0) }
        await appear(stores)
        let before = stores.map(shown)
        let inboxBefore = stores[0].inboxCards.map(\.id)
        XCTAssertGreaterThan(before[2].count, 4, "Videos has more than one block")
        let reads = homeReads

        // Videos selected, its second block's big card opened.
        let videos = stores[2]
        let page = NextBookmarkStore(itemID: try XCTUnwrap(videos.spreads.dropFirst().first?.hero.id), client: client)
        await page.load()
        XCTAssertTrue(page.siblingsLoaded)

        let elementsBefore = stores.map(\.elements)
        await appear(stores)
        XCTAssertEqual(stores.map(shown), before, "Every page shows the same cards in the same order")
        XCTAssertEqual(stores.map(\.elements), elementsBefore, "The same page elements, ids and order")
        XCTAssertEqual(stores[0].inboxCards.map(\.id), inboxBefore)
        XCTAssertEqual(homeReads, reads, "Coming back reads nothing for Home")
    }

    /// Finishing or un-bookmarking on the page drops exactly that card from every Home page at once
    /// (Erik: once marked complete it should not be on Home), and under "All" reads `/v1/home`
    /// again quietly, never the saves; coming back reads nothing more.
    func testBackAfterAChangeOnThePageShowsAllButThatItem() async throws {
        let client = NextBookmarkServer.client()
        let stores = NextContentFilter.allCases.map { NextHomeStore(client: client, filter: $0) }
        await appear(stores)
        let cardsAtStart = stores.map { $0.cards.map(\.id) }
        let savesReads = { NextBookmarkServer.log.filter { $0.path == "/v1/items" && $0.query["creator"] == nil }.count }
        let homeOnly = { NextBookmarkServer.log.filter { $0.path == "/v1/home" }.count }
        let reads = savesReads()
        let homeReadsBefore = homeOnly()

        let videos = stores[2]
        let finished = try XCTUnwrap(videos.spreads.dropFirst().first?.hero.id)
        let page = NextBookmarkStore(itemID: finished, client: client)
        await page.load()
        await page.setFinished(true)?.value
        let unbookmarked = try XCTUnwrap(videos.spreads.first?.rows.first?.id)
        let other = NextBookmarkStore(itemID: unbookmarked, client: client)
        await other.load()
        await other.setBookmarked(false)?.value

        // Let the quiet Home re-reads land.
        for _ in 0..<50 where homeOnly() < homeReadsBefore + 2 { try await Task.sleep(for: .milliseconds(10)) }
        await appear(stores)
        let gone = { (id: String) in id != finished && id != unbookmarked }
        for (index, store) in stores.enumerated() {
            XCTAssertEqual(store.cards.map(\.id), cardsAtStart[index].filter(gone), "Only the changed cards left \(store.filter)")
        }
        XCTAssertEqual(savesReads(), reads, "The saves are not read again")
        XCTAssertEqual(homeOnly(), homeReadsBefore + 2, "Home is read again once per change, under All only")

        // Pull to refresh agrees: the rest keep their order.
        let cardsBefore = stores.map { $0.cards.map(\.id) }
        for store in stores { await store.load() }
        for (index, store) in stores.enumerated() {
            XCTAssertEqual(store.cards.map(\.id), cardsBefore[index], "\(store.filter)")
        }
        XCTAssertFalse(stores[0].cards.isEmpty)
    }
}
