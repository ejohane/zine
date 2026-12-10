import Foundation
import XCTest
@testable import ZineCore

final class NextHomeListOptionsTests: XCTestCase {
    private func item(_ id: String, archived: Bool = false, completedAt: String? = nil) -> NextItem {
        NextItem(
            id: id, status: "saved", archived: archived, savedAt: "2026-12-01T10:00:00.000Z",
            progress: NextProgress(position: nil, unit: nil, completedAt: completedAt),
            content: NextContent(
                url: "https://www.youtube.com/watch?v=\(id)", platform: nil, type: "video", title: "Title \(id)",
                creator: NextCreator(name: "Maker"), creatorImageUrl: nil, thumbnail: nil, description: nil,
                summary: nil, durationSeconds: 600, preview: nil, readMinutes: nil, threadPosts: nil))
    }

    private func query(_ options: NextHomeListOptions, cursor: String? = nil) -> [String: String] {
        Dictionary(uniqueKeysWithValues: options.queryItems(types: ["video"], limit: 30, cursor: cursor)
            .map { ($0.name, $0.value ?? "") })
    }

    func testStandardQueryIsTheOpenSavesQueryAsBefore() {
        XCTAssertEqual(query(.standard), ["limit": "30", "archived": "false", "completed": "false", "type": "video"])
        XCTAssertTrue(NextHomeListOptions.standard.isStandard)
    }

    func testShowingFinishedOrArchivedDropsThatFilterAndOldestAsksForTheOrder() {
        var options = NextHomeListOptions()
        options.showsFinished = true
        XCTAssertEqual(query(options), ["limit": "30", "archived": "false", "type": "video"])
        options.showsArchived = true
        options.sort = .oldest
        XCTAssertEqual(query(options, cursor: "c"), ["limit": "30", "type": "video", "order": "oldest", "cursor": "c"])
        XCTAssertFalse(options.isStandard)
        XCTAssertEqual(options.summary, "Oldest first, finished and archived shown")
    }

    func testFormatPagesKeepWhatTheOptionsLetIn() {
        let saves = [item("open"), item("done", completedAt: "2026-12-02T00:00:00Z"), item("arch", archived: true)]
        XCTAssertEqual(NextHomeFeed.items(home: nil, saves: saves, filter: .videos).map(\.id), ["open"])
        var options = NextHomeListOptions()
        options.showsFinished = true
        XCTAssertEqual(NextHomeFeed.items(home: nil, saves: saves, filter: .videos, options: options).map(\.id),
                       ["open", "done"])
        options.showsArchived = true
        let cards = NextHomeFeed.items(home: nil, saves: saves, filter: .videos, options: options)
        XCTAssertEqual(cards.map(\.id), ["open", "done", "arch"])
        XCTAssertEqual(cards.map(NextCardFormat.state), [nil, "Finished", "Archived"])
    }

    func testChangesKeepAFinishedOrArchivedSaveOnlyWhenShown() {
        let finished = NextItemChange(item("x", completedAt: "2026-12-02T00:00:00Z"))
        let archived = NextItemChange(item("y", archived: true))
        let removed = NextItemChange(id: "z", isOpenSave: false, isWaitingInInbox: false)
        XCTAssertFalse(NextHomeListOptions.standard.keeps(finished))
        var options = NextHomeListOptions()
        options.showsFinished = true
        XCTAssertTrue(options.keeps(finished))
        XCTAssertFalse(options.keeps(archived))
        XCTAssertFalse(options.keeps(removed), "A change without the item's state still counts as gone")
        options.showsArchived = true
        XCTAssertTrue(options.keeps(archived))
    }
}
