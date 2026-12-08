import Foundation
import XCTest
@testable import ZineCore

/// The redesigned Inbox tab: one chronological list under a heading per day.
final class NextInboxFeedTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()

    /// Monday 7 Dec 2026, 9:19 PM in Chicago.
    private let now = ISO8601DateFormatter().date(from: "2026-12-08T03:19:00Z")!

    private func item(_ id: String, ingested: String?, extra: String = "") throws -> NextItem {
        let ingestedField = ingested.map { "\"ingestedAt\":\"\($0)\"," } ?? ""
        let json = """
            {"id":"\(id)","status":"received","archived":false,\(ingestedField)
             "progress":{"position":null,"unit":null,"completedAt":null},
             "content":{"url":"https://example.com/\(id)","type":"video","title":"T \(id)"\(extra)}}
            """
        return try JSONDecoder().decode(NextItem.self, from: Data(json.utf8))
    }

    func testItemsGroupUnderTodayYesterdayAndTheWeekdayInOrder() throws {
        let items = try [
            item("a", ingested: "2026-12-08T01:00:00Z"),  // Mon 7 Dec, 7 PM
            item("b", ingested: "2026-12-07T15:00:00Z"),  // Mon 7 Dec, 9 AM
            item("c", ingested: "2026-12-07T03:00:00Z"),  // Sun 6 Dec, 9 PM
            item("d", ingested: "2026-12-05T18:00:00Z"),  // Sat 5 Dec
            item("e", ingested: "2026-11-20T18:00:00Z"),
            item("f", ingested: "2025-11-20T18:00:00Z"),
        ]
        let days = NextInboxFeed.days(items, now: now, calendar: calendar)
        XCTAssertEqual(days.map(\.title), ["Today", "Yesterday", "Saturday, Dec 5", "Nov 20", "Nov 20, 2025"])
        XCTAssertEqual(days.map { $0.items.map(\.id) }, [["a", "b"], ["c"], ["d"], ["e"], ["f"]])
    }

    func testRowsAreOrderedByTheTimeTheyShow() throws {
        let items = try [
            item("a", ingested: "2026-12-08T11:30:00Z"),
            item("b", ingested: "2026-12-08T11:26:00Z"),
            item("c", ingested: nil),
            item("d", ingested: "2026-12-08T11:30:00Z"),
        ]
        XCTAssertEqual(NextInboxFeed.newestFirst(items).map(\.id), ["a", "d", "b", "c"])
    }

    func testAnItemWithNoDateStaysWithTheDayBeforeIt() throws {
        let items = try [item("a", ingested: "2026-12-08T01:00:00Z"), item("b", ingested: nil)]
        let days = NextInboxFeed.days(items, now: now, calendar: calendar)
        XCTAssertEqual(days.map { $0.items.map(\.id) }, [["a", "b"]])
    }

    func testArrivalFallsBackToPublishedAt() throws {
        let published = try item("p", ingested: nil, extra: ",\"publishedAt\":\"2026-12-05T18:00:00Z\"")
        XCTAssertEqual(NextInboxFeed.days([published], now: now, calendar: calendar).first?.title, "Saturday, Dec 5")
    }

    func testIngestedAtSurvivesTheItemCache() throws {
        let original = try item("a", ingested: "2026-12-08T01:00:00Z")
        let copy = try JSONDecoder().decode(NextItem.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(copy.ingestedAt, "2026-12-08T01:00:00Z")
    }

    func testLengthLabels() throws {
        XCTAssertEqual(NextInboxFeed.lengthLabel(try item("v", ingested: nil, extra: ",\"durationSeconds\":1080")), "18 min")
        XCTAssertEqual(NextInboxFeed.lengthLabel(try item("l", ingested: nil, extra: ",\"durationSeconds\":4320")), "1 hr 12 min")
        XCTAssertEqual(NextInboxFeed.lengthLabel(try item("r", ingested: nil, extra: ",\"readMinutes\":8")), "8 min read")
        XCTAssertNil(NextInboxFeed.lengthLabel(try item("n", ingested: nil)))
    }

    @MainActor
    func testSavingTakesTheRowOutAndAFailurePutsItBack() async throws {
        let items = try [item("a", ingested: "2026-12-08T01:00:00Z"), item("b", ingested: "2026-12-08T00:00:00Z")]
        struct Refused: Error {}
        var refuse = false
        let store = NextInboxStore(
            load: { _ in NextItemPage(items: items, nextCursor: nil) },
            save: { _ in if refuse { throw Refused() } },
            dismiss: { _ in if refuse { throw Refused() } },
            observesChanges: false)
        await store.reload()
        XCTAssertEqual(store.items.map(\.id), ["a", "b"])
        XCTAssertEqual(store.countLabel, "2 new")

        await store.save(store.items[0])
        XCTAssertEqual(store.items.map(\.id), ["b"])

        refuse = true
        await store.dismiss(store.items[0])
        XCTAssertEqual(store.items.map(\.id), ["b"], "A refused archive puts the row back")
        XCTAssertNotNil(store.actionErrorMessage)
    }
}
