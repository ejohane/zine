import Foundation
import XCTest
@testable import ZineCore

final class NextBookmarkPageTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-03T12:00:00Z")!

    /// Decoded rather than built, so new optional fields on the models do not touch these tests.
    private func item(_ json: String) -> NextItem {
        try! JSONDecoder().decode(NextItem.self, from: Data(json.utf8))
    }

    private func video(
        status: String = "saved", archived: Bool = false, progress: String = "{}", extra: String = "",
        occurrences: String = "[]", platform: String = "youtube", creator: String = "\"Fireship\""
    ) -> NextItem {
        item(#"""
        {"id":"v1","status":"\#(status)","archived":\#(archived),"savedAt":"2026-11-23T10:00:00Z",
         "progress":\#(progress),"occurrences":\#(occurrences),
         "content":{"url":"https://www.youtube.com/watch?v=abc","platform":"\#(platform)","type":"video",
           "title":"  Rust in 100 seconds ","creator":\#(creator),"durationSeconds":3600,
           "publishedAt":"2025-06-01T12:00:00Z"\#(extra)}}
        """#)
    }

    private func page(_ item: NextItem, finished: Bool = false, loaded: Bool = true, count: Int = 0) -> NextBookmarkPage {
        NextBookmarkPage(item: item, isFinished: finished, siblingsLoaded: loaded, siblingCount: count, now: now)
    }

    // MARK: Meta line

    func testMetaLineGivesKindLengthAndPublishedDate() {
        let page = page(video())
        XCTAssertEqual(page.title, "Rust in 100 seconds")
        XCTAssertNil(page.left)
        XCTAssertEqual(page.meta, ["Video", "1 hr", "Published 1 Jun 2025"])
        XCTAssertEqual(page.actionLabel, "Open in YouTube")
        XCTAssertEqual(page.sourceMark, .asset("YouTubeLogo"))
        XCTAssertEqual(page.host, "youtube.com")
    }

    func testSomethingStartedShowsWhatIsLeftInsteadOfItsLength() {
        let started = video(progress: #"{"position":1500,"unit":"seconds"}"#)
        XCTAssertEqual(page(started).left, "35 min")
        XCTAssertEqual(page(started).meta, ["Video", "Published 1 Jun 2025"])
        // At least a minute is left, and nothing once it is finished.
        XCTAssertEqual(page(video(progress: #"{"position":3599,"unit":"seconds"}"#)).left, "1 min")
        XCTAssertNil(page(started, finished: true).left)
        XCTAssertNil(page(video(progress: #"{"position":0.5,"unit":"fraction"}"#)).left)
    }

    func testTitleFallsBackToTheHost() {
        let untitled = item(#"{"id":"a","status":"saved","archived":false,"progress":{},"content":{"url":"https://www.example.com/x","type":"article"}}"#)
        XCTAssertEqual(page(untitled).title, "example.com")
        XCTAssertEqual(page(untitled).meta, ["Article"])
        XCTAssertEqual(page(untitled).actionLabel, "Open example.com")
        XCTAssertEqual(page(untitled).sourceMark, .symbol("safari.fill"))
    }

    // MARK: No facts

    /// Every string the page holds, however deep.
    private func strings(_ value: Any) -> [String] {
        if let text = value as? String { return [text] }
        return Mirror(reflecting: value).children.flatMap { strings($0.value) }
    }

    /// How it arrived, when it was saved, where it is and the original's address are not on the
    /// page (Erik, 4 Dec 2026); the toolbar's "Open original" and the Open button stay.
    func testThePageSaysNothingOfHowItArrivedOrWhenItWasSaved() {
        let arrived = video(archived: true, occurrences: #"[{"route":"subscription"}]"#)
        for item in [arrived, video(status: "received"), video(status: "dismissed")] {
            for finished in [false, true] {
                let words = strings(page(item, finished: finished, count: 2)).joined(separator: "\n")
                for fact in ["Arrived from", "subscription", "Saved", "In your inbox", "Dismissed", "Archived",
                             "Finished", "Opened"] {
                    XCTAssertFalse(words.contains(fact), "\(fact) in \(words)")
                }
            }
        }
        XCTAssertEqual(page(arrived).meta, ["Video", "1 hr", "Published 1 Jun 2025"])
    }

    // MARK: Sections

    func testMoreFromIsExpectedWhileTheListLoadsAndWhenItHasRows() {
        XCTAssertTrue(page(video(), loaded: false).expectSiblings)
        XCTAssertFalse(page(video(), loaded: true, count: 0).expectSiblings)
        XCTAssertTrue(page(video(), loaded: true, count: 2).expectSiblings)
        // Nothing to look up without a creator or a platform.
        XCTAssertFalse(page(video(platform: ""), loaded: false).expectSiblings)
    }

    // MARK: Description

    func testHeroDescriptionIsTheCreatorsProseAndTheSummaryBecomesAGlance() {
        let described = video(extra: #","summary":"Short.","description":"A tour of Rust.\n\n0:00 Intro\n1:00 Next","topics":["Rust"]"#)
        let page = page(described, count: 1)
        let hero = page.heroDescription
        XCTAssertEqual(hero?.short, "A tour of Rust.")
        XCTAssertEqual(hero?.isSummary, false)
        XCTAssertNotNil(hero?.full)
        XCTAssertEqual(hero?.expandedText, hero?.full)
        XCTAssertEqual(page.glance, "Short.")
    }

    func testWithoutProseTheSummaryIsTheDescriptionAndIsNotRepeated() {
        let summaryOnly = page(video(extra: #","summary":"Short.""#))
        XCTAssertEqual(summaryOnly.heroDescription,
                       NextBookmarkDescription(short: "Short.", full: nil, isSummary: true))
        XCTAssertEqual(summaryOnly.heroDescription?.expandedText, "Short.")
        XCTAssertNil(summaryOnly.glance)
        XCTAssertFalse(summaryOnly.sideSections.contains(.glance))
        XCTAssertFalse(summaryOnly.bandSections.contains(.glance))
        XCTAssertNil(page(video()).heroDescription)
    }

    func testAPostsDescriptionIsItsSummaryNeverItsOwnWords() {
        let post = item(#"{"id":"p","status":"saved","archived":false,"progress":{},"content":{"url":"https://x.com/a/status/1","platform":"x","type":"post","creator":"A","summary":"S.","description":"words"}}"#)
        let beside = page(post, count: 1)
        XCTAssertEqual(beside.about, "")
        XCTAssertEqual(beside.heroDescription?.short, "S.")
        XCTAssertNil(beside.glance)
    }

    // MARK: Layout

    func testTheSideListIsChaptersThenMoreFromThenNothing() {
        let chaptered = video(extra: #","chapters":[{"startSeconds":0,"title":"Intro"},{"startSeconds":60,"title":"End"}]"#)
        XCTAssertEqual(page(chaptered, count: 3).sideList, .chapters)
        XCTAssertEqual(page(video(), count: 3).sideList, .siblings)
        XCTAssertEqual(page(video(), loaded: false).sideList, .siblings, "Still loading: keep its place")
        XCTAssertEqual(page(video(), count: 0).sideList, .none)
    }

    private let linked = #","description":"A tour.\nReplit https://replit.com\nZed https://zed.dev""#
    private let chapterList = #","chapters":[{"startSeconds":0,"title":"Intro"},{"startSeconds":60,"title":"End"}]"#

    func testSideHoldsOnlyTheListAndTheBandHasTheLinksAfterPeopleAndEndsWithNotes() {
        let full = video(extra: #","summary":"Short.","description":"A tour.\nReplit https://replit.com\nZed https://zed.dev","topics":["Rust"],"entities":[{"name":"Ada","kind":"person"}]"#)
        let page = page(full, count: 2)
        XCTAssertEqual(page.sideSections, [.siblings])
        XCTAssertEqual(page.bandSections, [.people, .links, .glance, .topics, .notes])
    }

    func testMoreFromBecomesCardsInTheBandWhenChaptersTakeTheSide() {
        let chaptered = video(extra: chapterList)
        XCTAssertEqual(page(chaptered, count: 2).sideSections, [.chapters])
        XCTAssertEqual(page(chaptered, count: 2).bandSections, [.siblingCards, .notes])
        XCTAssertEqual(page(chaptered, count: 0).bandSections, [.notes])
        XCTAssertEqual(page(video(extra: chapterList + linked), count: 2).bandSections, [.siblingCards, .links, .notes])
    }

    func testWithNoListTheGlanceAndTopicsMoveBesideTheHeroAndTheLinksStayBelow() {
        let lone = video(extra: #","summary":"Short.","description":"A tour.","topics":["Rust"]"#)
        let page = page(lone, count: 0)
        XCTAssertEqual(page.sideSections, [.glance, .topics])
        XCTAssertEqual(page.bandSections, [.notes])
        XCTAssertEqual(self.page(video(), count: 0).sideSections, [])
        let linkedOnly = self.page(video(extra: linked), count: 0)
        XCTAssertEqual(linkedOnly.sideSections, [])
        XCTAssertEqual(linkedOnly.bandSections, [.links, .notes])
    }

    /// Links from the description are in the band, never in the list beside the hero, whatever
    /// that list holds or is waiting for.
    func testLinksAreAlwaysInTheBandAndNeverBesideTheHero() {
        let summary = #","summary":"Short.","topics":["Rust"],"entities":[{"name":"Ada","kind":"person"}]"#
        for extra in [linked, linked + chapterList, linked + summary, linked + chapterList + summary] {
            for (loaded, count) in [(false, 0), (true, 0), (true, 3)] {
                let page = page(video(extra: extra), loaded: loaded, count: count)
                XCTAssertEqual(page.links.count, 2)
                XCTAssertFalse(page.sideSections.contains(.links), extra)
                XCTAssertEqual(page.bandSections.filter { $0 == .links }.count, 1, extra)
                XCTAssertEqual(page.bandSections.last, .notes)
            }
        }
        XCTAssertFalse(page(video(), count: 3).bandSections.contains(.links))
    }

    // MARK: People

    func testMentionsGiveInitialsAndARole() {
        let podcast = item(#"{"id":"e","status":"saved","archived":false,"progress":{},"content":{"url":"https://example.com/e","type":"podcast_episode","creator":"David Senra","entities":[{"name":"Rust","kind":"programming_language"},{"name":"david senra","kind":"person"},{"name":"Carl Pei","kind":"person"},{"name":"Plain"}]}}"#)
        let page = page(podcast)
        XCTAssertEqual(page.mentions, [
            NextBookmarkMention(name: "david senra", initials: "DS", role: "Host", isCreator: true),
            NextBookmarkMention(name: "Carl Pei", initials: "CP", role: "Mentioned"),
            NextBookmarkMention(name: "Rust", initials: "R", role: "Programming language"),
            NextBookmarkMention(name: "Plain", initials: "P", role: "Mentioned"),
        ])
        XCTAssertEqual(page.mentionsHeading, "People and things mentioned")
        let ada = NextEntity(name: "Ada", kind: "person")
        XCTAssertEqual(NextBookmarkPage.role(ada, creator: "Ada", kind: .video), "Creator")
        XCTAssertEqual(NextBookmarkPage.role(ada, creator: "Ada", kind: .article), "Author")
        XCTAssertEqual(NextBookmarkPage.role(ada, creator: nil, kind: .podcast), "Mentioned")
        // Only a person named as the creator is the creator; a thing of the same name is not.
        XCTAssertTrue(NextBookmarkPage.isCreator(ada, creator: "ADA"))
        XCTAssertFalse(NextBookmarkPage.isCreator(ada, creator: nil))
        XCTAssertFalse(NextBookmarkPage.isCreator(NextEntity(name: "Ada", kind: "company"), creator: "Ada"))
    }

    func testMentionsHeadingNamesWhatIsThere() {
        let people = video(extra: #","entities":[{"name":"Ada","kind":"person"}]"#)
        let things = video(extra: #","entities":[{"name":"Rust","kind":"technology"}]"#)
        XCTAssertEqual(page(people).mentionsHeading, "People")
        XCTAssertEqual(page(things).mentionsHeading, "Mentioned")
    }

    func testArchiveIsOfferedOnlyForASaveNotYetArchived() {
        XCTAssertTrue(NextBookmarkPage.canArchive(status: "saved", isBookmarked: true))
        XCTAssertFalse(NextBookmarkPage.canArchive(status: "saved", isBookmarked: false))
        XCTAssertFalse(NextBookmarkPage.canArchive(status: "received", isBookmarked: false))
        XCTAssertFalse(NextBookmarkPage.canArchive(status: nil, isBookmarked: true))
    }

    func testChaptersAndLinksShowOnlyWhenThereIsMoreThanOne() {
        let one = video(extra: #","chapters":[{"startSeconds":0,"title":"Intro"}],"description":"Replit https://replit.com""#)
        XCTAssertEqual(page(one).chapters, [])
        XCTAssertEqual(page(one).links, [])
        let two = video(extra: #","chapters":[{"startSeconds":0,"title":"Intro"},{"startSeconds":60,"title":""},{"startSeconds":90,"title":"End"}],"description":"Replit https://replit.com\nZed https://zed.dev""#)
        XCTAssertEqual(page(two).chapters.map(\.title), ["Intro", "End"])
        XCTAssertEqual(page(two).links.map(\.label), ["Replit", "Zed"])
    }

    func testEntitiesSplitIntoPeopleAndThings() {
        let mentioned = video(extra: #","entities":[{"name":"Ada Lovelace","kind":"person"},{"name":"Rust","kind":"technology"},{"name":"Plain"}]"#)
        XCTAssertEqual(page(mentioned).people.map(\.name), ["Ada Lovelace"])
        XCTAssertEqual(page(mentioned).mentioned.map(\.name), ["Rust", "Plain"])
    }

    // MARK: Words

    func testButtonLabelsMatchTheWeb() {
        XCTAssertEqual(NextBookmarkPage.bookmarkLabel(true), "Saved. Tap to archive")
        XCTAssertEqual(NextBookmarkPage.bookmarkLabel(false), "Save")
        XCTAssertEqual(NextBookmarkPage.finishedLabel(true), "Mark as not finished")
        XCTAssertEqual(NextBookmarkPage.finishedLabel(false), "Mark as finished")
        XCTAssertNil(NextBookmarkPage.groupTitle(.saved))
        XCTAssertEqual(NextBookmarkPage.groupTitle(.feed), "From your feed, not saved")
        XCTAssertEqual(NextBookmarkPage.groupTitle(.finished), "Finished")
        XCTAssertEqual(NextBookmarkPage.showAllSiblings(12, showingAll: false), "Show all 12")
        XCTAssertEqual(NextBookmarkPage.showAllSiblings(12, showingAll: true), "Show fewer")
        XCTAssertEqual(NextBookmarkPage.showAllLinks(9, showingAll: false), "Show all 9 links")
    }

    func testSiblingLabelSkipsTitlesThatAreOnlyTheAuthorOrALink() {
        let titled = item(#"{"id":"s","status":"saved","archived":false,"progress":{},"content":{"url":"https://x.com/a/status/2","type":"post","title":"A","description":"\n First line \nsecond"}}"#)
        XCTAssertEqual(NextBookmarkPage.siblingLabel(titled, creator: "A"), "First line")
        XCTAssertEqual(NextBookmarkPage.siblingLabel(titled, creator: "B"), "A")
        let linked = item(#"{"id":"s","status":"saved","archived":false,"progress":{},"content":{"url":"https://example.com/p","type":"article","title":"https://example.com/p"}}"#)
        XCTAssertEqual(NextBookmarkPage.siblingLabel(linked, creator: nil), "https://example.com/p")
        let bare = item(#"{"id":"s","status":"saved","archived":false,"progress":{},"content":{"url":"https://www.example.com/p","type":"article"}}"#)
        XCTAssertEqual(NextBookmarkPage.siblingLabel(bare, creator: nil), "example.com")
    }

    func testSiblingMetaGivesLengthAndWhenItWasSaved() {
        XCTAssertEqual(NextBookmarkPage.siblingMeta(video(), now: now), "1 hr · Saved 23 Nov")
        let unsaved = item(#"{"id":"s","status":"received","archived":false,"progress":{},"content":{"url":"https://e.com","type":"article","publishedAt":"2026-11-02T12:00:00"}}"#)
        XCTAssertEqual(NextBookmarkPage.siblingMeta(unsaved, now: now), "2 Nov")
    }

    func testPostBylineJoinsHandleAndDay() {
        let post = NextPost(id: "1", name: "A", handle: "@a", avatarURL: nil, date: "2026-11-23T10:00:00Z",
                            headline: nil, text: "hi", pictures: [])
        XCTAssertEqual(NextBookmarkPage.postByline(post, now: now), "@a · 23 Nov")
    }

    // MARK: Gate

    func testGateLooksUpOnlyWebLinksWithTheSwitchOn() {
        let link = URL(string: "https://example.com/a")!
        XCTAssertEqual(NextBookmarkGateDecision.start(enabled: true, hasClient: true, url: link),
                       .resolve("https://example.com/a"))
        XCTAssertEqual(NextBookmarkGateDecision.start(enabled: false, hasClient: true, url: link), .legacy)
        XCTAssertEqual(NextBookmarkGateDecision.start(enabled: true, hasClient: false, url: link), .legacy)
        XCTAssertEqual(NextBookmarkGateDecision.start(enabled: true, hasClient: true, url: nil), .legacy)
        XCTAssertEqual(NextBookmarkGateDecision.start(
            enabled: true, hasClient: true, url: URL(string: "spotify:episode:1")!), .legacy)
        XCTAssertEqual(NextBookmarkGateDecision.start(
            enabled: true, hasClient: true, url: URL(string: "file:///tmp/a")!), .legacy)
    }

    func testGateFallsBackToTheOldPageForNoMatchOrAFailure() {
        let found = video()
        XCTAssertEqual(NextBookmarkGateDecision.finish(.success(found)), .page(found))
        XCTAssertEqual(NextBookmarkGateDecision.finish(.success(nil)), .legacy)
        XCTAssertEqual(NextBookmarkGateDecision.finish(.failure(NextAPIError.invalidResponse)), .legacy)
    }

    // MARK: Palette

    func testPaletteIsNeutralWithTheColourOffAndNearBlackUntilATintArrives() {
        let tint = NextPageTint.Color(red: 10, green: 20, blue: 30)
        XCTAssertEqual(NextBookmarkPaletteMode.resolve(colourOn: false, tint: tint), .neutral)
        XCTAssertEqual(NextBookmarkPaletteMode.resolve(colourOn: true, tint: nil), .tinted(NextPageTint.neutral))
        XCTAssertEqual(NextBookmarkPaletteMode.resolve(colourOn: true, tint: tint), .tinted(tint))
        XCTAssertEqual(NextPageTint.neutral.hex, "#141416")
    }

    func testPageColourCountsOnlyWhileThePageIsOn() {
        XCTAssertFalse(NextBookmarkPreference.usesPageColour(pageEnabled: false, colourEnabled: true))
        XCTAssertTrue(NextBookmarkPreference.usesPageColour(pageEnabled: true, colourEnabled: true))
    }

    // MARK: Pixels

    func testUnpremultiplyGivesTheStraightAlphaACanvasReturns() {
        // Opaque pixels are unchanged; transparent ones are zero; half-covered ones are scaled back up.
        let premultiplied: [UInt8] = [200, 100, 50, 255, 9, 9, 9, 0, 64, 32, 0, 128]
        XCTAssertEqual(NextBookmarkPixels.unpremultiplied(premultiplied),
                       [200, 100, 50, 255, 0, 0, 0, 0, 128, 64, 0, 128])
        // Never above 255, even for values a premultiplied buffer should not hold.
        XCTAssertEqual(NextBookmarkPixels.unpremultiplied([200, 0, 0, 100]), [255, 0, 0, 100])
    }

    func testUnpremultipliedHalfCoveredColourStillCountsForTheTint() {
        // A red half-covered (alpha 128) square: premultiplied it would read as dark red, too dark.
        var pixels: [UInt8] = []
        for _ in 0..<(32 * 32) { pixels += [110, 20, 20, 128] }
        let straight = NextBookmarkPixels.unpremultiplied(pixels)
        XCTAssertNotEqual(NextPageTint.tint(fromRGBA: straight), NextPageTint.neutral)
    }

    // MARK: Title size

    func testHeroTypeIsOneModestSizeWithTheCreatorSmaller() {
        // The ramp's reading size for the title, its body size for the creator, at every width.
        XCTAssertEqual(NextBookmarkTitleScale.titleSize, 17)
        XCTAssertEqual(NextBookmarkTitleScale.creatorSize, 15)
        XCTAssertLessThan(NextBookmarkTitleScale.creatorSize, NextBookmarkTitleScale.titleSize)
        XCTAssertEqual(NextBookmarkTitleScale.creatorAvatarSize, 26)
        // The title token is 21pt with -0.63pt tracking (-0.03em); at 17pt that is -0.51pt.
        XCTAssertEqual(NextBookmarkTitleScale.tracking(base: 21, baseTracking: -0.63, size: 17), -0.51, accuracy: 0.0001)
        XCTAssertEqual(NextBookmarkTitleScale.tracking(base: 0, baseTracking: -0.63, size: 17), 0)
    }
}
