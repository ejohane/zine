import Foundation
import XCTest
@testable import ZineCore

final class NextLibraryPageTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    /// Monday 7 Dec 2026, noon UTC.
    private let now = ISO8601DateFormatter().date(from: "2026-12-07T12:00:00Z")!

    /// Decoded rather than built, so new optional fields on the models do not touch these tests.
    private func item(
        _ id: String, type: String = "article", savedAt: String? = nil, status: String = "saved",
        archived: Bool = false, progress: String = "{}", extra: String = ""
    ) -> NextItem {
        let saved = savedAt.map { #","savedAt":"\#($0)""# } ?? ""
        let json = #"{"id":"\#(id)","status":"\#(status)","archived":\#(archived)\#(saved),"progress":\#(progress),"content":{"url":"https://example.test/\#(id)","type":"\#(type)"\#(extra)}}"#
        return try! JSONDecoder().decode(NextItem.self, from: Data(json.utf8))
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    // MARK: Date groups

    func testDateGroupsFollowCalendarDaysAtTheirBoundaries() {
        func group(_ iso: String?) -> NextLibraryDateGroup { NextLibraryDateGroup.of(iso, now: now, timeZone: utc) }
        XCTAssertEqual(group("2026-12-07T00:00:00Z"), .today)
        XCTAssertEqual(group("2026-12-06T23:59:59Z"), .yesterday)
        XCTAssertEqual(group("2026-12-06T00:00:00Z"), .yesterday)
        XCTAssertEqual(group("2026-12-05T23:59:00Z"), .thisWeek)
        XCTAssertEqual(group("2026-12-01T00:00:00Z"), .thisWeek)
        XCTAssertEqual(group("2026-11-30T23:59:59Z"), .earlier)
        XCTAssertEqual(group(nil), .earlier)
        XCTAssertEqual(group("not a date"), .earlier)
        // A clock running ahead of the server's still reads as today.
        XCTAssertEqual(group("2026-12-08T01:00:00Z"), .today)
    }

    func testGroupedKeepsTheGivenOrderLeavesOutEmptyGroupsAndRepeats() {
        let items = [
            item("a", savedAt: "2026-12-07T10:00:00Z"), item("b", savedAt: "2026-12-06T10:00:00Z"),
            item("a", savedAt: "2026-12-07T10:00:00Z"), item("c", savedAt: "2026-11-01T10:00:00Z"),
        ]
        let groups = NextLibraryPage.grouped(items, now: now, timeZone: utc)
        XCTAssertEqual(groups.map(\.group), [.today, .yesterday, .earlier])
        XCTAssertEqual(groups.map { $0.rows.map(\.id) }, [["a"], ["b"], ["c"]])
        XCTAssertEqual(groups.map(\.title), ["Today", "Yesterday", "Earlier"])

        let oldest = NextLibraryPage.recent(items, sort: .oldest, now: now, timeZone: utc)
        XCTAssertEqual(oldest.map(\.group), [.earlier, .yesterday, .today])
    }

    func testRecentStopsAtTheRecentCount() {
        let items = (0..<20).map { item("i\($0)", savedAt: "2026-12-07T\(String(format: "%02d", $0)):00:00Z") }
        let rows = NextLibraryPage.recent(items, sort: .newest, now: now, timeZone: utc).flatMap(\.rows)
        XCTAssertEqual(rows.count, NextLibraryPage.recentCount)
        XCTAssertEqual(rows.first?.id, "i19")
    }

    // MARK: Sort

    func testSortPutsItemsWithoutADateLastEitherWayAndKeepsTiesInOrder() {
        let items = [
            item("none"), item("mid", savedAt: "2026-12-03T10:00:00Z"), item("new", savedAt: "2026-12-06T10:00:00Z"),
            item("tie", savedAt: "2026-12-03T10:00:00Z"), item("old", savedAt: "2026-11-01T10:00:00Z"),
        ]
        XCTAssertEqual(NextLibraryPage.sorted(items, by: .newest).map(\.id), ["new", "mid", "tie", "old", "none"])
        XCTAssertEqual(NextLibraryPage.sorted(items, by: .oldest).map(\.id), ["old", "mid", "tie", "new", "none"])
        XCTAssertEqual(NextLibrarySort.allCases.map(\.title), ["Newest", "Oldest"])
    }

    func testSortFallsBackToThePublishedTime() {
        let published = item("p", extra: #","publishedAt":"2026-12-05T10:00:00Z""#)
        let saved = item("s", savedAt: "2026-12-04T10:00:00Z")
        XCTAssertEqual(NextLibraryPage.sorted([saved, published], by: .newest).map(\.id), ["p", "s"])
    }

    // MARK: Shelves

    func testShelvesCountsQueriesAndWhatTheyKeep() {
        let counts = NextLibraryCounts(saved: 214, inProgress: 6, finished: 389, archived: 52, creators: 96, tags: 31)
        XCTAssertEqual(NextLibraryShelf.allCases.map { $0.count(counts) }, [6, 214, 389, 52, 96, 31])
        XCTAssertEqual(
            NextLibraryShelf.allCases.map(\.title), ["In progress", "Saved", "Finished", "Archived", "Creators", "Tags"])

        let open = NextLibraryShelf.saved.query(types: ["video"])
        XCTAssertEqual(open, NextItemQuery(archived: false, completed: false, types: ["video"]))
        XCTAssertEqual(NextLibraryShelf.inProgress.query(types: []), NextItemQuery(archived: false, completed: false))
        XCTAssertEqual(NextLibraryShelf.finished.query(types: []), NextItemQuery(completed: true))
        XCTAssertEqual(NextLibraryShelf.archived.query(types: []), NextItemQuery(archived: true))
        XCTAssertNil(NextLibraryShelf.creators.query(types: []))
        XCTAssertNil(NextLibraryShelf.tags.query(types: []))
        XCTAssertTrue(open!.queryItems.contains(URLQueryItem(name: "type", value: "video")))

        let started = item("s", progress: #"{"position":120,"unit":"seconds"}"#)
        let fresh = item("f")
        let done = item("d", progress: #"{"completedAt":"2026-12-01T10:00:00Z"}"#)
        let stored = item("a", archived: true)
        let inbox = item("i", status: "received")
        XCTAssertEqual([started, fresh, done, stored, inbox].filter(NextLibraryShelf.inProgress.keeps).map(\.id), ["s"])
        XCTAssertEqual([started, fresh, done, stored, inbox].filter(NextLibraryShelf.saved.keeps).map(\.id), ["s", "f"])
        XCTAssertEqual([started, fresh, done, stored, inbox].filter(NextLibraryShelf.finished.keeps).map(\.id), ["d"])
        XCTAssertEqual([started, fresh, done, stored, inbox].filter(NextLibraryShelf.archived.keeps).map(\.id), ["a"])
        XCTAssertFalse(NextLibraryShelf.creators.keeps(started))
    }

    func testCountLabelMarksAFullDerivedPageAsAtLeast() {
        XCTAssertEqual(NextLibraryShelf.countLabel(214, exact: true), "214")
        XCTAssertEqual(NextLibraryShelf.countLabel(99, exact: false), "99")
        XCTAssertEqual(NextLibraryShelf.countLabel(100, exact: false), "100+")
        XCTAssertEqual(NextLibraryPage.itemCount(1), "1 item")
        XCTAssertEqual(NextLibraryPage.itemCount(12), "12 items")
        XCTAssertEqual(NextLibraryPage.itemCount(100, more: true), "100+ items")
        XCTAssertEqual(NextLibraryPage.showAll(214), "Show all 214")
    }

    // MARK: Row lines

    func testRowLinesNameThePublicationAndTheService() {
        let article = item(
            "a", extra: #","platform":"substack","readMinutes":8,"creator":{"name":"Ada Moreno"},"source":{"name":"Margins"}"#)
        let row = NextLibraryRow(item: article)
        XCTAssertEqual(row.creator, "Ada Moreno · Margins")
        XCTAssertEqual(row.meta, "8 min read · Substack")
        XCTAssertEqual(row.shape, .wide)
        XCTAssertNil(row.progress)

        let samePublication = item("b", extra: #","creator":{"name":"Field Notes"},"source":{"name":"field notes"}"#)
        XCTAssertEqual(NextLibraryText.creatorLine(samePublication), "Field Notes")
        XCTAssertEqual(NextLibraryText.creatorLine(item("c", extra: #","source":{"name":"Margins"}"#)), "Margins")
        XCTAssertNil(NextLibraryText.creatorLine(item("d")))
        XCTAssertEqual(NextLibraryText.libraryMeta(item("e")), "Web")
    }

    func testMetaLinesForVideoPodcastAndPosts() {
        let video = item("v", type: "video", extra: #","platform":"youtube","durationSeconds":1080"#)
        XCTAssertEqual(NextLibraryText.libraryMeta(video), "18 min · YouTube")

        let started = item(
            "p", type: "podcast_episode", progress: #"{"position":1200,"unit":"seconds"}"#,
            extra: #","platform":"spotify","durationSeconds":2580"#)
        XCTAssertEqual(NextLibraryText.libraryMeta(started), "23 min left · Spotify")
        XCTAssertEqual(NextLibraryRow(item: started).progress ?? 0, 1200.0 / 2580.0, accuracy: 0.0001)
        XCTAssertEqual(NextLibraryRow(item: started).shape, .square)

        let apple = item("q", type: "podcast_episode", extra: #","platform":"apple_podcasts","durationSeconds":4320"#)
        let appleItem = try! decode(NextItem.self, #"{"id":"q","status":"saved","archived":false,"progress":{},"content":{"url":"https://podcasts.apple.com/x","type":"podcast_episode","platform":"apple_podcasts","durationSeconds":4320}}"#)
        XCTAssertEqual(NextLibraryText.libraryMeta(appleItem), "1 hr 12 min · Apple Podcasts")
        XCTAssertEqual(NextLibraryText.length(apple), "1 hr 12 min")

        let thread = item("t", type: "thread", extra: #","platform":"x","threadPosts":12,"creatorImageUrl":"https://img.test/k.jpg""#)
        XCTAssertEqual(NextLibraryText.libraryMeta(thread), "12 posts · X")
        XCTAssertEqual(NextLibraryRow(item: thread).shape, .avatarTile)
        XCTAssertEqual(NextLibraryRow(item: thread).picture, "https://img.test/k.jpg")

        let article = item("r", progress: #"{"position":0.5,"unit":"fraction"}"#, extra: #","readMinutes":10"#)
        XCTAssertEqual(NextLibraryText.left(article), "5 min left")
        XCTAssertEqual(NextLibraryText.progressFraction(article), 0.5)
    }

    func testThumbnailShapesByType() {
        XCTAssertEqual(NextThumbnailShape.of("video"), .wide)
        XCTAssertEqual(NextThumbnailShape.of("article"), .wide)
        XCTAssertEqual(NextThumbnailShape.of("something-new"), .wide)
        XCTAssertEqual(NextThumbnailShape.of("podcast_episode"), .square)
        XCTAssertEqual(NextThumbnailShape.of("post"), .avatarTile)
        XCTAssertEqual(NextThumbnailShape.of("thread"), .avatarTile)
        XCTAssertEqual(NextThumbnailShape.of("book"), .cover)
    }

    // MARK: Layout

    func testMetricsSplitIntoTwoColumnsFrom588Points() {
        XCTAssertFalse(NextLibraryMetrics(width: 393).twoColumns)
        XCTAssertFalse(NextLibraryMetrics(width: 587).twoColumns)
        XCTAssertTrue(NextLibraryMetrics(width: 588).twoColumns)
        XCTAssertTrue(NextLibraryMetrics(width: 1032).twoColumns)
        XCTAssertEqual(NextLibraryMetrics(width: 393).thumbnail(.wide), CGSize(width: 114, height: 64))
        XCTAssertEqual(NextLibraryMetrics(width: 393).thumbnail(.square), CGSize(width: 64, height: 64))
        XCTAssertEqual(NextLibraryMetrics(width: 393).thumbnail(.avatarTile), CGSize(width: 114, height: 64))
        XCTAssertEqual(NextLibraryMetrics(width: 800).thumbnail(.wide).height, 66)
    }

    func testColumnsShareTheWidthOrSitEitherSideOfAFold() {
        let phone = NextLibraryColumns(width: 393)
        XCTAssertFalse(phone.twoColumns)
        XCTAssertEqual(phone.leftWidth, 393 - 2 * 16)
        XCTAssertEqual(phone.columnGap, 0)

        let tablet = NextLibraryColumns(width: 1032)
        XCTAssertTrue(tablet.twoColumns)
        XCTAssertEqual(tablet.leftWidth + tablet.columnGap + tablet.rightWidth, tablet.content, accuracy: 0.001)
        XCTAssertLessThan(tablet.leftWidth, tablet.rightWidth)

        let duo = NextLibraryColumns(width: 900, fold: 444...456)
        XCTAssertEqual(duo.leftWidth, 408)
        XCTAssertEqual(duo.rightWidth, 408)
        XCTAssertEqual(duo.columnGap, 36)

        // A fold too near an edge is ignored.
        let lopsided = NextLibraryColumns(width: 900, fold: 200...212)
        XCTAssertEqual(lopsided.columnGap, lopsided.gap)
    }

    // MARK: Rails and tiles

    func testCreatorWordsAndShapes() throws {
        let record = NextCreatorRecord(name: "Northwind Labs", counts: NextCreatorCounts(total: 38, inbox: 3))
        XCTAssertEqual(NextLibraryCreatorText.saved(record), "35 saved")
        XCTAssertEqual(NextLibraryCreatorText.seeAll(96), "See all 96")
        XCTAssertEqual(NextLibraryCreatorText.seeAll(nil), "See all")
        XCTAssertTrue(NextLibraryCreatorText.isRound(kind: "channel", platform: nil))
        XCTAssertTrue(NextLibraryCreatorText.isRound(kind: "account", platform: nil))
        XCTAssertFalse(NextLibraryCreatorText.isRound(kind: "show", platform: "youtube"))
        XCTAssertFalse(NextLibraryCreatorText.isRound(kind: "publication", platform: nil))
        XCTAssertTrue(NextLibraryCreatorText.isRound(kind: nil, platform: "x"))
        XCTAssertFalse(NextLibraryCreatorText.isRound(kind: nil, platform: "web"))
        XCTAssertEqual(NextLibraryText.monogram("  ada moreno"), "A")
        XCTAssertEqual(NextLibraryText.monogramColor(for: "Ada"), NextLibraryText.monogramColor(for: "ada"))
    }

    func testCollectionTilesKeepTheFiltersTypes() {
        let members = [item("v", type: "video"), item("a"), item("v2", type: "video"), item("p", type: "post")]
        let all = NextLibraryCollectionTile.make(NextCollection(id: "c", name: "Mix"), members: members, more: true, types: [])
        XCTAssertEqual(all.count, 4)
        XCTAssertEqual(all.countLabel, "4+ items")
        XCTAssertEqual(all.pictures.count, 4)
        let videos = NextLibraryCollectionTile.make(
            NextCollection(id: "c", name: "Mix"), members: members, more: false, types: ["video"])
        XCTAssertEqual(videos.items.map(\.id), ["v", "v2"])
        XCTAssertEqual(videos.countLabel, "2 items")
    }

    func testContinueKeepsStartedOpenSavesOnce() {
        let started = item("s", progress: #"{"position":0.2,"unit":"fraction"}"#)
        let finished = item("f", progress: #"{"position":0.2,"completedAt":"2026-12-01T00:00:00Z"}"#)
        let items = [item("a"), started, finished, started]
        XCTAssertEqual(NextLibraryPage.continueItems(items).map(\.id), ["s"])
    }

    // MARK: Derivation

    func testDerivedSummaryCountsFromItemPagesAndIsNotExact() {
        let open = [
            item("a", progress: #"{"position":10,"unit":"seconds"}"#, extra: #","creator":{"name":"X"}"#),
            item("b", type: "video", extra: #","creator":{"name":"Y"}"#),
        ]
        let finished = [item("c", progress: #"{"completedAt":"2026-12-01T00:00:00Z"}"#)]
        let archived = [item("d", archived: true, extra: #","creator":{"name":"X"}"#)]
        let inbox = [item("e", status: "received", extra: #","creator":{"name":"Z"}"#)]
        let summary = NextLibraryDerivation.summary(open: open, finished: finished, archived: archived, inbox: inbox, tags: 7)
        XCTAssertFalse(summary.isExact)
        XCTAssertEqual(summary.counts, NextLibraryCounts(
            saved: 2, inProgress: 1, finished: 1, archived: 1, inbox: 1, creators: 3, tags: 7, collections: 0))
        XCTAssertEqual(summary.byType, ["article": 3, "video": 1])
    }

    func testDerivedCreatorsGroupByNameInTheAskedOrder() {
        let items = [
            item("a1", type: "video", savedAt: "2026-12-06T10:00:00Z", extra: #","platform":"youtube","creator":{"name":"Alpha","url":"https://youtube.com/@a"}"#),
            item("b1", savedAt: "2026-12-07T10:00:00Z", extra: #","creator":{"name":"Beta"}"#),
            item("a2", type: "video", savedAt: "2026-12-01T10:00:00Z", progress: #"{"completedAt":"2026-12-02T00:00:00Z"}"#, extra: #","platform":"youtube","creator":{"name":"Alpha"}"#),
            item("a3", type: "video", status: "received", extra: #","platform":"youtube","creator":{"name":"Alpha"}"#),
            item("none"),
        ]
        XCTAssertEqual(NextLibraryDerivation.creators(from: items, sort: .recent).map(\.name), ["Beta", "Alpha"])
        XCTAssertEqual(NextLibraryDerivation.creators(from: items, sort: .count).map(\.name), ["Alpha", "Beta"])
        XCTAssertEqual(NextLibraryDerivation.creators(from: items, sort: .name).map(\.name), ["Alpha", "Beta"])

        let alpha = NextLibraryDerivation.creator(named: "Alpha", from: items)
        XCTAssertEqual(alpha?.kind, "channel")
        XCTAssertEqual(alpha?.platform, "youtube")
        XCTAssertEqual(alpha?.counts, NextCreatorCounts(total: 3, saved: 1, inProgress: 0, finished: 1, inbox: 1, archived: 0))
        XCTAssertEqual(alpha?.followable, true)
        XCTAssertEqual(NextLibraryCreatorText.savedCount(alpha!), 2)
        XCTAssertNil(NextLibraryDerivation.creator(named: "Nobody", from: items))
        XCTAssertEqual(NextLibraryDerivation.kind(platform: nil, type: "podcast_episode"), "show")
        XCTAssertEqual(NextLibraryDerivation.kind(platform: "x", type: "article"), "account")
    }

    // MARK: Decoding

    func testLibrarySummaryDecodesLeniently() throws {
        let summary = try decode(
            NextLibrarySummary.self, #"{"counts":{"saved":214,"inProgress":"six","finished":389},"byType":{"video":"x"}}"#)
        XCTAssertEqual(summary.counts.saved, 214)
        XCTAssertEqual(summary.counts.inProgress, 0)
        XCTAssertEqual(summary.counts.finished, 389)
        XCTAssertEqual(summary.byType, [:])
        XCTAssertTrue(summary.isExact)
        XCTAssertEqual(try decode(NextLibrarySummary.self, "{}").counts, NextLibraryCounts())
    }

    func testCreatorListDropsABadEntryAndKeepsTheRest() throws {
        let list = try decode(NextCreatorList.self, #"""
        {"creators":[
          {"platform":"youtube"},
          {"name":"Kestrel","kind":"account","counts":{"total":17,"saved":"many"},"followable":"no","types":{"post":17}},
          {"name":"Margins","imageUrl":42}
        ],"nextCursor":7}
        """#)
        XCTAssertEqual(list.creators.map(\.name), ["Kestrel", "Margins"])
        XCTAssertEqual(list.creators[0].counts.total, 17)
        XCTAssertEqual(list.creators[0].counts.saved, 0)
        XCTAssertFalse(list.creators[0].followable)
        XCTAssertEqual(list.creators[0].types, ["post": 17])
        XCTAssertNil(list.creators[1].imageUrl)
        XCTAssertNil(list.nextCursor)
    }

    func testOrderedItemsUnwrapMembersAndSkipBrokenOnes() throws {
        let ordered = try decode(NextOrderedItems.self, #"""
        {"items":[
          {"position":0,"item":{"id":"a","status":"saved","archived":false,"progress":{},"content":{"url":"https://e.test/a","type":"video"}}},
          {"position":1},
          {"position":2,"item":{"id":"c","status":"saved","archived":false,"progress":{},"content":{"url":"https://e.test/c","type":"article"}}}
        ],"nextCursor":"2"}
        """#)
        XCTAssertEqual(ordered.items.map(\.id), ["a", "c"])
        XCTAssertEqual(ordered.nextCursor, "2")
        XCTAssertEqual(try decode(NextOrderedItems.self, "{}").items, [])
    }

    func testTagsAndCollectionsDecodeLeniently() throws {
        let tags = try decode(NextTagList.self, #"{"tags":[{"name":"sync","count":15},{"count":3},{"name":"ai"}]}"#)
        XCTAssertEqual(tags.tags, [NextTag(name: "sync", count: 15), NextTag(name: "ai", count: 0)])
        let collections = try decode(NextCollectionList.self, #"{"collections":[{"id":"c","name":"Weekend"},{"id":"x"}]}"#)
        XCTAssertEqual(collections.collections.map(\.name), ["Weekend"])
    }

    func testLibraryGridsFollowThePageWidth() {
        // A phone, or the closed Duo upright: two pills and two pictures across.
        let phone = NextLibraryGrid(width: 402)
        XCTAssertEqual(phone.pillColumns, 2)
        XCTAssertEqual(phone.artColumns, 2)
        XCTAssertEqual(phone.recentCount, 4)
        XCTAssertFalse(phone.isWide)
        // The opened Duo upright: two pills, three pictures.
        let upright = NextLibraryGrid(width: 604)
        XCTAssertEqual(upright.pillColumns, 2)
        XCTAssertEqual(upright.artColumns, 3)
        XCTAssertEqual(upright.recentCount, 6)
        // On its side (opened beside the strip, or a phone): three pills, four pictures.
        for width: CGFloat in [795, 750] {
            let wide = NextLibraryGrid(width: width)
            XCTAssertTrue(wide.isWide, "\(width)")
            XCTAssertEqual(wide.pillColumns, 3)
            XCTAssertEqual(wide.artColumns, 4)
            XCTAssertEqual(wide.recentCount, NextLibraryPage.recentCount)
            XCTAssertLessThanOrEqual(wide.artWidth * 4 + wide.artGap * 3, wide.content)
        }
    }
}
