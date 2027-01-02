import Foundation
import XCTest
@testable import ZineCore

final class NextHomeFeedTests: XCTestCase {
    private func card(
        _ id: String, type: String = "video", thumbnail: String? = "https://img.example/\("x").jpg",
        url: String = "https://www.youtube.com/watch?v=1", position: Double? = nil, unit: String? = nil,
        duration: Double? = 600, status: String = "saved", archived: Bool = false, completedAt: String? = nil
    ) -> NextItem {
        NextItem(
            id: id, status: status, archived: archived, savedAt: "2026-12-01T10:00:00.000Z",
            progress: NextProgress(position: position, unit: unit, completedAt: completedAt),
            content: NextContent(
                url: url, platform: nil, type: type, title: "Title \(id)", creator: NextCreator(name: "Maker"),
                creatorImageUrl: nil, thumbnail: thumbnail, description: nil, summary: nil,
                durationSeconds: duration, preview: nil, readMinutes: nil, threadPosts: nil))
    }

    func testDecodesHomeWithBothCreatorShapesAndMissingOptionalFields() throws {
        let json = #"""
        {"editionId":null,"generatedAt":null,"counts":{"saved":3,"inbox":1,"savedByType":{"video":3}},
         "sections":[{"id":"resume","kind":"resume","title":"Jump back in","cards":[
           {"id":"a","savedAt":"2026-12-01T10:00:00Z","progress":{"position":120,"unit":"seconds","completedAt":null},
            "content":{"url":"https://youtube.com/watch?v=a","platform":"youtube","type":"video","title":"A",
                       "creator":{"name":"Chan"},"durationSeconds":600,"thumbnail":"https://i.ytimg.com/a.jpg"}},
           {"id":"b","savedAt":null,"progress":{"position":null,"unit":null,"completedAt":null},
            "content":{"url":"https://x.com/someone/status/1","type":"post","creator":"Someone","preview":"Hello"}}]}]}
        """#
        let home = try JSONDecoder().decode(NextHome.self, from: Data(json.utf8))
        XCTAssertEqual(home.counts?.inbox, 1)
        let cards = home.sections[0].cards.compactMap(NextCardItem.init)
        XCTAssertEqual(cards.map(\.creator.name), ["Chan", "Someone"])
        XCTAssertEqual(cards[0].progress, 0.2)
        XCTAssertEqual(cards[0].durationMinutes, 10)
        XCTAssertEqual(cards[1].kind, .post)
        XCTAssertNil(cards[1].title, "A post shows its words, not a title")
        XCTAssertEqual(cards[1].body, "Hello")
        XCTAssertEqual(cards[1].creator.handle, "@someone")
    }

    func testAPostsHandleIsItsAuthorsNeverXsPlaceholder() {
        func creator(_ name: String, url: String? = nil, handle: String? = nil) -> NextCardItem.Creator? {
            var item = card("a", type: "post", url: "https://x.com/i/status/1")
            item.content.creator = NextCreator(name: name, url: url)
            item.content.post = handle.map { NextPostFacts(handle: $0) }
            return NextCardItem(item.asHomeCard)?.creator
        }
        XCTAssertEqual(creator("Ray Dalio (@RayDalio)")?.handle, "@RayDalio")
        XCTAssertEqual(creator("Ray Dalio (@RayDalio)")?.name, "Ray Dalio")
        XCTAssertEqual(creator("joel", url: "https://x.com/joelhooks")?.handle, "@joelhooks")
        XCTAssertEqual(creator("Bilgin", handle: "bibryam")?.handle, "@bibryam")
        XCTAssertNil(creator("Bilgin")?.handle)
    }

    func testUnsupportedTypesAndInsecurePicturesAreDropped() {
        XCTAssertNil(NextCardItem(card("a", type: "recipe").asHomeCard))
        let item = NextCardItem(card("b", thumbnail: "http://img.example/b.jpg").asHomeCard)
        XCTAssertNil(item?.pictureURL)
        XCTAssertEqual(NextCardItem(card("c", url: "https://www.example.com/x").asHomeCard)?.title, "Title c")
    }

    func testReadingProgressAsAFractionWithoutLength() {
        let item = NextCardItem(card("a", type: "article", position: 0.4, unit: "seconds", duration: nil).asHomeCard)
        XCTAssertEqual(item?.progress, 0.4)
        XCTAssertNil(NextCardItem(card("b", position: 30, unit: "seconds", completedAt: "2026-12-01T00:00:00Z").asHomeCard)?.progress)
    }

    func testStartedItemsLeadWithPicturesFirstThenOpenSavesWithoutRepeats() {
        let resume = NextHomeSection(id: "resume", kind: "resume", title: "Jump back in", cards: [
            card("r1", thumbnail: nil).asHomeCard, card("r2").asHomeCard,
        ])
        let home = NextHome(editionId: nil, generatedAt: nil, sections: [resume], counts: nil)
        let saves = [card("r2"), card("s1"), card("done", completedAt: "2026-12-01T00:00:00Z"), card("arch", archived: true)]
        XCTAssertEqual(NextHomeFeed.items(home: home, saves: saves, filter: .all).map(\.id), ["r2", "r1", "s1"])
        XCTAssertEqual(NextHomeFeed.items(home: home, saves: saves, filter: .videos).map(\.id), ["r2", "s1"])
    }

    func testSpreadsOfFourPickTheFirstPictureAsTheBigCard() {
        let items = ["a", "b", "c", "d", "e"].enumerated().compactMap { index, id in
            NextCardItem(card(id, thumbnail: index == 1 ? "https://img.example/b.jpg" : nil).asHomeCard)
        }
        let spreads = NextHomeFeed.spreads(items)
        XCTAssertEqual(spreads.map(\.hero.id), ["b", "e"])
        XCTAssertEqual(spreads[0].rows.map(\.id), ["a", "c", "d"])
        XCTAssertEqual(spreads[1].rows, [])
    }

    func testInboxKeepsOnlyWaitingArrivals() {
        let items = [card("in", status: "received"), card("gone", status: "received", archived: true), card("saved")]
        XCTAssertEqual(NextHomeFeed.inbox(items).map(\.id), ["in"])
    }

    func testMissedRailComesFromTheMissedSectionInOrder() throws {
        let json = #"""
        {"sections":[
          {"id":"resume","kind":"resume","title":"Jump back in","cards":[
            {"id":"r","savedAt":null,"progress":{"position":null,"unit":null,"completedAt":null},
             "content":{"url":"https://example.com/r","type":"article","title":"R"}}]},
          {"id":"missed","kind":"missed","title":"Ones you missed","cards":[
            {"id":"m2","savedAt":"2026-03-01T09:00:00Z","progress":{"position":null,"unit":null,"completedAt":null},
             "content":{"url":"https://example.com/m2","type":"article","title":"M2"}},
            {"id":"odd","savedAt":null,"progress":{"position":null,"unit":null,"completedAt":null},
             "content":{"url":"https://example.com/odd","type":"recipe"}},
            {"id":"m1","savedAt":"2026-02-01T09:00:00Z","progress":{"position":null,"unit":null,"completedAt":null},
             "content":{"url":"https://youtube.com/watch?v=m1","type":"video","title":"M1","durationSeconds":300}}]}]}
        """#
        let home = try JSONDecoder().decode(NextHome.self, from: Data(json.utf8))
        XCTAssertEqual(NextHomeFeed.missed(home: home).map(\.id), ["m2", "m1"], "API order, unsupported types dropped")
        XCTAssertEqual(NextHomeFeed.missedTitle(home: home), "Ones you missed")
        XCTAssertEqual(NextHomeFeed.items(home: home, saves: [], filter: .all).map(\.id), ["r"],
                       "The main feed is untouched by the rail")

        let without = NextHome(editionId: nil, generatedAt: nil, sections: [home.sections[0]], counts: nil)
        XCTAssertEqual(NextHomeFeed.missed(home: without), [])
        XCTAssertEqual(NextHomeFeed.missed(home: nil), [])
        var untitled = home
        untitled.sections[1].title = " "
        XCTAssertEqual(NextHomeFeed.missedTitle(home: untitled), "The ones that got away")
        untitled.sections[1].title = "From the past"
        XCTAssertEqual(NextHomeFeed.missedTitle(home: untitled), "From the past")
    }

    func testClientSendsTokenAndQueryAndMapsServiceErrors() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NextAPIStub.self]
        let client = NextAPIClient(
            baseURL: URL(string: "https://next.invalid")!, tokenProvider: { "secret" },
            session: URLSession(configuration: configuration))
        let page = try await client.openSaves(filter: .posts)
        XCTAssertEqual(page.items.map(\.id), ["p"])
        let request = try XCTUnwrap(NextAPIStub.lastRequest)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first { $0.name == "type" }?.value, "post,thread")
        XCTAssertEqual(query.first { $0.name == "archived" }?.value, "false")
        XCTAssertEqual(query.first { $0.name == "include" }?.value, "post", "The Posts page asks for what it draws")
        _ = try await client.openSaves(filter: .articles)
        let articles = try XCTUnwrap(NextAPIStub.lastRequest?.url)
        XCTAssertEqual(URLComponents(url: articles, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "include" }?.value, "readMinutes", "An article's footer says how long it is")
        do {
            _ = try await client.home()
            XCTFail("Expected an error")
        } catch let error as NextAPIError {
            XCTAssertEqual(error, .service(status: 401, code: "invalid_token", message: "Nope", requestID: "req-1"))
        }
    }
}

final class NextHomeStoreTests: XCTestCase {
    func testFooterText() {
        XCTAssertEqual(NextCardFormat.duration(13), "13 min")
        XCTAssertEqual(NextCardFormat.duration(87), "1 h 27 min")
        XCTAssertEqual(NextCardFormat.duration(120), "2 h")
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(NextCardFormat.saved(now.addingTimeInterval(-20), now: now), "Saved just now")
        XCTAssertEqual(NextCardFormat.saved(now.addingTimeInterval(-30 * 60), now: now), "Saved 30m ago")
        XCTAssertEqual(NextCardFormat.saved(now.addingTimeInterval(-2 * 86_400), now: now), "Saved 2d ago")
        let started = NextCardItem(
            id: "a", kind: .video, url: URL(string: "https://a.example")!, title: "A",
            creator: .init(name: "A"), durationMinutes: 40, savedAt: now.addingTimeInterval(-3600), progress: 0.8)
        XCTAssertEqual(NextCardFormat.left(started), "8 min left")
        XCTAssertEqual(NextCardFormat.rest(started, now: now), "Saved 1h ago")
        var unstarted = started
        unstarted.progress = nil
        unstarted.kind = .article
        XCTAssertEqual(NextCardFormat.rest(unstarted, now: now), "40 min read · Saved 1h ago")
    }

    @MainActor
    func testHomeFailureStillShowsSaves() async {
        let store = NextHomeStore(client: Self.stubClient())
        XCTAssertEqual(store.filter, .all)
        await store.load()
        XCTAssertEqual(store.phase, .loaded)
        XCTAssertNil(store.home)
        XCTAssertEqual(store.cards.map(\.id), ["p"])
        XCTAssertFalse(store.showsInboxRail)
        XCTAssertFalse(store.showsMissedRail)
    }

    /// The missed rail comes from the `/v1/home` response the "All" page already loads; only
    /// "All" shows it, and only with at least three cards.
    @MainActor
    func testOnlyAllShowsTheMissedRail() async {
        let card = { (id: String) in
            #"{"id":"\#(id)","savedAt":"2026-03-01T09:00:00Z","progress":{"position":null,"unit":null,"completedAt":null},"content":{"url":"https://example.com/\#(id)","type":"article","title":"\#(id)"}}"#
        }
        NextAPIStub.homeBody = #"{"sections":[{"id":"missed","kind":"missed","title":"Ones you missed","cards":["#
            + ["m1", "m2", "m3"].map(card).joined(separator: ",") + "]}]}"
        defer { NextAPIStub.homeBody = nil }
        let all = NextHomeStore(client: Self.stubClient())
        await all.load()
        XCTAssertEqual(all.missedCards.map(\.id), ["m1", "m2", "m3"])
        XCTAssertEqual(all.missedTitle, "Ones you missed")
        XCTAssertTrue(all.showsMissedRail)
        XCTAssertEqual(all.cards.map(\.id), ["p"], "The rail adds nothing to the feed")

        let articles = NextHomeStore(client: Self.stubClient(), filter: .articles)
        await articles.load()
        XCTAssertEqual(articles.missedCards, [])
        XCTAssertFalse(articles.showsMissedRail)

        NextAPIStub.homeBody = #"{"sections":[{"id":"missed","kind":"missed","title":"Ones you missed","cards":["#
            + ["m1", "m2"].map(card).joined(separator: ",") + "]}]}"
        await all.load()
        XCTAssertEqual(all.missedCards.count, 2)
        XCTAssertFalse(all.showsMissedRail, "Fewer than three is no rail")
    }

    /// Home keeps one store per filter: a format page asks only for its own saves, never Home or
    /// the inbox, and keeps its cards apart from the other pages.
    @MainActor
    func testAFilterPageLoadsOnlyItsOwnSaves() async {
        NextAPIStub.urls = []
        let all = NextHomeStore(client: Self.stubClient())
        let posts = NextHomeStore(client: Self.stubClient(), filter: .posts)
        XCTAssertEqual(posts.phase, .idle, "A page loads when first shown, not when made")
        await posts.load()
        XCTAssertEqual(posts.filter, .posts)
        XCTAssertEqual(posts.phase, .loaded)
        XCTAssertEqual(posts.cards.map(\.id), ["p"])
        XCTAssertEqual(all.phase, .idle)
        XCTAssertTrue(all.cards.isEmpty)
        XCTAssertEqual(NextAPIStub.urls.filter { $0.contains("/v1/home") || $0.contains("status=received") }, [])
        XCTAssertEqual(NextAPIStub.urls.count, 1)
        let query = URLComponents(url: NextAPIStub.lastRequest!.url!, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query?.first { $0.name == "type" }?.value, "post,thread")
    }

    /// Books are grouped by reading state, so one being read shows whatever page it is on.
    @MainActor
    func testTheBooksPageReadsEveryBook() async {
        NextAPIStub.urls = []
        let books = NextHomeStore(client: Self.stubClient(), filter: .books)
        await books.load()
        XCTAssertEqual(books.saves.map(\.id), ["new", "old"])
        XCTAssertNil(books.nextCursor)
        XCTAssertEqual(NextAPIStub.urls.count, 2)
        XCTAssertEqual(
            NextHomeBookSection.sections(books.saves, options: books.options).map(\.title), ["Reading", "Want to read"])
    }

    private static func stubClient() -> NextAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NextAPIStub.self]
        return NextAPIClient(
            baseURL: URL(string: "https://next.invalid")!, tokenProvider: { "t" },
            session: URLSession(configuration: configuration))
    }
}

private final class NextAPIStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var urls: [String] = []
    /// What `/v1/home` answers; without it, a 401.
    nonisolated(unsafe) static var homeBody: String?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "next.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastRequest = request
        Self.urls.append(request.url?.absoluteString ?? "")
        let isHome = request.url?.path == "/v1/home"
        let failsHome = isHome && Self.homeBody == nil
        let isBooks = request.url?.query()?.contains("type=book") == true
        let isSecondPage = request.url?.query()?.contains("cursor=two") == true
        let body = isBooks ? Self.books(second: isSecondPage) : isHome
            ? Self.homeBody ?? #"{"error":{"code":"invalid_token","message":"Nope"}}"#
            : #"{"items":[{"id":"p","status":"saved","archived":false,"savedAt":null,"progress":{"position":null,"unit":null,"completedAt":null},"content":{"url":"https://x.com/a/status/1","type":"post"}}],"nextCursor":null}"#
        let response = HTTPURLResponse(
            url: request.url!, statusCode: failsHome ? 401 : 200, httpVersion: nil,
            headerFields: ["x-request-id": "req-1"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    /// Two pages of one book each; the one being read is on the second.
    private static func books(second: Bool) -> String {
        let started = second ? #""2026-12-01T00:00:00Z""# : "null"
        return #"{"items":[{"id":"\#(second ? "old" : "new")","status":"saved","archived":false,"savedAt":null,"progress":{"position":null,"unit":null,"completedAt":null,"startedAt":\#(started)},"content":{"url":"https://books.example/1","type":"book","title":"A Book"}}],"nextCursor":\#(second ? "null" : #""two""#)}"#
    }
}
