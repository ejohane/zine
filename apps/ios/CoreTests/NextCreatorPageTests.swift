import Foundation
import XCTest
@testable import ZineCore

final class NextCreatorPageTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    /// Sunday 6 Dec 2026, noon UTC.
    private let now = ISO8601DateFormatter().date(from: "2026-12-06T12:00:00Z")!

    private func iso(daysAgo: Double) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(-daysAgo * 86_400))
    }

    /// Decoded rather than built, so new optional fields on the models do not touch these tests.
    private func item(
        _ id: String, status: String = "saved", archived: Bool = false, type: String = "video",
        platform: String = "youtube", creator: String = "Northwind Labs", source: String? = nil,
        savedDaysAgo: Double? = 1, publishedDaysAgo: Double? = nil, duration: Double? = nil, read: Int? = nil,
        position: Double? = nil, unit: String? = nil, completedDaysAgo: Double? = nil, topics: [String] = [],
        threadPosts: Int? = nil, title: String? = nil, description: String? = nil, url: String? = nil
    ) -> NextItem {
        var progress: [String: Any] = [:]
        if let position { progress["position"] = position }
        if let unit { progress["unit"] = unit }
        if let completedDaysAgo { progress["completedAt"] = iso(daysAgo: completedDaysAgo) }
        var content: [String: Any] = [
            "url": url ?? "https://example.test/\(id)", "type": type, "platform": platform,
            "title": title ?? "Title \(id)", "creator": ["name": creator, "url": "https://example.test/@\(creator)"],
            "topics": topics,
        ]
        if let source { content["source"] = ["name": source] }
        if let duration { content["durationSeconds"] = duration }
        if let read { content["readMinutes"] = read }
        if let threadPosts { content["threadPosts"] = threadPosts }
        if let description { content["description"] = description }
        if let publishedDaysAgo { content["publishedAt"] = iso(daysAgo: publishedDaysAgo) }
        var object: [String: Any] = [
            "id": id, "status": status, "archived": archived, "progress": progress, "content": content,
        ]
        if let savedDaysAgo { object["savedAt"] = iso(daysAgo: savedDaysAgo) }
        let data = try! JSONSerialization.data(withJSONObject: object)
        return try! JSONDecoder().decode(NextItem.self, from: data)
    }

    private func record(
        _ name: String = "Northwind Labs", platform: String? = "youtube", kind: String? = "channel",
        url: String? = "https://www.youtube.com/@northwind", types: [String: Int] = ["video": 38],
        counts: NextCreatorCounts = NextCreatorCounts(total: 38, saved: 23, inProgress: 2, finished: 12, inbox: 3),
        followable: Bool = true, subscription: NextCreatorSubscription? = nil
    ) -> NextCreatorRecord {
        NextCreatorRecord(
            name: name, platform: platform, kind: kind, url: url, types: types, counts: counts,
            followable: followable, subscription: subscription)
    }

    // MARK: Kind

    func testKindComesFromTheAPIThenThePlatformThenTheCommonestType() {
        XCTAssertEqual(NextCreatorKind.of(record(kind: "show")), .show)
        XCTAssertEqual(NextCreatorKind.of(record(platform: "spotify", kind: nil)), .show)
        XCTAssertEqual(NextCreatorKind.of(record(platform: "x", kind: nil)), .account)
        XCTAssertEqual(NextCreatorKind.of(record(platform: "substack", kind: nil)), .publication)
        XCTAssertEqual(
            NextCreatorKind.of(record(platform: "web", kind: nil, types: ["podcast_episode": 4, "article": 1])), .show)
        XCTAssertEqual(NextCreatorKind.of(record(platform: nil, kind: nil, types: [:])), .publication)
        XCTAssertEqual(NextCreatorKind.of(record(kind: "nonsense", types: ["video": 2])), .channel)
    }

    func testChannelsAndAccountsAreRoundShowsAndPublicationsSquare() {
        XCTAssertTrue(NextCreatorKind.channel.roundAvatar)
        XCTAssertTrue(NextCreatorKind.account.roundAvatar)
        XCTAssertFalse(NextCreatorKind.show.roundAvatar)
        XCTAssertFalse(NextCreatorKind.publication.roundAvatar)
        XCTAssertEqual(NextCreatorKind.show.rowKind, .podcast)
        XCTAssertEqual(NextCreatorKind.account.rowKind, .post)
    }

    // MARK: Hero words

    func testKindLines() {
        XCTAssertEqual(NextCreatorPage(record: record()).kindLine(), "YouTube channel")
        XCTAssertEqual(
            NextCreatorPage(record: record("The Long Field", platform: "spotify", kind: "show")).kindLine(),
            "Podcast · Spotify")
        let writer = NextCreatorPage(record: record("Ada Moreno", platform: "substack", kind: "publication",
                                                    url: "https://margins.substack.com"))
        XCTAssertEqual(writer.kindLine(publication: "Margins"), "Writer at Margins · Substack")
        XCTAssertEqual(writer.kindLine(), "Publication · Substack")
        XCTAssertEqual(writer.kindLine(publication: "ada moreno"), "Publication · Substack")
        let site = NextCreatorPage(record: record("Field Notes", platform: "web", kind: "publication",
                                                  url: "https://www.fieldnotes.example/about"))
        XCTAssertEqual(site.kindLine(), "Publication · fieldnotes.example")
        let account = NextCreatorPage(record: record("Kestrel", platform: "x", kind: "account",
                                                     url: "https://x.com/kestrel_dev"))
        XCTAssertEqual(account.handle, "@kestrel_dev")
        XCTAssertEqual(account.kindLine(), "@kestrel_dev on X")
        XCTAssertEqual(NextCreatorPage(record: record("K", platform: "x", kind: "account", url: nil)).kindLine(), "On X")
    }

    func testMarksFollowThePlatform() {
        XCTAssertEqual(NextCreatorPage(record: record()).mark, .asset("YouTubeLogo"))
        XCTAssertEqual(
            NextCreatorPage(record: record(platform: "apple_podcasts", kind: "show")).mark,
            .symbol("dot.radiowaves.left.and.right"))
        XCTAssertEqual(NextCreatorPage(record: record(platform: "web", kind: "publication")).mark, .symbol("doc.text"))
        XCTAssertEqual(NextCreatorPage(record: record(platform: "x", kind: "account", url: "https://x.com/k")).mark,
                       .asset("XLogo"))
    }

    func testCountsLine() {
        // Open, finished and archived saves are all "saved"; total less the inbox when larger.
        XCTAssertEqual(NextCreatorPage(record: record()).countsLine, "35 saved · 12 finished · 3 new")
        let quiet = record(counts: NextCreatorCounts(total: 14, saved: 8, finished: 6))
        XCTAssertEqual(NextCreatorPage(record: quiet).countsLine, "14 saved · 6 finished")
        let fresh = record(counts: NextCreatorCounts(total: 1, saved: 1))
        XCTAssertEqual(NextCreatorPage(record: fresh).countsLine, "1 saved")
        let x = record("Kestrel", platform: "x", kind: "account", types: ["post": 10, "thread": 7],
                       counts: NextCreatorCounts(total: 17, saved: 17))
        XCTAssertEqual(NextCreatorPage(record: x).countsLine, "17 saved posts · 7 threads")
        let one = record("K", platform: "x", kind: "account", types: ["post": 1], counts: NextCreatorCounts(total: 1, saved: 1))
        XCTAssertEqual(NextCreatorPage(record: one).countsLine, "1 saved post")
    }

    func testControlsPerKind() {
        let following = NextCreatorSubscription(id: "sub", sourceId: "src", createdAt: "2026-03-12T09:00:00Z")
        let channel = NextCreatorPage(record: record(subscription: following)).controls
        XCTAssertEqual(channel.leading, .follow(following: true))
        XCTAssertEqual(channel.pill, .latest)
        XCTAssertEqual(channel.pillTitle, "Latest video")
        XCTAssertEqual(channel.pillSymbol, "play.fill")
        XCTAssertEqual(channel.trailing, .profile)

        let show = NextCreatorPage(record: record(platform: "spotify", kind: "show")).controls
        XCTAssertEqual(show.leading, .follow(following: false))
        XCTAssertEqual(show.pillTitle, "Latest episode")

        let writer = NextCreatorPage(record: record(platform: "substack", kind: "publication")).controls
        XCTAssertEqual(writer.pillTitle, "Read latest")
        XCTAssertEqual(writer.pillSymbol, "doc.text")

        // Not followable: Search instead of Follow.
        let site = NextCreatorPage(record: record(platform: "web", kind: "publication", followable: false))
        XCTAssertFalse(site.canFollow)
        XCTAssertEqual(site.controls.leading, .search)

        // X: never followable, even if the record says so.
        let x = NextCreatorPage(record: record(platform: "x", kind: "account", followable: true))
        XCTAssertFalse(x.canFollow)
        XCTAssertEqual(
            x.controls,
            NextCreatorControls(leading: .search, pill: .profile, pillTitle: "Open on X", pillSymbol: nil, trailing: .more))
    }

    func testFollowNote() {
        let march = NextCreatorSubscription(id: "sub", sourceId: nil, createdAt: "2026-03-12T09:00:00Z")
        XCTAssertEqual(
            NextCreatorPage(record: record(subscription: march)).followNote(now: now, timeZone: utc),
            "Following since March. New videos arrive in your Inbox.")
        let lastYear = NextCreatorSubscription(id: "sub", sourceId: nil, createdAt: "2025-01-08T09:00:00Z")
        XCTAssertEqual(
            NextCreatorPage(record: record(platform: "spotify", kind: "show", subscription: lastYear))
                .followNote(now: now, timeZone: utc),
            "Following since January 2025. New episodes arrive in your Inbox.")
        let undated = NextCreatorSubscription(id: "sub", sourceId: nil, createdAt: nil)
        XCTAssertEqual(
            NextCreatorPage(record: record(subscription: undated)).followNote(now: now, timeZone: utc),
            "Following. New videos arrive in your Inbox.")
        XCTAssertEqual(
            NextCreatorPage(record: record(platform: "substack", kind: "publication")).followNote(publication: "Margins"),
            "Not following. Follow to get new posts from the Margins feed in your Inbox.")
        XCTAssertEqual(
            NextCreatorPage(record: record()).followNote(), "Not following. Follow to get new videos in your Inbox.")
        XCTAssertEqual(
            NextCreatorPage(record: record(platform: "x", kind: "account")).followNote(),
            "Saved from your X bookmarks. Zine doesn't follow X accounts.")
        XCTAssertEqual(
            NextCreatorPage(record: record(platform: "web", kind: "publication", followable: false)).followNote(),
            "Saved to your library. Zine can't follow this creator yet.")
    }

    func testABlogIsFollowedByItsSite() throws {
        let json = #"{"name":"Fatih Arslan","platform":"web","kind":"publication","url":null,"followable":true,"followUrl":"https://arslan.io/2026/12/25/embrace-the-suck/"}"#
        let page = NextCreatorPage(record: try JSONDecoder().decode(NextCreatorRecord.self, from: Data(json.utf8)))
        XCTAssertTrue(page.canFollow)
        XCTAssertEqual(page.controls.leading, .follow(following: false))
        XCTAssertEqual(page.followAddress, "https://arslan.io/2026/12/25/embrace-the-suck/")
        XCTAssertEqual(
            page.followNote(publication: "Thoughts"),
            "Not following. Follow to get new posts from arslan.io in your Inbox.")
        let noFeed = NextAPIError.service(status: 422, code: "no_delivery_route", message: "", requestID: nil)
        XCTAssertEqual(page.followFailure(noFeed), "Zine couldn’t find a feed for arslan.io.")
        let down = NextAPIError.service(status: 503, code: "unavailable", message: "", requestID: nil)
        XCTAssertEqual(page.followFailure(down), "Couldn't follow Fatih Arslan. Try again.")
        // An older server sends no `followUrl`.
        XCTAssertEqual(NextCreatorPage(record: record()).followAddress, record().url)
        XCTAssertNil(NextCreatorPage(record: record()).followSite)
    }

    func testListHeadingByKindAndMixed() {
        XCTAssertEqual(NextCreatorPage(record: record()).listHeading, "Videos")
        XCTAssertEqual(NextCreatorPage(record: record(platform: "spotify", kind: "show", types: ["podcast_episode": 3])).listHeading, "Episodes")
        XCTAssertEqual(NextCreatorPage(record: record(platform: "x", kind: "account", types: ["post": 2, "thread": 1])).listHeading, "Posts")
        XCTAssertEqual(NextCreatorPage(record: record(types: ["video": 2, "article": 1])).listHeading, "Saved items")
    }

    // MARK: The list

    func testRowsGoNewThenSavedThenFinishedWithoutRepeatsAndTheShortListHoldsEight() {
        let new = (0..<3).map { item("n\($0)", status: "received", savedDaysAgo: nil, publishedDaysAgo: Double($0)) }
            + [item("archivedNew", status: "received", archived: true, savedDaysAgo: nil)]
        let saved = (0..<7).map { item("s\($0)") } + [item("n0")]
        let finished = (0..<4).map { item("f\($0)", completedDaysAgo: 2) } + [item("notDone")]
        let rows = NextCreatorRows(new: new, saved: saved, finished: finished, now: now)
        XCTAssertEqual(rows.everything.map(\.key), [.feed, .saved, .finished])
        XCTAssertEqual(rows.everything.map(\.title), ["New", "Saved", "Finished"])
        XCTAssertEqual(rows.everything[0].rows.map(\.id), ["n0", "n1", "n2"])
        XCTAssertEqual(rows.everything[1].rows.map(\.id), ["s0", "s1", "s2", "s3", "s4", "s5", "s6"])
        XCTAssertEqual(rows.everything[2].rows.map(\.id), ["f0", "f1", "f2", "f3"])
        XCTAssertEqual(rows.count, 14)
        XCTAssertEqual(rows.shortCount, 8)
        XCTAssertEqual(rows.short.map { $0.rows.count }, [3, 5])
        XCTAssertTrue(rows.everything[0].rows.allSatisfy(\.isNew))
        XCTAssertFalse(rows.everything[1].rows[0].isNew)
    }

    func testEmptyGroupsAreHidden() {
        let rows = NextCreatorRows(new: [], saved: [item("a")], finished: [], now: now)
        XCTAssertEqual(rows.everything.map(\.key), [.saved])
        XCTAssertEqual(rows.shortCount, 1)
        XCTAssertTrue(NextCreatorRows(new: [], saved: [], finished: [], now: now).isEmpty)
    }

    func testRowMetaByKindAndGroup() {
        let newVideo = item("v", status: "received", savedDaysAgo: nil, publishedDaysAgo: 0, duration: 18 * 60)
        XCTAssertEqual(NextCreatorRow(item: newVideo, group: .feed, now: now).meta, "18 min · Today")

        let started = item("w", savedDaysAgo: 8, duration: 20 * 60, position: 11 * 60, unit: "seconds")
        let startedRow = NextCreatorRow(item: started, group: .saved, now: now)
        XCTAssertEqual(startedRow.meta, "9 min left · Saved 28 Nov")
        XCTAssertEqual(startedRow.progress ?? 0, 0.55, accuracy: 0.001)

        let done = item("d", savedDaysAgo: 40, duration: 22 * 60, completedDaysAgo: 34)
        XCTAssertEqual(NextCreatorRow(item: done, group: .finished, now: now).meta, "22 min · Finished 2 Nov")

        let article = item("a", type: "article", platform: "substack", savedDaysAgo: 3, read: 8,
                           description: "Dashboards turn work into weather.")
        let articleRow = NextCreatorRow(item: article, group: .saved, now: now)
        XCTAssertEqual(articleRow.meta, "8 min read · Saved 3 Dec")
        XCTAssertEqual(articleRow.blurb, "Dashboards turn work into weather.")
        XCTAssertEqual(articleRow.kind, .article)

        let thread = item("t", type: "thread", platform: "x", publishedDaysAgo: 2, threadPosts: 12)
        XCTAssertEqual(NextCreatorRow(item: thread, group: .saved, now: now).meta, "Thread · 12 posts · 4 Dec")
        let post = item("p", type: "post", platform: "x", publishedDaysAgo: 5)
        XCTAssertEqual(NextCreatorRow(item: post, group: .saved, now: now).meta, "Post · 1 Dec")

        let episode = item("e", status: "received", type: "podcast_episode", platform: "spotify", savedDaysAgo: nil,
                           publishedDaysAgo: 6, duration: 64 * 60, description: "A conversation.")
        let episodeRow = NextCreatorRow(item: episode, group: .feed, now: now)
        XCTAssertEqual(episodeRow.when, "30 Nov")
        XCTAssertEqual(episodeRow.play, "1 hr 4 min")
        XCTAssertEqual(episodeRow.blurb, "A conversation.")
        XCTAssertTrue(episodeRow.isNew)
    }

    // MARK: Lower sections

    func testTopicsAreCountedAcrossItemsCommonestFirstTiesByFirstSeen() {
        let items = [
            item("a", topics: ["Physics", "Engineering"]),
            item("b", topics: ["engineering", "DIY"]),
            item("c", topics: ["Materials", "Engineering", " "]),
            item("a", topics: ["Physics", "Physics"]),
        ]
        XCTAssertEqual(NextCreatorPage.topics(items), ["Engineering", "Physics", "DIY", "Materials"])
        XCTAssertEqual(NextCreatorPage.topics(items, limit: 2), ["Engineering", "Physics"])
    }

    func testRelatedCreatorsShareTheTopicMostItemsFirst() {
        let items = [
            item("1", creator: "Rivet", topics: ["Engineering"]),
            item("2", creator: "Tidewater", topics: ["engineering"]),
            item("3", creator: "Tidewater", topics: ["Engineering"]),
            item("4", creator: "Northwind Labs", topics: ["Engineering"]),
            item("5", creator: "Slow Money", topics: ["Economics"]),
            item("6", creator: "Atlas", topics: ["Engineering"]),
        ]
        XCTAssertEqual(
            NextCreatorPage.related(topic: "Engineering", items: items, excluding: "Northwind Labs"),
            ["Tidewater", "Atlas", "Rivet"])
        XCTAssertEqual(NextCreatorPage.related(topic: "Engineering", items: items, excluding: "X", limit: 1), ["Tidewater"])
    }

    func testPublicationAndLatest() {
        let items = [
            item("a", type: "article", creator: "Ada Moreno", source: "Margins"),
            item("b", type: "article", creator: "Ada Moreno", source: "Margins"),
            item("c", type: "article", creator: "Ada Moreno", source: "Ada Moreno"),
        ]
        XCTAssertEqual(NextCreatorPage.publication(items, creator: "Ada Moreno"), "Margins")
        XCTAssertNil(NextCreatorPage.publication([items[2]], creator: "Ada Moreno"))

        let newest = item("new", status: "received", savedDaysAgo: nil, publishedDaysAgo: 0)
        let older = item("old", savedDaysAgo: 4)
        let done = item("done", savedDaysAgo: 1, completedDaysAgo: 0)
        XCTAssertEqual(NextCreatorPage.latest(new: [newest], saved: [older], finished: [done])?.id, "new")
        XCTAssertEqual(NextCreatorPage.latest(new: [], saved: [], finished: [done])?.id, "done")
        XCTAssertNil(NextCreatorPage.latest(new: [], saved: [], finished: []))
    }

    func testInformationFacts() {
        let following = NextCreatorSubscription(id: "sub", sourceId: nil, createdAt: "2026-03-12T09:00:00Z")
        let page = NextCreatorPage(record: record(subscription: following))
        let items = [item("a", duration: 3600), item("b", duration: 1200), item("c", status: "received", duration: 600)]
        let facts = page.information(items: items, now: now, timeZone: utc)
        XCTAssertEqual(facts.map(\.label), ["Platform", "Following since", "In your library", "Time saved"])
        XCTAssertEqual(facts.map(\.value), ["YouTube", "12 Mar 2026", "35 videos", "1 hr 20 min"])
    }

    // MARK: Monograms

    func testMonogramsAreDeterministic() {
        XCTAssertEqual(NextLibraryText.monogram("Ada Moreno"), "A")
        XCTAssertEqual(NextLibraryText.monogram("  @kestrel"), "K")
        XCTAssertEqual(NextLibraryText.monogram("42 Labs"), "4")
        XCTAssertEqual(NextLibraryText.monogram("!!"), "?")
        XCTAssertEqual(NextLibraryText.monogramColor(for: "Ada Moreno"), NextLibraryText.monogramColor(for: "Ada Moreno"))
        XCTAssertEqual(NextLibraryText.monogramColor(for: "Ada Moreno"), NextLibraryText.monogramColor(for: "ada moreno"))
        XCTAssertEqual(NextLibraryText.hash("Ada Moreno"), NextLibraryText.hash("Ada Moreno"))
        XCTAssertNotEqual(NextLibraryText.hue(for: "Ada Moreno"), NextLibraryText.hue(for: "Field Notes"))
        // The page colour is darker than the tile.
        let tile = NextLibraryText.monogramColor(for: "Ada Moreno")
        let page = NextLibraryText.monogramTint(for: "Ada Moreno")
        XCTAssertLessThan(Int(page.red) + Int(page.green) + Int(page.blue), Int(tile.red) + Int(tile.green) + Int(tile.blue))
    }

    // MARK: Derived record (a server without GET /v1/creators)

    func testCreatorRecordDerivedFromItems() {
        let items = [
            item("n", status: "received", savedDaysAgo: nil, publishedDaysAgo: 0),
            item("s1", savedDaysAgo: 1, position: 30, unit: "seconds"),
            item("s2", savedDaysAgo: 2),
            item("s2", savedDaysAgo: 2),
            item("f", savedDaysAgo: 9, completedDaysAgo: 8),
            item("ar", archived: true, savedDaysAgo: 12),
            item("arf", archived: true, savedDaysAgo: 14, completedDaysAgo: 13),
            item("gone", status: "dismissed", savedDaysAgo: nil),
            item("other", creator: "Someone Else"),
        ]
        let record = NextLibraryDerivation.creator(named: "Northwind Labs", from: items)!
        XCTAssertEqual(record.platform, "youtube")
        XCTAssertEqual(record.kind, "channel")
        XCTAssertEqual(record.types, ["video": 6])
        XCTAssertEqual(
            record.counts, NextCreatorCounts(total: 6, saved: 2, inProgress: 1, finished: 2, inbox: 1, archived: 2))
        XCTAssertEqual(record.url, "https://example.test/@Northwind Labs")
        XCTAssertTrue(record.followable)
        XCTAssertNil(record.subscription)
        XCTAssertNil(NextLibraryDerivation.creator(named: "Nobody", from: items))

        let page = NextCreatorPage(record: record)
        XCTAssertEqual(page.kind, .channel)
        XCTAssertEqual(page.savedTotal, 5)
        XCTAssertEqual(page.countsLine, "5 saved · 2 finished · 1 new")

        let x = NextLibraryDerivation.creator(named: "K", from: [item("p", type: "post", platform: "x", creator: "K")])!
        XCTAssertEqual(x.kind, "account")
        XCTAssertFalse(x.followable)
    }
}
