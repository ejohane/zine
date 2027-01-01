import Foundation
import XCTest
@testable import ZineCore

final class NextLibraryStoreTests: XCTestCase {
    private static func item(_ id: String, title: String = "Title", progress: String = "{}") -> String {
        #"{"id":"\#(id)","status":"saved","archived":false,"savedAt":"2026-12-01T00:00:00Z","progress":\#(progress),"content":{"url":"https://e.test/\#(id)","type":"article","title":"\#(title)","creator":{"name":"Someone"}}}"#
    }

    private static func page(_ ids: [String], next: String? = nil, total: Int? = nil) -> NextBookmarkServer.Response {
        let cursor = next.map { "\"\($0)\"" } ?? "null"
        return .json(#"{"items":[\#(ids.map { item($0) }.joined(separator: ","))],"nextCursor":\#(cursor)\#(total.map { ",\"total\":\($0)" } ?? "")}"#)
    }

    @MainActor
    private func store(_ handler: @escaping @Sendable (NextBookmarkServer.Request) -> NextBookmarkServer.Response) -> NextLibraryStore {
        NextBookmarkServer.reset(handler)
        return NextLibraryStore(client: NextBookmarkServer.client(), pause: .zero)
    }

    @MainActor
    private func ids(_ store: NextLibraryStore) -> [String] { store.sections.flatMap { $0.rows.map(\.id) } }

    @MainActor
    func testPagesFollowWithoutRepeatsAndKeepTheCount() async {
        let store = store { $0.query["cursor"] == "c1" ? Self.page(["b", "c"]) : Self.page(["a", "b"], next: "c1", total: 3) }
        await store.run(NextLibraryRequest())
        XCTAssertEqual(ids(store), ["a", "b"])
        XCTAssertEqual(store.total, 3)
        await store.loadMore()
        await store.loadMore()
        XCTAssertEqual(ids(store), ["a", "b", "c"])
        XCTAssertEqual(store.total, 3)
        XCTAssertEqual(NextBookmarkServer.log.count, 2)
        XCTAssertFalse(store.isLoadingMore)
    }

    @MainActor
    func testAnotherRequestReplacesTheListAndTheSameOneIsNotReadAgain() async {
        let store = store { $0.query["completed"] == "true" ? Self.page(["done"], total: 1) : Self.page(["a"], total: 9) }
        await store.run(NextLibraryRequest())
        await store.run(NextLibraryRequest())
        XCTAssertEqual(NextBookmarkServer.log.count, 1)
        let next = Task { await store.run(NextLibraryRequest(status: .finished)) }
        for _ in 0..<1000 where !store.isLoading { await Task.yield() }
        XCTAssertTrue(store.isBehind, "The rows shown are still the last request's")
        XCTAssertEqual(ids(store), ["a"])
        await next.value
        XCTAssertFalse(store.isBehind)
        XCTAssertEqual(ids(store), ["done"])
        XCTAssertEqual(store.shown?.status, .finished)
    }

    @MainActor
    func testCountsEachStatusAndKeepsWhatItHadWhenOneFails() async {
        let store = store { request in
            if request.query["archived"] == "true" { return .error(500) }
            return Self.page(["a"], total: request.query["completed"] == "true" ? 7 : 12)
        }
        await store.loadCounts()
        XCTAssertEqual(store.counts, [.all: 12, .unfinished: 12, .inProgress: 12, .finished: 7])
        NextBookmarkServer.reset { _ in .error(500) }
        await store.loadCounts()
        XCTAssertEqual(store.counts[.finished], 7)
    }

    @MainActor
    func testASearchKeepsTheFilters() async {
        let store = store { _ in .json(#"{"items":[\#(Self.item("a"))],"nextCursor":null}"#) }
        await store.run(NextLibraryRequest(text: "kiln", type: .articles, status: .unfinished, creator: "Someone", tag: "clay"))
        let body = NextBookmarkServer.log[0].body ?? ""
        for part in [#""query":"kiln""#, #""match":"instant""#, #""types":["article"]"#, #""completed":false"#,
                     #""archived":false"#, #""creator":"Someone""#, #""tags":["clay"]"#] {
            XCTAssertTrue(body.contains(part), part)
        }
        XCTAssertEqual(ids(store), ["a"])
        XCTAssertNil(store.total)
        XCTAssertEqual(store.sections.map(\.title), [nil])
    }

    @MainActor
    func testAChangedItemIsDrawnAgainOrDroppedInPlace() async {
        let done = #"{"completedAt":"2026-12-02T00:00:00Z"}"#
        let store = store { request in
            request.path == "/v1/items/b" ? .json(Self.item("b", progress: done)) : Self.page(["a", "b", "c"], total: 3)
        }
        await store.run(NextLibraryRequest())
        let change = NextItemChange(id: "b", isOpenSave: false, isWaitingInInbox: false)
        await store.apply(change)
        XCTAssertEqual(ids(store), ["a", "b", "c"], "Finished still belongs under Everything")
        XCTAssertTrue(store.sections[0].rows[1].isFinished)

        await store.run(NextLibraryRequest(status: .unfinished))
        await store.apply(change)
        XCTAssertEqual(ids(store), ["a", "c"])
        XCTAssertEqual(store.total, 2)
        XCTAssertFalse(store.isStale)

        await store.apply(NextItemChange(id: "new", isOpenSave: true, isWaitingInInbox: false))
        XCTAssertTrue(store.isStale)
        XCTAssertTrue(store.needsRefresh())
    }

    @MainActor
    func testARefreshKeepsRowsPastOneAnswer() async {
        let first = (0..<100).map { "i\($0)" }, rest = (100..<130).map { "i\($0)" }
        let store = store { request in
            if request.query["cursor"] != nil { return Self.page(rest) }
            let limit = Int(request.query["limit"] ?? "") ?? 0
            return Self.page(Array(first.prefix(limit)), next: "c\(limit)", total: 130)
        }
        await store.run(NextLibraryRequest())
        await store.loadMore()
        XCTAssertEqual(store.count, 80)
        await store.refresh()
        XCTAssertEqual(NextBookmarkServer.log.last?.query["limit"], "80")
        XCTAssertEqual(store.count, 80)
    }

    @MainActor
    func testARefreshPastOneAnswerLosesNothingANewSavePushedDown() async {
        let old = (0..<200).map { "i\($0)" }
        let serve: @Sendable ([String]) -> @Sendable (NextBookmarkServer.Request) -> NextBookmarkServer.Response = { all in
            { request in
                let from = Int(request.query["cursor"] ?? "") ?? 0
                let to = min(all.count, from + (Int(request.query["limit"] ?? "") ?? 50))
                return Self.page(Array(all[from..<to]), next: to < all.count ? String(to) : nil, total: all.count)
            }
        }
        let store = store(serve(old))
        await store.run(NextLibraryRequest())
        await store.loadMore()
        await store.loadMore()
        XCTAssertEqual(store.count, 150)
        let now = ["new"] + old
        NextBookmarkServer.reset(serve(now))
        await store.refresh()
        XCTAssertEqual(ids(store), Array(now.prefix(200)))
        await store.loadMore()
        XCTAssertEqual(ids(store), now)
    }

    @MainActor
    func testAFailureSaysSoButNeverEmptiesAListItOnlyRefreshes() async {
        let store = store { _ in .error(500) }
        await store.run(NextLibraryRequest())
        XCTAssertNotNil(store.failure)
        NextBookmarkServer.reset { _ in Self.page(["a"], total: 1) }
        await store.refresh()
        XCTAssertNil(store.failure)
        XCTAssertEqual(ids(store), ["a"])
        NextBookmarkServer.reset { _ in .error(500) }
        await store.refresh()
        XCTAssertNil(store.failure)
        XCTAssertEqual(ids(store), ["a"])
    }
}
