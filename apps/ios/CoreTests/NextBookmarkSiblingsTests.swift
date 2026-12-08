import Foundation
import XCTest
@testable import ZineCore

final class NextBookmarkSiblingsTests: XCTestCase {
    /// Decoded rather than built, so new optional fields on the models do not touch these tests.
    private func item(_ id: String, url: String? = nil) -> NextItem {
        let link = url ?? "https://example.test/\(id)"
        let json = #"{"id":"\#(id)","status":"saved","archived":false,"progress":{},"content":{"url":"\#(link)","type":"article"}}"#
        return try! JSONDecoder().decode(NextItem.self, from: Data(json.utf8))
    }

    private var saved: [NextItem] { ["a", "b", "c", "d", "e", "f", "g"].map { item($0) } }
    private var feed: [NextItem] { [item("x"), item("y"), item("dup", url: "https://example.test/a")] }
    private var finished: [NextItem] { [item("done1"), item("done2"), item("done3")] }

    private func ids(_ groups: [NextSiblingGroup]) -> [[String]] {
        groups.map { [$0.key.rawValue, $0.items.map(\.id).joined()] }
    }

    func testUnfinishedSavesFirstCappedSoTheFeedShowsThenFinishedOnesFillTheList() {
        let groups = NextBookmarkSiblings.orderSiblings(
            saved: saved, feed: feed, finished: finished, currentId: "b", limits: (cap: 5, total: 8))
        XCTAssertEqual(ids(groups), [["saved", "acdef"], ["feed", "xy"], ["finished", "done1"]])
    }

    func testWithoutLimitsEverythingIsListedOnceNeverTheOpenItemOrARepeatedLink() {
        let groups = NextBookmarkSiblings.orderSiblings(saved: saved, feed: feed, finished: finished, currentId: "b")
        XCTAssertEqual(ids(groups), [["saved", "acdefg"], ["feed", "xy"], ["finished", "done1done2done3"]])
    }

    func testEmptyGroupsAreLeftOut() {
        XCTAssertEqual(
            NextBookmarkSiblings.orderSiblings(saved: [item("a")], feed: [], finished: [], currentId: "a"), [])
    }

    func testAShowsNewEpisodesLeadWhenAskedThenItsSavesThenFinished() {
        let groups = NextBookmarkSiblings.orderSiblings(
            saved: saved, feed: feed, finished: finished, currentId: "b", limits: (cap: 5, total: 8), newFirst: true)
        XCTAssertEqual(ids(groups), [["feed", "xydup"], ["saved", "cdefg"]])
    }
}
