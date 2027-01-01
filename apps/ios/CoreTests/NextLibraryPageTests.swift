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

    // MARK: What the list asks for

    func testStatusesKeepWhatTheyAskTheServerFor() {
        let started = item("s", progress: #"{"position":120,"unit":"seconds"}"#)
        let fresh = item("f")
        let done = item("d", progress: #"{"completedAt":"2026-12-01T10:00:00Z"}"#)
        let stored = item("a", archived: true)
        let items = [started, fresh, done, stored, item("i", status: "received")]
        func kept(_ status: NextLibraryStatus) -> [String] { items.filter(status.keeps).map(\.id) }
        XCTAssertEqual(kept(.all), ["s", "f", "d"])
        XCTAssertEqual(kept(.unfinished), ["s", "f"])
        XCTAssertEqual(kept(.inProgress), ["s"])
        XCTAssertEqual(kept(.finished), ["d"])
        XCTAssertEqual(kept(.archived), ["a"])

        func asked(_ status: NextLibraryStatus) -> [String: String] {
            let query = NextLibraryRequest(status: status).query(limit: 50).queryItems
            return Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
        }
        XCTAssertEqual(asked(.all), ["limit": "50", "archived": "false", "total": "true"])
        XCTAssertEqual(asked(.unfinished)["completed"], "false")
        XCTAssertNil(asked(.unfinished)["started"])
        XCTAssertEqual(asked(.inProgress)["started"], "true")
        XCTAssertEqual(asked(.finished)["completed"], "true")
        XCTAssertEqual(asked(.archived)["archived"], "true")
    }

    func testARequestNarrowsAndOrders() {
        let request = NextLibraryRequest(
            type: .posts, creator: "Kestrel", tag: "sync", sort: NextLibrarySort(.title, ascending: false))
        let query = request.query(limit: 50, cursor: "c").queryItems
        for (name, value) in [("type", "post,thread"), ("creator", "Kestrel"), ("tag", "sync"), ("sort", "title"),
                              ("order", "newest"), ("cursor", "c")] {
            XCTAssertTrue(query.contains(URLQueryItem(name: name, value: value)), name)
        }
        XCTAssertFalse(query.contains { $0.name == "total" }, "Counted once, with the first page")
        XCTAssertTrue(request.isNarrowed)
        XCTAssertFalse(request.widened.isNarrowed)
        XCTAssertEqual(request.widened.sort, request.sort)
        XCTAssertFalse(NextLibraryRequest(sort: NextLibrarySort(.length)).isNarrowed)
        XCTAssertEqual(NextLibraryRequest.count(1616, locale: Locale(identifier: "en_US")), "1,616 saves")
        XCTAssertEqual(NextLibraryRequest.count(1), "1 save")
    }

    func testSortsStartTheirOwnWayRoundAndAreRemembered() {
        XCTAssertEqual(NextLibrarySort(.saved).label, "Newest first")
        XCTAssertEqual(NextLibrarySort(.saved, ascending: true).label, "Oldest first")
        XCTAssertEqual(NextLibrarySort(.title).summary, "Title, a to z")
        XCTAssertEqual(NextLibrarySort(.length).order, "oldest")
        for field in NextLibrarySort.Field.allCases {
            for ascending in [true, false] {
                let sort = NextLibrarySort(field, ascending: ascending)
                XCTAssertEqual(NextLibrarySort(stored: sort.stored), sort)
            }
        }
        XCTAssertEqual(NextLibrarySort(stored: "mood.up"), .standard)
        XCTAssertEqual(NextLibrarySort(stored: ""), .standard)
    }

    // MARK: Headings

    func testHeadingsRunFromTodayToTheMonth() {
        func heading(_ iso: String?) -> String? { NextLibraryPage.heading(iso, now: now, timeZone: utc) }
        XCTAssertEqual(heading("2026-12-08T01:00:00Z"), "Today", "A clock ahead of the server's")
        XCTAssertEqual(heading("2026-12-07T00:00:00Z"), "Today")
        XCTAssertEqual(heading("2026-12-06T00:00:00Z"), "Yesterday")
        XCTAssertEqual(heading("2026-12-01T00:00:00Z"), "This week")
        XCTAssertEqual(heading("2026-11-30T23:59:59Z"), "November")
        XCTAssertEqual(heading("2025-11-30T00:00:00Z"), "November 2025")
        XCTAssertNil(heading(nil))
    }

    func testSectionsFollowTheDateSortedBy() {
        let rows = [
            item("a", savedAt: "2026-12-07T10:00:00Z", progress: #"{"completedAt":"2026-11-02T00:00:00Z"}"#),
            item("b", savedAt: "2026-12-07T09:00:00Z", progress: #"{"completedAt":"2026-11-01T00:00:00Z"}"#),
            item("c", savedAt: "2026-10-07T09:00:00Z"),
        ].map(NextLibraryRow.init)
        let saved = NextLibraryPage.sections(rows, by: .saved, now: now, timeZone: utc)
        XCTAssertEqual(saved.map(\.title), ["Today", "October"])
        XCTAssertEqual(saved.map { $0.rows.map(\.id) }, [["a", "b"], ["c"]])
        XCTAssertEqual(
            NextLibraryPage.sections(rows, by: .finished, now: now, timeZone: utc).map(\.title),
            ["November", "Not finished"])
        XCTAssertEqual(NextLibraryPage.sections(rows, by: .title).map(\.title), [nil])
        XCTAssertEqual(NextLibraryPage.sections([], by: .title), [])
    }

    func testDenseLineSaysWhoAndHowLong() {
        let started = item(
            "p", type: "podcast_episode", progress: #"{"position":1200,"unit":"seconds"}"#,
            extra: #","creator":{"name":"The Long Field"},"durationSeconds":2580"#)
        XCTAssertEqual(NextLibraryRow(item: started).line, "The Long Field · 23 min left")
        XCTAssertEqual(NextLibraryRow(item: started).lineDetail, "23 min left", "Apart, so a long name gives way first")
        let book = item("b", type: "book", progress: #"{"completedAt":"2026-12-01T00:00:00Z"}"#, extra: #","creator":{"name":"Ann"}"#)
        XCTAssertEqual(NextLibraryRow(item: book).line, "Ann · Read")
        XCTAssertTrue(NextLibraryRow(item: book).isFinished)
        XCTAssertTrue(NextLibraryRow(item: started).isUnderWay)
        XCTAssertFalse(NextLibraryRow(item: book).isUnderWay)
        let article = NextLibraryRow(item: item("a", progress: #"{"position":0.344,"unit":"fraction"}"#))
        XCTAssertEqual(article.lineDetail, "34% read", "Its reading time is not known")
        XCTAssertTrue(article.isUnderWay)
        XCTAssertEqual(NextLibraryRow(item: item("n")).line, "example.test", "No one named: the site, as on Home")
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

    // MARK: Rails and tiles

    func testCreatorWordsAndShapes() throws {
        let record = NextCreatorRecord(name: "Northwind Labs", counts: NextCreatorCounts(total: 38, inbox: 3))
        XCTAssertEqual(NextLibraryCreatorText.saved(record), "35 saved")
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

    // MARK: Derivation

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

    func testTheListIsOneColumnOrTwoWithTheFoldBetween() {
        let phone = NextLibraryGrid(width: 402)
        XCTAssertEqual(phone.columns, [phone.content])
        XCTAssertEqual(phone.gap, 0)
        XCTAssertEqual(phone.picture, CGSize(width: 128, height: 72))
        XCTAssertEqual(phone.tileColumns, 2)
        XCTAssertFalse(NextLibraryGrid(width: 604).twoColumns)

        let wide = NextLibraryGrid(width: 795)
        XCTAssertEqual(wide.columns.count, 2)
        XCTAssertEqual(wide.columns[0], wide.columns[1])
        XCTAssertEqual(wide.columns[0] + wide.gap + wide.columns[1], wide.content, accuracy: 0.001)
        XCTAssertEqual(wide.tileColumns, 4)
        XCTAssertLessThanOrEqual(wide.tileWidth * 4 + wide.tileGap * 3, wide.content)

        let duo = NextLibraryGrid(width: 900, fold: 444...456)
        XCTAssertEqual(duo.columns, [408, 408])
        XCTAssertEqual(duo.gap, 36)
        // A fold too near an edge is left alone.
        XCTAssertEqual(NextLibraryGrid(width: 900, fold: 200...212).columns, NextLibraryGrid(width: 900).columns)
    }
}
