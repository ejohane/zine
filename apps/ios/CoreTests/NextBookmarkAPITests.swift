import Foundation
import XCTest
@testable import ZineCore

final class NextBookmarkAPITests: XCTestCase {
    override func setUp() {
        super.setUp()
        NextBookmarkServer.reset { _ in .json(NextBookmarkFixture.item(id: "itm_1")) }
    }

    // MARK: Decoding

    func testDecodesAFullItemLeniently() throws {
        let item = try JSONDecoder().decode(NextItem.self, from: Data(NextBookmarkFixture.fullItem.utf8))
        XCTAssertEqual(item.id, "itm_full")
        XCTAssertEqual(item.content.id, "cnt_1")
        XCTAssertEqual(item.content.creator, NextCreator(name: "Lex Fridman", url: "https://www.youtube.com/@lexfridman"))
        XCTAssertEqual(item.creatorName, "Lex Fridman")
        XCTAssertEqual(item.content.source, NextSource(name: "Lex Fridman Podcast", url: "https://www.youtube.com/@lexfridman", kind: "channel"))
        XCTAssertEqual(item.content.chapters, [
            NextChapter(startSeconds: 0, title: "Introduction"), NextChapter(startSeconds: 244, title: "Origins"),
        ], "A malformed chapter is dropped, not fatal")
        XCTAssertEqual(item.content.entities, [NextEntity(name: "OpenAI", kind: "organization"), NextEntity(name: "Sam", kind: nil)])
        XCTAssertEqual(item.content.topics, ["ai", "startups"])
        XCTAssertEqual(item.content.publishedAt, "2026-11-20T12:00:00.000Z")
        XCTAssertEqual(item.context.map(\.text), ["Watch the part about chips"])
        XCTAssertEqual(item.context.first?.origin, "explicit")
        XCTAssertEqual(item.occurrences, [
            NextOccurrence(id: "occ_1", route: "subscription", subscriptionId: "sub_1", createdAt: "2026-11-20T13:00:00.000Z"),
        ])
        XCTAssertEqual(item.enrichment.fields, ["title", "creator", "thread"])
        XCTAssertTrue(item.hasThread)
        XCTAssertEqual(item.enrichment.components.first?.status, "complete")
    }

    func testOddEnrichmentValuesDoNotFailTheItem() throws {
        let json = #"""
        {"id":"x","status":"received","archived":false,"savedAt":null,
         "progress":{"position":null,"unit":null,"completedAt":null},
         "content":{"url":"https://example.com/a","type":"article","platform":"web",
                    "chapters":"none","entities":{"a":1},"topics":["ok",3],"source":"Example","publishedAt":17},
         "context":"nope","occurrences":[{"route":"save"},{"nothing":true}],"enrichment":{"fields":[]}}
        """#
        let item = try JSONDecoder().decode(NextItem.self, from: Data(json.utf8))
        XCTAssertNil(item.content.chapters)
        XCTAssertNil(item.content.entities)
        XCTAssertEqual(item.content.topics, ["ok"])
        XCTAssertNil(item.content.source)
        XCTAssertNil(item.content.publishedAt)
        XCTAssertEqual(item.context, [])
        XCTAssertEqual(item.occurrences.map(\.route), ["save"])
        XCTAssertFalse(item.hasThread)
        XCTAssertNil(item.creatorName)
    }

    func testHomeCardsStillDecodeWithoutTheNewFields() throws {
        let json = #"""
        {"editionId":"e","generatedAt":null,"sections":[{"id":"recent","kind":"recent","title":"Recent","cards":[
          {"id":"a","savedAt":null,"progress":{"position":null,"unit":null,"completedAt":null},
           "content":{"url":"https://x.com/a/status/1","type":"post","creator":"Someone","preview":"Hi","threadPosts":3}}]}]}
        """#
        let home = try JSONDecoder().decode(NextHome.self, from: Data(json.utf8))
        let content = home.sections[0].cards[0].content
        XCTAssertEqual(content.creator?.name, "Someone")
        XCTAssertNil(content.creator?.url)
        XCTAssertEqual(content.threadPosts, 3)
        XCTAssertNil(content.chapters)
    }

    // MARK: Requests

    func testItemReadsOneItemWithItsIdEncoded() async throws {
        _ = try await NextBookmarkServer.client().item(id: "itm_1")
        XCTAssertEqual(NextBookmarkServer.log, [.init("GET", "/v1/items/itm_1")])
        _ = try await NextBookmarkServer.client().item(id: "a/b c")
        XCTAssertEqual(NextBookmarkServer.log.last?.rawPath, "/v1/items/a%2Fb%20c")
    }

    func testSiblingsAskForTheWebsThreeLists() async throws {
        NextBookmarkServer.reset { request in
            .json(#"{"items":[\#(NextBookmarkFixture.item(id: "s-" + (request.query["limit"] ?? "")))],"nextCursor":null}"#)
        }
        let pages = try await NextBookmarkServer.client().siblings(creator: "A+B & C", platform: "youtube")
        XCTAssertEqual(pages.saved.map(\.id), ["s-30"])
        XCTAssertEqual(pages.feed.map(\.id), ["s-12"])
        let queries = Set(NextBookmarkServer.log.map(\.query))
        XCTAssertEqual(queries, [
            ["creator": "A+B & C", "platform": "youtube", "limit": "30", "completed": "false", "archived": "false"],
            ["creator": "A+B & C", "platform": "youtube", "limit": "12", "status": "received"],
            ["creator": "A+B & C", "platform": "youtube", "limit": "12", "completed": "true"],
        ])
        XCTAssertTrue(NextBookmarkServer.log.allSatisfy { $0.method == "GET" && $0.path == "/v1/items" })
        XCTAssertTrue(
            NextBookmarkServer.log[0].rawQuery.contains("creator=A%2BB%20%26%20C"),
            "A + in a value must not arrive as a space")
    }

    func testURLLookupTriesSavesThenTheInbox() async throws {
        NextBookmarkServer.reset { request in
            request.query["status"] == "received"
                ? .json(#"{"items":[\#(NextBookmarkFixture.item(id: "inbox", status: "received"))],"nextCursor":null}"#)
                : .json(#"{"items":[],"nextCursor":null}"#)
        }
        let url = "https://www.youtube.com/watch?v=abcdefghijk&t=10"
        let found = try await NextBookmarkServer.client().item(matchingURL: url)
        XCTAssertEqual(found?.id, "inbox")
        XCTAssertEqual(NextBookmarkServer.log.map(\.query), [
            ["url": url, "status": "saved", "limit": "1"],
            ["url": url, "status": "received", "limit": "1"],
        ])

        NextBookmarkServer.reset { _ in .json(#"{"items":[\#(NextBookmarkFixture.item(id: "saved"))],"nextCursor":null}"#) }
        let saved = try await NextBookmarkServer.client().item(matchingURL: url)
        XCTAssertEqual(saved?.id, "saved")
        XCTAssertEqual(NextBookmarkServer.log.count, 1)

        NextBookmarkServer.reset { _ in .json(#"{"items":[],"nextCursor":null}"#) }
        let none = try await NextBookmarkServer.client().item(matchingURL: url)
        XCTAssertNil(none)

        NextBookmarkServer.reset { _ in .error(422, code: "unsafe_url") }
        let unsafe = try await NextBookmarkServer.client().item(matchingURL: "http://localhost/x")
        XCTAssertNil(unsafe, "A link the server cannot identify matches nothing")
        XCTAssertEqual(NextBookmarkServer.log.count, 1)
    }

    func testChangesSendExactBodies() async throws {
        NextBookmarkServer.reset(NextBookmarkFixture.realChangeAnswers)
        let client = NextBookmarkServer.client()
        try await client.setStatusSaved(itemID: "itm_1")
        try await client.setArchived(itemID: "itm_1", true)
        try await client.setArchived(itemID: "itm_1", false)
        try await client.setCompleted(itemID: "itm_1", true)
        try await client.addNote(itemID: "itm_1", text: "Good bit")
        XCTAssertEqual(NextBookmarkServer.allRequests, [
            .init("PATCH", "/v1/items/itm_1", body: #"{"status":"saved"}"#),
            .init("PATCH", "/v1/items/itm_1", body: #"{"archived":true}"#),
            .init("PATCH", "/v1/items/itm_1", body: #"{"archived":false}"#),
            .init("PATCH", "/v1/items/itm_1/progress", body: #"{"completed":true}"#),
            .init("POST", "/v1/items/itm_1/context", body: #"{"origin":"explicit","text":"Good bit"}"#),
        ])
        XCTAssertTrue(NextBookmarkServer.allRequests.allSatisfy { $0.contentType == "application/json" })
    }

    /// The owner's report: un-bookmarking said "Zine sent a response this version of the app cannot
    /// read" because the client decoded the PATCH answer as a whole item. It is not one.
    func testTheAPIsChangeAnswersAreNotItems() throws {
        for answer in [NextBookmarkFixture.patchArchived, NextBookmarkFixture.patchSaved, NextBookmarkFixture.progressCompleted] {
            XCTAssertThrowsError(try JSONDecoder().decode(NextItem.self, from: Data(answer.utf8)), answer)
        }
        let progress = try JSONDecoder().decode(NextProgress.self, from: Data(NextBookmarkFixture.progressCompleted.utf8))
        XCTAssertEqual(progress.completedAt, "2026-12-04T02:30:15.728Z")
        let cleared = try JSONDecoder().decode(NextProgress.self, from: Data(NextBookmarkFixture.progressCleared.utf8))
        XCTAssertNil(cleared.completedAt)
        let note = try JSONDecoder().decode(NextContextEntry.self, from: Data(NextBookmarkFixture.noteCreated.utf8))
        XCTAssertEqual(note, NextContextEntry(
            id: "ctx_748e8acf2b594b32a0edb5c12248b335", text: "A note of my own", origin: "explicit",
            contributor: "test-client", createdAt: "2026-12-04T02:30:15.734Z"))
    }

    func testEveryChangeSucceedsOnTheAPIsRealAnswer() async throws {
        NextBookmarkServer.reset(NextBookmarkFixture.realChangeAnswers)
        let client = NextBookmarkServer.client()
        try await client.patchItem(id: "itm_1", NextItemPatch(archived: true))
        try await client.setStatusSaved(itemID: "itm_1")
        try await client.setArchived(itemID: "itm_1", false)
        try await client.setCompleted(itemID: "itm_1", true)
        try await client.setCompleted(itemID: "itm_1", false)
        try await client.addNote(itemID: "itm_1", text: "A note of my own")
        XCTAssertEqual(NextBookmarkServer.log.count, 6)
    }

    func testAChangeWithA2xxStatusLandsWhateverItsBody() async throws {
        for (status, body) in [(200, ""), (200, "not json"), (200, #"{"unexpected":true}"#), (204, ""), (201, "[]")] {
            NextBookmarkServer.reset { _ in .json(body, status: status) }
            let client = NextBookmarkServer.client()
            try await client.setArchived(itemID: "itm_1", true)
            try await client.setCompleted(itemID: "itm_1", true)
            try await client.addNote(itemID: "itm_1", text: "x")
        }
    }

    func testARejectedChangeStillFails() async throws {
        // `{}` is rejected by `patchItemSchema`; this is the API's real 422 body for it.
        NextBookmarkServer.reset { _ in .json(NextBookmarkFixture.validationError, status: 422) }
        do {
            try await NextBookmarkServer.client().setArchived(itemID: "itm_1", true)
            XCTFail("Expected an error")
        } catch let NextAPIError.service(status, code, message, requestID) {
            XCTAssertEqual(status, 422)
            XCTAssertEqual(code, "validation_error")
            XCTAssertEqual(message, "Invalid request")
            XCTAssertEqual(requestID, "req-9")
        }
    }

    func testMaterialDecodesTheValueAsTheCallersType() async throws {
        struct Thread: Decodable, Equatable {
            struct Post: Decodable, Equatable { var id: String; var text: String? }
            var selectedId: String?
            var posts: [Post]
        }
        NextBookmarkServer.reset { _ in
            .json(#"{"field":"thread","value":{"selectedId":"2","posts":[{"id":"1","text":"a"},{"id":"2"}]},"provenance":{"method":"x_api"}}"#)
        }
        let thread: Thread = try await NextBookmarkServer.client().material(itemID: "itm_1", field: "thread")
        XCTAssertEqual(thread, Thread(selectedId: "2", posts: [.init(id: "1", text: "a"), .init(id: "2", text: nil)]))
        XCTAssertEqual(NextBookmarkServer.log, [.init("GET", "/v1/items/itm_1/thread")])

        NextBookmarkServer.reset { _ in .error(404, code: "material_unavailable") }
        do {
            _ = try await NextBookmarkServer.client().material(itemID: "itm_1", field: "thread", as: Thread.self)
            XCTFail("Expected an error")
        } catch let NextAPIError.service(status, code, _, _) {
            XCTAssertEqual(status, 404)
            XCTAssertEqual(code, "material_unavailable")
        }
    }

    // MARK: Rules

    func testTheBookmarkToggle() {
        // As `bookmark.test.ts` ("the bookmark toggle").
        let inbox = (status: "received", archived: false)
        let save = (status: "saved", archived: false)
        let archived = (status: "saved", archived: true)
        XCTAssertEqual([inbox, save, archived].map { NextBookmarkChange.isBookmarked(status: $0.status, archived: $0.archived) }, [false, true, false])
        XCTAssertEqual(NextBookmarkChange.change(status: inbox.status, archived: inbox.archived, on: true), NextItemPatch(status: "saved"))
        XCTAssertEqual(NextBookmarkChange.change(status: archived.status, archived: archived.archived, on: true), NextItemPatch(archived: false))
        XCTAssertEqual(NextBookmarkChange.change(status: save.status, archived: save.archived, on: false), NextItemPatch(archived: true))
        XCTAssertNil(NextBookmarkChange.change(status: save.status, archived: save.archived, on: true))
        XCTAssertNil(NextBookmarkChange.change(status: inbox.status, archived: inbox.archived, on: false))
        XCTAssertNil(NextBookmarkChange.change(status: archived.status, archived: archived.archived, on: false))
    }

    func testPageColourOnlyCountsWithThePageOn() {
        XCTAssertEqual(NextBookmarkPreference.key, "zine.nextBookmark.enabled")
        XCTAssertEqual(NextBookmarkPreference.pageColourKey, "zine.nextBookmark.pageColour")
        XCTAssertTrue(NextBookmarkPreference.pageColourDefault, "The page takes its artwork's colour unless turned off")
        XCTAssertTrue(NextBookmarkPreference.usesPageColour(pageEnabled: true, colourEnabled: true))
        XCTAssertFalse(NextBookmarkPreference.usesPageColour(pageEnabled: true, colourEnabled: false))
        XCTAssertFalse(NextBookmarkPreference.usesPageColour(pageEnabled: false, colourEnabled: true))
        XCTAssertFalse(NextBookmarkPreference.usesPageColour(pageEnabled: false, colourEnabled: false))
    }
}

// MARK: - Test server

/// Answers requests to `https://bookmark.invalid` from a handler and records each one.
final class NextBookmarkServer: URLProtocol, @unchecked Sendable {
    struct Request: Hashable, CustomStringConvertible {
        var method: String
        /// Percent-decoded.
        var path: String
        var rawPath = ""
        var query: [String: String] = [:]
        var rawQuery = ""
        /// The JSON body with sorted keys.
        var body: String?
        var contentType: String?

        init(_ method: String, _ path: String, query: [String: String] = [:], body: String? = nil) {
            self.method = method
            self.path = path
            self.query = query
            self.body = body
        }

        // Compared on what the tests assert; the raw forms and headers are checked separately.
        static func == (a: Request, b: Request) -> Bool {
            a.method == b.method && a.path == b.path && a.query == b.query && a.body == b.body
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(method)
            hasher.combine(path)
        }

        var description: String {
            "\(method) \(path)\(query.isEmpty ? "" : " \(query)")\(body.map { " \($0)" } ?? "")"
        }
    }

    struct Response {
        var status: Int
        var body: String
        var delay: TimeInterval = 0

        static func json(_ body: String, status: Int = 200, delay: TimeInterval = 0) -> Response {
            Response(status: status, body: body, delay: delay)
        }

        /// Every answer carries the request id `req-9`.
        static func error(_ status: Int, code: String = "failed", message: String = "It failed") -> Response {
            Response(status: status, body: #"{"error":{"code":"\#(code)","message":"\#(message)"}}"#)
        }
    }

    typealias Handler = @Sendable (Request) -> Response

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: Handler = { _ in .error(500) }
    nonisolated(unsafe) private static var requests: [Request] = []

    static func reset(_ handler: @escaping Handler) {
        lock.withLock {
            self.handler = handler
            requests = []
        }
    }

    /// Every request since the last reset, in arrival order.
    static var log: [Request] { lock.withLock { requests } }
    static var allRequests: [Request] { log }

    static func client() -> NextAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NextBookmarkServer.self]
        return NextAPIClient(
            baseURL: URL(string: "https://bookmark.invalid")!, tokenProvider: { "token" },
            session: URLSession(configuration: configuration))
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "bookmark.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        var recorded = Request(request.httpMethod ?? "GET", components.path)
        recorded.rawPath = components.percentEncodedPath
        recorded.rawQuery = components.percentEncodedQuery ?? ""
        for item in components.queryItems ?? [] { recorded.query[item.name] = item.value ?? "" }
        recorded.contentType = request.value(forHTTPHeaderField: "Content-Type")
        if let data = Self.body(of: request),
           let object = try? JSONSerialization.jsonObject(with: data),
           let sorted = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            recorded.body = String(decoding: sorted, as: UTF8.self)
        }
        let handler = Self.lock.withLock {
            Self.requests.append(recorded)
            return Self.handler
        }
        let answer = handler(recorded)
        let deliver = { [self] in
            let response = HTTPURLResponse(
                url: url, statusCode: answer.status, httpVersion: nil, headerFields: ["x-request-id": "req-9"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        if answer.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + answer.delay, execute: deliver)
        } else {
            deliver()
        }
    }

    override func stopLoading() {}

    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

enum NextBookmarkFixture {
    // The API's answers to the bookmark page's changes, copied verbatim from real responses: the
    // `apps/api` Worker (at 09e7d767) run in its own Miniflare harness (as `apps/api/test/
    // foundation.test.ts` sets it up) against a fresh save, the requests being the ones this app
    // sends. They match the handlers (`patchCanonicalItem` → `{ id, status, archived }`,
    // `updateCanonicalProgress` → `{ position, unit, completedAt, updatedAt }` in
    // `apps/api/src/items.ts`; the context POST in `apps/api/src/personal.ts`) and the OpenAPI
    // schemas `ItemPatchResult`, `Progress` and `Context` (`apps/api/src/openapi.ts`).

    /// `PATCH /v1/items/{id}` `{"archived":true}` → 200.
    static let patchArchived = #"{"id":"itm_4fa7ce9fa1277322d11958a179924d2f4d3c4d56","status":"saved","archived":true}"#
    /// `PATCH /v1/items/{id}` `{"archived":false}` or `{"status":"saved"}` → 200.
    static let patchSaved = #"{"id":"itm_4fa7ce9fa1277322d11958a179924d2f4d3c4d56","status":"saved","archived":false}"#
    /// `PATCH /v1/items/{id}/progress` `{"completed":true}` → 200.
    static let progressCompleted = #"{"position":null,"unit":null,"completedAt":"2026-12-04T02:30:15.728Z","updatedAt":"2026-12-04T02:30:15.728Z"}"#
    /// `PATCH /v1/items/{id}/progress` `{"completed":false}` → 200.
    static let progressCleared = #"{"position":null,"unit":null,"completedAt":null,"updatedAt":"2026-12-04T02:30:15.731Z"}"#
    /// `POST /v1/items/{id}/context` `{"text":"A note of my own","origin":"explicit"}` → 201.
    static let noteCreated = #"{"id":"ctx_748e8acf2b594b32a0edb5c12248b335","text":"A note of my own","origin":"explicit","contributor":"test-client","createdAt":"2026-12-04T02:30:15.734Z"}"#
    /// `PATCH /v1/items/{id}` `{}` → 422.
    static let validationError = #"{"error":{"code":"validation_error","message":"Invalid request","details":[{"path":[],"message":"At least one change is required"}],"requestId":"req_4d9f7570c16b42699a0ff8def91d3d39"}}"#

    /// Answers each change as the API does; reads of the item answer with a full item.
    static let realChangeAnswers: NextBookmarkServer.Handler = { request in
        switch (request.method, request.path.hasSuffix("/progress"), request.path.hasSuffix("/context")) {
        case ("PATCH", true, _):
            return .json(request.body?.contains(#""completed":true"#) == true ? progressCompleted : progressCleared)
        case ("PATCH", _, _):
            return .json(request.body?.contains(#""archived":true"#) == true ? patchArchived : patchSaved)
        case ("POST", _, true):
            return .json(noteCreated, status: 201)
        default:
            return .json(item(id: "itm_1"))
        }
    }

    static func item(
        id: String, status: String = "saved", archived: Bool = false, completed: Bool = false,
        title: String = "Title", creator: String? = "Maker", platform: String? = "youtube"
    ) -> String {
        let creatorJSON = creator.map { #","creator":{"name":"\#($0)"}"# } ?? ""
        let platformJSON = platform.map { #","platform":"\#($0)""# } ?? ""
        let completedAt = completed ? #""2026-12-01T00:00:00.000Z""# : "null"
        return #"""
        {"id":"\#(id)","status":"\#(status)","archived":\#(archived),"revision":1,
         "createdAt":"2026-11-01T00:00:00.000Z","savedAt":null,"updatedAt":"2026-11-01T00:00:00.000Z",
         "progress":{"position":null,"unit":null,"completedAt":\#(completedAt),"updatedAt":null},
         "content":{"id":"cnt_\#(id)","url":"https://example.com/\#(id)","type":"video","title":"\#(title)"\#(creatorJSON)\#(platformJSON)},
         "context":[],"tags":[],"collectionIds":[],"occurrences":[],"enrichment":{"fields":{},"components":[]}}
        """#
    }

    /// Shaped like `getItem` in `apps/api/src/items.ts`.
    static let fullItem = #"""
    {"id":"itm_full","status":"saved","archived":false,"createdAt":"2026-11-20T13:00:00.000Z",
     "ingestedAt":"2026-11-20T13:00:00.000Z","savedAt":"2026-11-21T08:00:00.000Z","updatedAt":"2026-11-21T08:00:00.000Z",
     "revision":4,
     "content":{"id":"cnt_1","url":"https://www.youtube.com/watch?v=abcdefghijk","platform":"youtube","type":"video",
       "title":"A long talk","creator":{"name":"Lex Fridman","url":"https://www.youtube.com/@lexfridman"},
       "creatorImageUrl":"https://yt3.ggpht.com/a.jpg","thumbnail":"https://i.ytimg.com/vi/abcdefghijk/hq.jpg",
       "description":"About things\n0:00 Introduction","summary":"A summary","durationSeconds":7380,
       "source":{"name":"Lex Fridman Podcast","url":"https://www.youtube.com/@lexfridman","kind":"channel"},
       "chapters":[{"startSeconds":0,"title":"Introduction"},{"title":"No start"},{"startSeconds":244,"title":"Origins"}],
       "entities":[{"name":"OpenAI","kind":"organization"},{"name":"Sam"}],
       "topics":["ai","startups"],"publishedAt":"2026-11-20T12:00:00.000Z","language":"en"},
     "context":[{"id":"ctx_1","text":"Watch the part about chips","origin":"explicit","contributor":"user:1",
       "createdAt":"2026-11-21T09:00:00.000Z","updatedAt":"2026-11-21T09:00:00.000Z"}],
     "tags":["later"],"collectionIds":[],
     "progress":{"position":120,"unit":"seconds","completedAt":null,"updatedAt":"2026-11-21T10:00:00.000Z"},
     "enrichment":{"fields":{
       "title":{"contributionId":"c1","category":"source","provenance":{"method":"youtube_api"}},
       "creator":{"contributionId":"c2","category":"source","provenance":{}},
       "thread":{"contributionId":"c3","category":"enrichment","provenance":{"coverage":"full"}}},
       "components":[{"component":"metadata","status":"complete","reasonCode":null}]},
     "occurrences":[{"id":"occ_1","route":"subscription","inputUrl":null,"contributor":"system",
       "subscriptionId":"sub_1","createdAt":"2026-11-20T13:00:00.000Z"}]}
    """#
}
