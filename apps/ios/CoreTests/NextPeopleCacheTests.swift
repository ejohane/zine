import Foundation
import XCTest
@testable import ZineCore

/// People opens on its last answers, kept per user, and refreshes behind them.
final class NextPeopleCacheTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appending(path: "next-people-cache-\(UUID().uuidString)")
        PeopleCacheStub.failing = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func client(_ cache: NextPeopleCache?) -> NextAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PeopleCacheStub.self]
        return NextAPIClient(
            baseURL: URL(string: "https://people-cache.invalid")!, tokenProvider: { "token" },
            session: URLSession(configuration: configuration), peopleCache: cache)
    }

    func testARelaunchOpensOnTheLastAnswers() async throws {
        let cache = NextPeopleCache(userID: "user_a", root: root)
        let first = client(cache)
        XCTAssertNil(first.keptPeople(), "Nothing kept yet")
        XCTAssertNil(first.keptPerson(id: "per_a"))
        _ = try await first.people()
        _ = try await first.peopleLatelyFirst(limit: 6)
        _ = try await first.peopleSuggestions()
        _ = try await first.person(id: "per_a")
        _ = try await first.people(making: "Pod", named: ["Anna Lee"])
        XCTAssertEqual(first.keptPerson(id: "per_a")?.person?.name, "Anna Lee", "An earlier miss is forgotten")
        cache.flush()

        PeopleCacheStub.failing = true
        let again = client(NextPeopleCache(userID: "user_a", root: root))
        XCTAssertEqual(again.keptPeople()?.following.people.map(\.name), ["Anna Lee"])
        XCTAssertEqual(again.keptLately()?.entries.count, 0)
        XCTAssertEqual(again.keptPeopleSuggestions().map(\.name), ["Bo Martin"])
        XCTAssertEqual(again.keptPerson(id: "per_a")?.person?.name, "Anna Lee")
        XCTAssertEqual(again.keptPeople(making: "Pod", named: ["Anna Lee"])?.people.map(\.name), ["Anna Lee"])
        XCTAssertNil(again.keptPeople(making: "Pod", named: []), "Another row is another answer")
        // A failed refresh leaves what was kept.
        do {
            _ = try await again.people()
            XCTFail("The request should fail")
        } catch {}
        XCTAssertNotNil(again.keptPeople())
    }

    func testARowKeepsWhoItsItemIsShownAsBeingBy() async throws {
        let cache = NextPeopleCache(userID: "user_a", root: root)
        let row = try await client(cache).people(making: "Anna Lee", named: [], item: "itm_1")
        XCTAssertEqual(row.byline, NextByline(kind: "site", name: "The Weekly", imageUrl: nil, personId: nil))
        cache.flush()
        let again = client(NextPeopleCache(userID: "user_a", root: root))
        XCTAssertEqual(again.keptPeople(making: "Anna Lee", named: [], item: "itm_1")?.byline?.name, "The Weekly")
        XCTAssertNil(again.keptPeople(making: "Anna Lee", named: [], item: "itm_2"), "Each item has its own")
        // An answer without one, as an older API gives.
        let plain = try await client(cache).people(making: "Anna Lee", named: [])
        XCTAssertNil(plain.byline)
    }

    func testAnEditedPersonIsForgotten() async throws {
        let cache = NextPeopleCache(userID: "user_a", root: root)
        _ = try await client(cache).person(id: "per_a")
        cache.remove(.person("per_a"))
        XCTAssertNil(client(cache).keptPerson(id: "per_a"))
        cache.flush()
        XCTAssertNil(client(NextPeopleCache(userID: "user_a", root: root)).keptPerson(id: "per_a"))
        // Read again, it is kept again.
        _ = try await client(cache).person(id: "per_a")
        XCTAssertNotNil(client(cache).keptPerson(id: "per_a"))
    }

    func testAnotherUserAndSigningOutLeaveNothing() async throws {
        let cache = NextPeopleCache(userID: "user_a", root: root)
        _ = try await client(cache).people()
        cache.flush()
        let other = NextPeopleCache(userID: "user_b", root: root)
        XCTAssertNil(client(other).keptPeople())
        XCTAssertNil(client(NextPeopleCache(userID: "user_a", root: root)).keptPeople(), "Deleted for the other user")

        let shared = NextPeopleCache.shared(for: "user_c", root: root)
        _ = try await client(shared).people()
        NextPeopleCache.signOut(root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path()))
        XCTAssertNil(client(shared).keptPeople())
        // An answer still on its way at sign-out is not kept.
        _ = try await client(shared).people()
        shared.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path()))
    }

    func testAnUnreadableFileIsDropped() throws {
        let cache = NextPeopleCache(userID: "user_a", root: root)
        cache.flush()
        try FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
        let file = cache.directory.appending(path: NextPeopleCache.Key.overview.fileName)
        try Data("{".utf8).write(to: file)
        let again = NextPeopleCache(userID: "user_a", root: root)
        XCTAssertNil(again.value(.overview, as: NextPeopleOverview.self))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path()))
    }
}

private final class PeopleCacheStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var failing = false

    private static let summary = """
    {"id":"per_a","name":"Anna Lee","imageUrl":null,"makes":[],"links":[],"following":true,"total":1,"newCount":0,"latestAt":null}
    """

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "people-cache.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        if Self.failing {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let url = request.url!
        let body = switch url.path {
        case "/v1/people" where url.query?.contains("item=") == true:
            "{\"people\":[\(Self.summary)],\"nextCursor\":null,\"byline\":{\"kind\":\"site\",\"name\":\"The Weekly\",\"imageUrl\":null,\"personId\":null}}"
        case "/v1/people" where url.query != nil: "{\"people\":[\(Self.summary)],\"nextCursor\":null}"
        case "/v1/people":
            """
            {"circle":{"members":[],"activity":[]},"following":{"total":1,"people":[\(Self.summary)]},"network":{"total":0,"people":[]}}
            """
        case "/v1/people/lately": #"{"entries":[],"nextCursor":null}"#
        case "/v1/people/suggestions": #"{"suggestions":[{"personId":null,"name":"Bo Martin"}]}"#
        default: "{\"person\":\(Self.summary),\"suggestions\":[]}"
        }
        client?.urlProtocol(
            self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
