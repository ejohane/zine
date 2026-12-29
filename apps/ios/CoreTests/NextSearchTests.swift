import Foundation
import XCTest
@testable import ZineCore

final class NextSearchTests: XCTestCase {
    private static func item(_ id: String, title: String = "Title", creator: String = "Someone", extra: String = "") -> String {
        #"{"id":"\#(id)","status":"saved","archived":false,"progress":{},"creatorName":"\#(creator)","content":{"url":"https://example.test/\#(id)","type":"article","title":"\#(title)"}\#(extra)}"#
    }

    private func hit(title: String, matches: [(String, String)]) throws -> NextSearchHit {
        var hit = try JSONDecoder().decode(NextSearchHit.self, from: Data(Self.item("a", title: title).utf8))
        hit.matches = matches.map { .init(field: $0.0, excerpt: $0.1) }
        return hit
    }

    private func creator(_ name: String) throws -> NextCreatorRecord {
        try JSONDecoder().decode(NextCreatorRecord.self, from: Data(#"{"name":"\#(name)"}"#.utf8))
    }

    private func person(_ name: String) throws -> NextPersonSummary {
        try JSONDecoder().decode(NextPersonSummary.self, from: Data(
            #"{"id":"per_\#(name)","name":"\#(name)","makes":[],"links":[],"following":false,"total":1,"newCount":0}"#.utf8))
    }

    // MARK: Words

    func testNamesStartWithEveryWord() {
        XCTAssertTrue(NextSearchText.starts("Ben Thompson", "tho be"))
        XCTAssertTrue(NextSearchText.starts("Zoë Schiffer", "zoe"))
        XCTAssertFalse(NextSearchText.starts("Ben Thompson", "omp"))
        XCTAssertFalse(NextSearchText.starts("Ben Thompson", " "))
    }

    func testAPersonStandsForTheirCreators() throws {
        let names = NextSearchText.names(
            people: [try person("Ben Thompson"), try person("Someone Else")],
            creators: [try creator("Ben Thompson and John Gruber"), try creator("Big Ben"), try creator("Benedict Evans")],
            query: "ben")
        XCTAssertEqual(names.map(\.name), ["Ben Thompson", "Benedict Evans", "Big Ben"])
    }

    func testNoteOnlyForWordsTheRowDoesNotShow() throws {
        let text = "one two three four five a kiln\\n for bread six"
        let shown = try hit(title: "Bread kilns", matches: [("article", text)])
        XCTAssertNil(NextSearchText.note(shown, query: "kiln bread"))
        let hidden = try hit(title: "Ovens", matches: [("links", "kiln.example"), ("article", "one two three four five a kiln\n for bread")])
        XCTAssertEqual(NextSearchText.note(hidden, query: "kil"), "…four five a kiln for bread")
        let mine = try hit(title: "Ovens", matches: [("annotation", "Kiln ideas")])
        XCTAssertEqual(NextSearchText.note(mine, query: "the kiln"), "Your note: Kiln ideas")
        let data = try hit(title: "Ovens", matches: [("links", "kiln.example")])
        XCTAssertNil(NextSearchText.note(data, query: "kiln"))
    }

    func testHighlightsWordsFromTheirStart() {
        let text = "Designing a redesign, by design"
        XCTAssertEqual(NextSearchText.highlights(text, query: "a desig").map { String(text[$0]) }, ["Designing", "design"])
    }

    func testHistoryKeepsTheNewestOnce() {
        var data = Data()
        for term in ["one", "two", " One ", "", "3", "4", "5", "6", "7"] { data = NextSearchText.remember(term, in: data) }
        XCTAssertEqual(NextSearchText.history(data), ["7", "6", "5", "4", "3", "One"])
        XCTAssertEqual(NextSearchText.history(Data("junk".utf8)), [])
    }

    // MARK: The store

    @MainActor
    private func store(_ handler: @escaping @Sendable (NextBookmarkServer.Request) -> NextBookmarkServer.Response) -> NextSearchStore {
        NextBookmarkServer.reset(handler)
        return NextSearchStore(client: NextBookmarkServer.client(), pause: .zero, relatedPause: .zero)
    }

    @MainActor
    func testFewMatchesBringRelatedOnesWithoutRepeatsOrNoise() async {
        let a = Self.item("a"), again = Self.item("a", extra: #","score":0.9"#)
        let near = Self.item("near", extra: #","score":0.5"#), far = Self.item("far", extra: #","score":0.2"#)
        let store = store { request in
            guard request.path == "/v1/items/search" else { return .json(#"{"creators":[]}"#) }
            return request.body!.contains("semantic")
                ? .json(#"{"items":[\#(again),\#(near),\#(far)]}"#) : .json(#"{"items":[\#(a)],"nextCursor":null}"#)
        }
        await store.run("kiln", filter: .all)
        XCTAssertEqual(store.hits.map(\.id), ["a"])
        XCTAssertEqual(store.related.map(\.id), ["near"])
        XCTAssertEqual(store.searched, "kiln")
        XCTAssertFalse(store.isRelating)
    }

    @MainActor
    func testRelatedFailingLeavesTheMatches() async {
        let a = Self.item("a")
        let store = store { $0.body?.contains("semantic") == true ? .error(503) : .json(#"{"items":[\#(a)]}"#) }
        await store.run("kiln", filter: .articles)
        XCTAssertEqual(store.hits.map(\.id), ["a"])
        XCTAssertNil(store.failure)
        XCTAssertFalse(NextBookmarkServer.log.contains { $0.path != "/v1/items/search" }, "A filter leaves out names")
    }

    @MainActor
    func testAnOlderServerGetsWholeWords() async {
        let a = Self.item("a")
        let store = store { $0.body?.contains("instant") == true ? .error(422) : .json(#"{"items":[\#(a)]}"#) }
        await store.run("kiln", filter: .articles)
        XCTAssertEqual(store.hits.map(\.id), ["a"])
    }

    @MainActor
    func testAFailureSaysSoAndClearingForgetsIt() async {
        let store = store { _ in .error(500) }
        await store.run("kiln", filter: .all)
        XCTAssertNotNil(store.failure)
        await store.run("", filter: .all)
        XCTAssertNil(store.failure)
        XCTAssertNil(store.searched)
    }

    @MainActor
    func testMorePagesFollowWithoutRepeats() async {
        let first = (0..<10).map { Self.item("i\($0)") }.joined(separator: ",")
        let more = Self.item("i9") + "," + Self.item("i10")
        let store = store { request in
            guard request.path == "/v1/items/search" else { return .json("{}") }
            return request.body!.contains(#""cursor":"c1""#)
                ? .json(#"{"items":[\#(more)],"nextCursor":null}"#) : .json(#"{"items":[\#(first)],"nextCursor":"c1"}"#)
        }
        await store.run("kiln", filter: .all)
        await store.loadMore()
        await store.loadMore()
        XCTAssertEqual(store.hits.count, 11)
        let searches = NextBookmarkServer.log.filter { $0.path == "/v1/items/search" }
        XCTAssertEqual(searches.count, 2)
    }

    @MainActor
    func testTheSameSearchAgainKeepsItsRows() async {
        let many = (0..<60).map { Self.item("i\($0)") }.joined(separator: ",")
        let store = store { _ in .json(#"{"items":[\#(many)]}"#) }
        await store.run("kiln", filter: .articles)
        let page = (0..<50).map { Self.item("i\($0)", title: "New") }.joined(separator: ",")
        NextBookmarkServer.reset { _ in .json(#"{"items":[\#(page)]}"#) }
        await store.run("kiln", filter: .articles)
        XCTAssertTrue(NextBookmarkServer.log[0].body!.contains(#""limit":50"#))
        XCTAssertEqual(store.hits.count, 60)
        XCTAssertEqual(store.hits[0].item.content.title, "New")
        NextBookmarkServer.reset { _ in .error(500) }
        await store.run("kiln", filter: .articles)
        XCTAssertEqual(store.hits.count, 60)
        XCTAssertNil(store.failure)
    }
}
