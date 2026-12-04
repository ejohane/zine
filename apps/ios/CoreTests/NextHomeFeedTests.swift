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
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "next.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastRequest = request
        Self.urls.append(request.url?.absoluteString ?? "")
        let isHome = request.url?.path == "/v1/home"
        let body = isHome
            ? #"{"error":{"code":"invalid_token","message":"Nope"}}"#
            : #"{"items":[{"id":"p","status":"saved","archived":false,"savedAt":null,"progress":{"position":null,"unit":null,"completedAt":null},"content":{"url":"https://x.com/a/status/1","type":"post"}}],"nextCursor":null}"#
        let response = HTTPURLResponse(
            url: request.url!, statusCode: isHome ? 401 : 200, httpVersion: nil,
            headerFields: ["x-request-id": "req-1"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
