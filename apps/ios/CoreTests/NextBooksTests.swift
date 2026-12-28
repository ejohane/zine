import Foundation
import XCTest
@testable import ZineCore

/// Reading states, the three lists, and the page's changes for a book.
final class NextBooksTests: XCTestCase {
    private let now = NextBookmarkText.parseDate("2026-12-23T12:00:00Z")!
    private let utc = TimeZone(identifier: "UTC")!

    private func book(
        _ id: String, title: String = "A Book", archived: Bool = false, savedAt: String = "2026-12-01T00:00:00Z",
        started: String? = nil, completed: String? = nil, type: String = "book"
    ) -> NextItem {
        NextItem(
            id: id, status: "saved", archived: archived, savedAt: savedAt,
            progress: NextProgress(position: nil, unit: nil, completedAt: completed, startedAt: started),
            content: NextContent(url: "https://books.example/\(id)", type: type, title: title))
    }

    func testAStateIsTheBookmarkAndProgressReadTogether() {
        XCTAssertEqual(NextReadingState.of(book("a")), .want)
        XCTAssertEqual(NextReadingState.of(book("a", started: "2026-12-02T00:00:00Z")), .reading)
        XCTAssertEqual(NextReadingState.of(book("a", started: "2026-12-02T00:00:00Z", completed: "2026-12-09T00:00:00Z")), .read)
        XCTAssertNil(NextReadingState.of(book("a", archived: true)))
    }

    func testATapOnTheCurrentStopGoesOneStepBack() {
        XCTAssertNil(NextReadingState.want.stepBack(wasStarted: false))
        XCTAssertEqual(NextReadingState.reading.stepBack(wasStarted: true), .want)
        XCTAssertEqual(NextReadingState.read.stepBack(wasStarted: true), .reading)
        XCTAssertEqual(NextReadingState.read.stepBack(wasStarted: false), .want)
    }

    func testTheListsAreOrderedByTheirOwnDates() {
        let lists = NextBookLists([
            book("w1", savedAt: "2026-11-01T00:00:00Z"), book("w2", savedAt: "2026-12-01T00:00:00Z"),
            book("r1", started: "2026-11-14T00:00:00Z"), book("r2", started: "2026-12-02T00:00:00Z"),
            book("d1", completed: "2025-11-05T00:00:00Z"), book("d2", completed: "2026-08-05T00:00:00Z"),
            book("d3", completed: "2026-05-05T00:00:00Z"), book("gone", archived: true), book("no", type: "article"),
            book("w1"),
        ], now: now, timeZone: utc)
        XCTAssertEqual(lists.want.map(\.id), ["w2", "w1"])
        XCTAssertEqual(lists.reading.map(\.id), ["r2", "r1"])
        XCTAssertEqual(lists.reading.first?.when, "Reading since 2 Dec")
        XCTAssertEqual(lists.read.map(\.id), ["d2", "d3", "d1"])
        XCTAssertEqual(lists.years.map(\.year), [2026, 2025])
        XCTAssertEqual(lists.years.map { $0.books.count }, [2, 1])
        XCTAssertEqual(lists.shelf.map(\.id).prefix(3), ["r2", "r1", "w2"])
    }

    func testHomesBooksAreWhatIsBeingReadThenWhatWaits() {
        let saves = [
            book("w1", savedAt: "2026-11-01T00:00:00Z"), book("w2", savedAt: "2026-12-01T00:00:00Z"),
            book("r1", started: "2026-11-14T00:00:00Z"), book("d1", completed: "2026-08-05T00:00:00Z"),
            book("gone", archived: true),
        ]
        func outline(_ options: NextHomeListOptions) -> [String] {
            NextHomeBookSection.sections(saves, options: options)
                .map { "\($0.title): \($0.books.map(\.id).joined(separator: " "))" }
        }
        XCTAssertEqual(outline(.standard), ["Reading: r1", "Want to read: w2 w1"])
        XCTAssertEqual(
            outline(NextHomeListOptions(sort: .oldest, showsFinished: true, showsArchived: true)),
            ["Reading: r1", "Want to read: w1 w2", "Read: d1", "Archived: gone"])
        XCTAssertEqual(NextHomeBookSection.sections([], options: .standard), [])
    }

    func testAnAudiobookLinksToSpotifyAndNowhereElse() throws {
        func audiobook(_ json: String) throws -> URL? {
            try JSONDecoder().decode(NextItemBooks.self, from: Data(json.utf8)).audiobook
        }
        let link = "https://open.spotify.com/show/0123456789abcdefghijkl"
        XCTAssertEqual(try audiobook(#"{"books":[],"from":[],"audiobook":"\#(link)"}"#)?.absoluteString, link)
        XCTAssertNil(try audiobook(#"{"books":[],"from":[],"audiobook":null}"#))
        XCTAssertNil(try audiobook(#"{"books":[],"from":[]}"#))
        XCTAssertNil(try audiobook(#"{"audiobook":"https://spotify.example/show/1"}"#))
    }

    func testOnlyAKindleEditionOpensInKindle() {
        let open = "kindle://book?action=open&asin=B079WVJZCH"
        for link in [
            "https://www.amazon.com/dp/B079WVJZCH", "https://amazon.co.uk/Some-Title/dp/b079wvjzch/ref=sr_1_1?tag=x",
            "https://www.amazon.com/gp/product/B079WVJZCH", "https://www.amazon.com/gp/aw/d/B079WVJZCH",
        ] {
            XCTAssertEqual(NextKindle.url(link: link)?.absoluteString, open, link)
            XCTAssertEqual(NextKindle.webURL(link: link)?.absoluteString,
                           "https://read.amazon.com/application/book?action=open&asin=B079WVJZCH", link)
        }
        for link in [
            "https://www.amazon.com/dp/031643650X", "https://amazon.com.evil.example/dp/B079WVJZCH",
            "https://openlibrary.org/works/OL1W", "https://www.amazon.com/dp",
        ] {
            XCTAssertNil(NextKindle.url(link: link), link)
            XCTAssertNil(NextKindle.webURL(link: link), link)
        }
        for link in [open, "https://read.amazon.com/application/book?action=open&asin=B079WVJZCH"] {
            XCTAssertTrue(NextKindle.opens(URL(string: link)!), link)
        }
        for link in ["https://www.amazon.com/dp/B079WVJZCH", "https://open.spotify.com/episode/1"] {
            XCTAssertFalse(NextKindle.opens(URL(string: link)!), link)
        }
        XCTAssertEqual(
            NextKindle.search(title: "1493: Uncovering the New World", author: "Charles C. Mann & Co")?.absoluteString,
            "https://www.amazon.com/s?k=1493%20Charles%20C.%20Mann%20%26%20Co&i=digital-text")
    }

    func testASubtitleIsLeftOffUnderACover() {
        XCTAssertEqual(NextBookText.shortTitle("Billion Dollar Whale: The Man Who Fooled Wall Street"), "Billion Dollar Whale")
        XCTAssertEqual(NextBookText.shortTitle("Dune"), "Dune")
        XCTAssertEqual(NextBookText.shortTitle("It: A Novel"), "It: A Novel")
    }

    func testTheFactsFollowATapBeforeTheServerHasDatedIt() {
        let reading = book("a", started: "2026-12-02T12:00:00Z")
        func facts(_ state: NextReadingState?) -> [String] {
            NextBookText.facts(reading, state: state, source: "books.example", now: now)
        }
        XCTAssertEqual(facts(.reading), ["Book", "Reading since 2 Dec"])
        XCTAssertEqual(facts(.read), ["Book", "Read 23 Dec"])
        XCTAssertEqual(facts(.want), ["Book", "books.example"])
        XCTAssertEqual(facts(nil), ["Book", "books.example"])
    }

    func testCoversFillThePagesWidthAtEverySize() {
        for width: CGFloat in [343, 375, 393, 430, 604, 811, 859, 1032] {
            let grid = NextBookGrid(width: width)
            XCTAssertGreaterThanOrEqual(grid.columns, 3)
            let used = grid.coverWidth * CGFloat(grid.columns) + grid.gap * CGFloat(grid.columns - 1)
            XCTAssertLessThanOrEqual(used, grid.content)
            XCTAssertGreaterThan(used, grid.content - CGFloat(grid.columns))
        }
    }

    func testAStartedBookIsInProgress() {
        XCTAssertTrue(NextLibraryShelf.inProgress.keeps(book("a", started: "2026-12-02T00:00:00Z")))
        XCTAssertFalse(NextLibraryShelf.inProgress.keeps(book("a")))
    }

    func testTheBooksAnswerDropsWhatItCannotRead() throws {
        let answer = try JSONDecoder().decode(NextItemBooks.self, from: Data(#"""
        {"status":"ready","books":[{"id":"apple:1","title":"Dune","author":"Frank Herbert","state":"want","itemId":"itm_1"},{"id":"apple:2"},{"id":"apple:3","title":"New","state":"later"}],
         "from":[{"itemId":"itm_9","title":"A list","creator":"Boyan Slat","type":"post","platform":"x"}]}
        """#.utf8))
        XCTAssertEqual(answer.books.map(\.id), ["apple:1", "apple:3"])
        XCTAssertEqual(answer.books.map(\.state), [.want, nil])
        XCTAssertEqual(answer.from.first?.line, "Boyan Slat · X")
    }

    // MARK: The page

    func testBooksLeadBesideAnArticleAndGoBelowAVideo() {
        let named = NextItemBooks(books: [NextBook(id: "apple:1", title: "Dune")])
        func page(_ type: String, _ books: NextItemBooks, beside: [NextBook] = []) -> NextBookmarkPage {
            NextBookmarkLayout(
                item: book("a", type: type), isFinished: false, siblingsLoaded: true, saved: [], feed: [], finished: [],
                books: books, booksBeside: beside).page
        }
        XCTAssertEqual(page("article", named).sideSections.first, .books)
        XCTAssertFalse(page("article", named).bandSections.contains(.books))
        XCTAssertEqual(page("post", named).sideSections, [.post, .postLinks, .books])
        XCTAssertEqual(page("video", named).bandSections.first, .books)
        let source = NextItemBooks(from: [NextBookSource(itemId: "itm_9")])
        XCTAssertEqual(page("book", source, beside: named.books).sideSections, [.cameFrom])
        XCTAssertEqual(page("book", source, beside: named.books).bandSections.first, .booksBeside)
        XCTAssertFalse(page("article", NextItemBooks()).sideSections.contains(.books))
    }

    @MainActor
    func testMovingABookSendsItsProgressAndSavesItFirstWhenPutAway() async throws {
        let shelf = FakeShelf(book("itm_1", archived: true))
        NextBookmarkServer.reset { shelf.answer($0) }
        let store = NextBookmarkStore(itemID: "itm_1", client: NextBookmarkServer.client())
        await store.load()
        XCTAssertNil(store.readingState)

        store.tapReading(.reading)
        XCTAssertEqual(store.readingState, .reading, "Shown at once")
        XCTAssertTrue(store.isBookmarked)
        await store.waitForPendingChanges()
        XCTAssertEqual(store.readingState, .reading)
        XCTAssertEqual(shelf.changes, [
            #"PATCH /v1/items/itm_1 {"archived":false}"#,
            #"PATCH /v1/items/itm_1/progress {"completed":false,"started":true}"#,
        ])

        store.tapReading(.read)
        await store.waitForPendingChanges()
        XCTAssertTrue(store.isFinished)
        XCTAssertEqual(shelf.changes.last, #"PATCH /v1/items/itm_1/progress {"completed":true}"#)

        store.tapReading(.read)
        await store.waitForPendingChanges()
        XCTAssertEqual(store.readingState, .reading, "One step back")
        store.tapReading(.reading)
        await store.waitForPendingChanges()
        XCTAssertEqual(store.readingState, .want)
        XCTAssertNil(shelf.item.progress.startedAt)
        store.tapReading(.want)
        await store.waitForPendingChanges()
        XCTAssertNil(store.readingState)
        XCTAssertTrue(shelf.item.archived)
    }

    @MainActor
    func testOpeningAWaitingBookToReadStartsIt() async throws {
        let shelf = FakeShelf(book("itm_1"))
        NextBookmarkServer.reset { shelf.answer($0) }
        let store = NextBookmarkStore(itemID: "itm_1", client: NextBookmarkServer.client())
        await store.load()
        store.openedToRead()
        await store.waitForPendingChanges()
        XCTAssertEqual(store.readingState, .reading)

        // Opened again while reading, or once read, it stays where it is.
        let changes = shelf.changes.count
        store.openedToRead()
        await store.waitForPendingChanges()
        XCTAssertEqual(shelf.changes.count, changes)
        store.tapReading(.read)
        await store.waitForPendingChanges()
        store.openedToRead()
        await store.waitForPendingChanges()
        XCTAssertEqual(store.readingState, .read)
    }

    @MainActor
    func testAFailedMoveGoesBackAndSaysWhy() async throws {
        let shelf = FakeShelf(book("itm_1"))
        NextBookmarkServer.reset { shelf.answer($0) }
        let store = NextBookmarkStore(itemID: "itm_1", client: NextBookmarkServer.client())
        await store.load()
        shelf.fails = true
        store.tapReading(.read)
        XCTAssertEqual(store.readingState, .read)
        await store.waitForPendingChanges()
        XCTAssertEqual(store.readingState, .want)
        XCTAssertNotNil(store.failure)
    }

    @MainActor
    func testAddingANamedBookRemembersTheSaveAndShowsWhereItIs() async throws {
        let shelf = FakeShelf(book("itm_1", type: "article"))
        NextBookmarkServer.reset { shelf.answer($0) }
        let store = NextBookmarkStore(itemID: "itm_1", client: NextBookmarkServer.client())
        await store.load()
        await store.loadBooks()
        let found = try XCTUnwrap(store.books.books.first)
        XCTAssertNil(found.state)
        let added = await store.addBook(found, .want)
        XCTAssertTrue(added)
        XCTAssertEqual(store.books.books.first?.state, .want)
        XCTAssertEqual(store.books.books.first?.itemId, "itm_2")
        XCTAssertEqual(shelf.changes, [#"POST /v1/books {"bookId":"apple:1","fromItemId":"itm_1","state":"want"}"#])
    }
}

/// One item that changes as the API changes it, and one book the catalogue knows.
private final class FakeShelf: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: NextItem
    private var log: [String] = []
    private var failing = false

    init(_ item: NextItem) { kept = item }

    var item: NextItem { lock.withLock { kept } }
    var changes: [String] { lock.withLock { log } }
    var fails: Bool {
        get { lock.withLock { failing } }
        set { lock.withLock { failing = newValue } }
    }

    func answer(_ request: NextBookmarkServer.Request) -> NextBookmarkServer.Response {
        lock.withLock {
            if request.method != "GET" {
                if failing { return .error(500) }
                log.append("\(request.method) \(request.path)\(request.body.map { " \($0)" } ?? "")")
            }
            let body = request.body.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
            switch (request.method, request.path) {
            case ("GET", "/v1/items/itm_1"):
                return .json(String(decoding: (try? JSONEncoder().encode(kept)) ?? Data(), as: UTF8.self))
            case ("GET", "/v1/items/itm_1/books"):
                return .json(#"{"status":"ready","books":[{"id":"apple:1","title":"Dune","itemId":null,"state":null}],"from":[]}"#)
            case ("POST", "/v1/books"):
                return .json(#"{"itemId":"itm_2","created":true,"state":"want"}"#, status: 201)
            case ("PATCH", "/v1/items/itm_1"):
                if let archived = body["archived"] as? Bool { kept.archived = archived }
                return .json("{}")
            case ("PATCH", "/v1/items/itm_1/progress"):
                let at = "2026-12-23T10:00:00.000Z"
                if let started = body["started"] as? Bool {
                    kept.progress.startedAt = started ? kept.progress.startedAt ?? at : nil
                }
                if let completed = body["completed"] as? Bool { kept.progress.completedAt = completed ? at : nil }
                return .json("{}")
            default:
                return .json(#"{"items":[],"nextCursor":null}"#)
            }
        }
    }
}
