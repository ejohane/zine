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

    func testMetaLineGivesLengthAndSource() {
        let page = page(video())
        XCTAssertEqual(page.title, "Rust in 100 seconds")
        XCTAssertNil(page.left)
        XCTAssertEqual(page.meta, ["1 hr", "YouTube"])
        XCTAssertEqual(page.published, "1 Jun 2025")
        XCTAssertEqual(page.actionLabel, "Open in YouTube")
        XCTAssertEqual(page.sourceMark, .asset("YouTubeLogo"))
        XCTAssertEqual(page.host, "youtube.com")
    }

    func testSomethingStartedShowsWhatIsLeftInsteadOfItsLength() {
        let started = video(progress: #"{"position":1500,"unit":"seconds"}"#)
        XCTAssertEqual(page(started).left, "35 min")
        XCTAssertEqual(page(started).meta, ["YouTube"])
        // At least a minute is left, and nothing once it is finished.
        XCTAssertEqual(page(video(progress: #"{"position":3599,"unit":"seconds"}"#)).left, "1 min")
        XCTAssertNil(page(started, finished: true).left)
        XCTAssertNil(page(video(progress: #"{"position":0.5,"unit":"fraction"}"#)).left)
    }

    func testTitleFallsBackToTheHost() {
        let untitled = item(#"{"id":"a","status":"saved","archived":false,"progress":{},"content":{"url":"https://www.example.com/x","type":"article"}}"#)
        XCTAssertEqual(page(untitled).title, "example.com")
        XCTAssertEqual(page(untitled).meta, ["example.com"])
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
        XCTAssertEqual(page(arrived).meta, ["1 hr", "YouTube"])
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
        XCTAssertEqual(page.bandSections, [.people, .links, .glance, .topics, .information, .notes])
    }

    func testMoreFromBecomesCardsInTheBandWhenChaptersTakeTheSide() {
        let chaptered = video(extra: chapterList)
        XCTAssertEqual(page(chaptered, count: 2).sideSections, [.chapters])
        XCTAssertEqual(page(chaptered, count: 2).bandSections, [.siblingCards, .information, .notes])
        XCTAssertEqual(page(chaptered, count: 0).bandSections, [.information, .notes])
        XCTAssertEqual(
            page(video(extra: chapterList + linked), count: 2).bandSections, [.siblingCards, .links, .information, .notes])
    }

    func testWithNoListTheGlanceAndTopicsMoveBesideTheHeroAndTheLinksStayBelow() {
        let lone = video(extra: #","summary":"Short.","description":"A tour.","topics":["Rust"]"#)
        let page = page(lone, count: 0)
        XCTAssertEqual(page.sideSections, [.glance, .topics])
        XCTAssertEqual(page.bandSections, [.information, .notes])
        XCTAssertEqual(self.page(video(), count: 0).sideSections, [])
        let linkedOnly = self.page(video(extra: linked), count: 0)
        XCTAssertEqual(linkedOnly.sideSections, [])
        XCTAssertEqual(linkedOnly.bandSections, [.links, .information, .notes])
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
        XCTAssertEqual(page.mentionsHeading, "People & Mentions")
        let ada = NextEntity(name: "Ada", kind: "person")
        XCTAssertEqual(NextBookmarkPage.role(ada, creator: "Ada", kind: .video), "Creator")
        XCTAssertEqual(NextBookmarkPage.role(ada, creator: "Ada", kind: .article), "Author")
        XCTAssertEqual(NextBookmarkPage.role(ada, creator: nil, kind: .podcast), "Mentioned")
        // Only a person named as the creator is the creator; a thing of the same name is not.
        XCTAssertTrue(NextBookmarkPage.isCreator(ada, creator: "ADA"))
        XCTAssertFalse(NextBookmarkPage.isCreator(ada, creator: nil))
        XCTAssertFalse(NextBookmarkPage.isCreator(NextEntity(name: "Ada", kind: "company"), creator: "Ada"))
    }

    private func person(_ id: String, _ name: String, makes: [(String, String)] = [], image: String? = nil) -> NextPersonSummary {
        NextPersonSummary(
            id: id, name: name, imageUrl: image,
            makes: makes.map { NextPersonMake(creator: $0.0, role: $0.1, platform: nil, kind: nil, following: false) },
            links: [], following: false, total: 1, newCount: 0, latestAt: nil)
    }

    func testKnownPeopleOpenTheirPagesAndTheCreatorsPeopleLead() {
        let podcast = item(#"{"id":"e","status":"saved","archived":false,"progress":{},"content":{"url":"https://example.com/e","type":"podcast_episode","creator":"Two Hosts Pod","entities":[{"name":"Dr. Anna Lée","kind":"person"},{"name":"Carl Pei","kind":"person"},{"name":"Rust","kind":"technology"}]}}"#)
        var page = page(podcast)
        XCTAssertNil(page.mentions.first?.personID)
        page.known = [
            person("per_anna", "Anna Lee", makes: [("Two Hosts Pod", "host")], image: "https://img/anna"),
            person("per_bo", "Bo Martin", makes: [("Two Hosts Pod", "host")]),
            person("per_owner", "Owner Person", makes: [("Two Hosts Pod", "maker")]),
            // Named the same as a thing: only people are linked.
            person("per_rust", "Rust"),
        ]
        XCTAssertEqual(page.mentions, [
            NextBookmarkMention(name: "Bo Martin", initials: "BM", role: "Host", personID: "per_bo"),
            NextBookmarkMention(name: "Owner Person", initials: "OP", role: "Host", isCreator: true, personID: "per_owner"),
            NextBookmarkMention(name: "Dr. Anna Lée", initials: "DL", role: "Host", personID: "per_anna", imageURL: "https://img/anna"),
            NextBookmarkMention(name: "Carl Pei", initials: "CP", role: "Mentioned"),
            NextBookmarkMention(name: "Rust", initials: "R", role: "Technology"),
        ])
        XCTAssertEqual(page.mentionsHeading, "People & Mentions")
        XCTAssertEqual(page.personNames, ["Dr. Anna Lée", "Carl Pei"])
    }

    func testSeveralAuthorsAreSeveralPeople() {
        let book = item(#"{"id":"b","status":"saved","archived":false,"progress":{},"content":{"url":"https://www.amazon.com/dp/B079WVJZCH","platform":"web","type":"book","creator":"Bradley Hope, Tom Wright","authors":["Bradley Hope","Tom Wright"],"entities":[{"name":"Jho Low","kind":"person"},{"name":"Tom Wright","kind":"person"}]}}"#)
        var page = page(book)
        // Before the People tab answers.
        XCTAssertEqual(page.mentions, [
            NextBookmarkMention(name: "Bradley Hope", initials: "BH", role: "Author"),
            NextBookmarkMention(name: "Tom Wright", initials: "TW", role: "Author"),
            NextBookmarkMention(name: "Jho Low", initials: "JL", role: "Mentioned"),
        ])
        page.known = [
            person("per_tom", "Tom Wright", makes: [("Bradley Hope, Tom Wright", "maker")], image: "https://img/tom"),
            person("per_brad", "Bradley Hope", makes: [("Bradley Hope, Tom Wright", "maker")]),
        ]
        XCTAssertEqual(page.mentions, [
            NextBookmarkMention(name: "Bradley Hope", initials: "BH", role: "Author", personID: "per_brad"),
            NextBookmarkMention(name: "Tom Wright", initials: "TW", role: "Author", personID: "per_tom", imageURL: "https://img/tom"),
            NextBookmarkMention(name: "Jho Low", initials: "JL", role: "Mentioned"),
        ])
        XCTAssertTrue(page.information.contains(NextBookmarkFact(label: "Authors", value: "Bradley Hope, Tom Wright")))
        // The cache keeps them, and a single creator has none.
        let kept = try! JSONDecoder().decode(NextContent.self, from: JSONEncoder().encode(book.content))
        XCTAssertEqual(kept.authors, ["Bradley Hope", "Tom Wright"])
        XCTAssertEqual(self.page(video()).authors, [])
    }

    func testABylineComesWithTheCardAndIsKept() throws {
        let read = item(#"{"id":"a","status":"saved","archived":false,"progress":{},"content":{"url":"https://weekly.example/x","type":"article","creator":"Anna Lee","byline":{"kind":"site","name":"The Weekly","imageUrl":null,"personId":null}}}"#)
        let byline = NextByline(kind: "site", name: "The Weekly", imageUrl: nil, personId: nil)
        XCTAssertEqual(read.content.byline, byline)
        // A page opened from a card, or from the cache, has its line from the first frame.
        XCTAssertEqual(NextItem(preview: read.asHomeCard).content.byline, byline)
        XCTAssertEqual(try JSONDecoder().decode(NextItem.self, from: JSONEncoder().encode(read)).content.byline, byline)
        // Without one, or with one that makes no sense, the creator line stands.
        XCTAssertNil(video().content.byline)
        let odd = item(#"{"id":"a","status":"saved","archived":false,"progress":{},"content":{"url":"https://weekly.example/x","type":"article","byline":7}}"#)
        XCTAssertNil(odd.content.byline)
    }

    func testHostsLeadGuestsAndEveryoneShowsOnce() {
        // The item names a guest before its hosts, and one guest twice in two spellings.
        let podcast = item(#"{"id":"e","status":"saved","archived":false,"progress":{},"content":{"url":"https://example.com/e","type":"podcast_episode","creator":"Two Hosts Pod","entities":[{"name":"Carl Pei","kind":"person"},{"name":"Rust","kind":"technology"},{"name":"Anna Lee","kind":"person"},{"name":"carl pei","kind":"person"},{"name":"Two Hosts Pod","kind":"person"},{"name":"Dr. Anna Lée","kind":"person"},{"name":"山田 太郎","kind":"person"},{"name":"佐藤 花子","kind":"person"}]}}"#)
        var page = page(podcast)
        page.known = [
            person("per_anna", "Anna Lee", makes: [("Two Hosts Pod", "host")]),
            person("per_bo", "Bo Martin", makes: [("Two Hosts Pod", "host")]),
        ]
        XCTAssertEqual(page.mentions.map(\.name), [
            "Bo Martin", "Anna Lee", "Two Hosts Pod", "Carl Pei", "山田 太郎", "佐藤 花子", "Rust",
        ])
        XCTAssertEqual(page.mentions.map(\.role), ["Host", "Host", "Host", "Mentioned", "Mentioned", "Mentioned", "Technology"])
    }

    func testPeopleMatchAsTheAPIJoinsThem() {
        let podcast = item(#"{"id":"e","status":"saved","archived":false,"progress":{},"content":{"url":"https://example.com/e","type":"podcast_episode","creator":"Modern Wisdom","entities":[{"name":"Robert C. Martin","kind":"person"},{"name":"Chris Willx","kind":"person"},{"name":"Conan O'Brien","kind":"person"}]}}"#)
        var page = page(podcast)
        var chris = person("per_chris", "Chris Williamson", makes: [("Modern Wisdom", "host")])
        chris.links = [NextPersonLink(platform: "x", handle: "chriswillx", url: "https://x.com/chriswillx", source: "web")]
        page.known = [chris, person("per_bob", "Robert 'Uncle Bob' Martin"), person("per_conan", "Conan Brien")]
        // The host named by his handle leads, once, and is not repeated as a maker.
        XCTAssertEqual(page.mentions.map(\.personID), ["per_chris", "per_bob", nil])
        XCTAssertEqual(page.mentions.first?.role, "Host")
        XCTAssertEqual(NextBookmarkPage.joinKey("Antonio G. Di Benedetto"), "antoniodibenedetto")
        XCTAssertEqual(NextBookmarkPage.joinKey("Conan O'Brien"), "conanobrien")
    }

    func testTheCreatorsPeopleShowEvenWhenTheItemNamesNobody() {
        var page = page(video())
        XCTAssertFalse(page.bandSections.contains(.people))
        page.known = [person("per_jeff", "Jeff Delaney", makes: [("Fireship", "maker")])]
        XCTAssertTrue(page.bandSections.contains(.people))
        XCTAssertEqual(page.mentionsHeading, "People")
        XCTAssertEqual(page.mentions, [
            NextBookmarkMention(name: "Jeff Delaney", initials: "JD", role: "Creator", isCreator: true, personID: "per_jeff"),
        ])
    }

    func testNamesJoinAsTheAPIJoinsThem() {
        XCTAssertEqual(NextBookmarkPage.nameKey("Dr. Anna Lée"), "annalee")
        XCTAssertEqual(NextBookmarkPage.nameKey("ANNA  lee"), "annalee")
        XCTAssertEqual(NextBookmarkPage.nameKey("Prof Ada O'Neil 2"), "adaoneil2")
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

    func testFollowsTheBlogOfAnArticleFromTheWeb() {
        XCTAssertEqual(
            NextBookmarkPage.followableSite(platform: "web", type: "article", url: "https://lethain.com/2026-in-review/"),
            "lethain.com")
        XCTAssertEqual(
            NextBookmarkPage.followableSite(platform: "substack", type: "article", url: "https://www.example.substack.com/p/x"),
            "example.substack.com")
        XCTAssertNil(NextBookmarkPage.followableSite(platform: "youtube", type: "video", url: "https://youtube.com/watch?v=1"))
        XCTAssertNil(NextBookmarkPage.followableSite(platform: "x", type: "post", url: "https://x.com/a/status/1"))
        XCTAssertNil(NextBookmarkPage.followableSite(platform: "web", type: "article", url: "not a url"))
        XCTAssertEqual(
            NextBookmarkPage.followSiteMessage(.init(followed: 1, already: 0, failed: 0), site: "lethain.com"),
            "Following lethain.com. New posts will arrive in Inbox.")
        XCTAssertEqual(
            NextBookmarkPage.followSiteMessage(.init(followed: 0, already: 1, failed: 0), site: "lethain.com"),
            "You already follow lethain.com.")
        XCTAssertEqual(
            NextBookmarkPage.followSiteMessage(.init(followed: 0, already: 0, failed: 1), site: "lethain.com"),
            "Zine couldn’t find a feed for lethain.com.")
        XCTAssertEqual(NextBookmarkPage.followSiteLabel("lethain.com", following: false), "Follow lethain.com")
        XCTAssertEqual(NextBookmarkPage.followSiteLabel("lethain.com", following: true), "Following lethain.com")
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

    func testHeroTitleIsBigAndBoldWithTheCreatorSmaller() {
        // Type carries the hierarchy: a big title, the creator well under it, at every width.
        XCTAssertEqual(NextBookmarkTitleScale.titleSize, 20)
        XCTAssertEqual(NextBookmarkTitleScale.creatorSize, 17)
        XCTAssertEqual(NextBookmarkTitleScale.headlineSize, 17)
        XCTAssertLessThan(NextBookmarkTitleScale.creatorSize, NextBookmarkTitleScale.titleSize)
        XCTAssertEqual(NextBookmarkTitleScale.creatorAvatarSize, 28)
        // The title token is 21pt with -0.63pt tracking (-0.03em); at 17pt that is -0.51pt.
        XCTAssertEqual(NextBookmarkTitleScale.tracking(base: 21, baseTracking: -0.63, size: 17), -0.51, accuracy: 0.0001)
        XCTAssertEqual(NextBookmarkTitleScale.tracking(base: 0, baseTracking: -0.63, size: 17), 0)
    }

    // MARK: By kind

    private func podcast(extra: String = "") -> NextItem {
        item(#"""
        {"id":"e1","status":"saved","archived":false,"savedAt":"2026-11-23T10:00:00Z","progress":{},
         "content":{"url":"https://open.spotify.com/episode/1","platform":"spotify","type":"podcast_episode",
           "title":"Jensen's testimony","creator":"The Vergecast","durationSeconds":6300,
           "publishedAt":"2026-12-01T12:00:00Z"\#(extra)}}
        """#)
    }

    private func article(extra: String = "") -> NextItem {
        item(#"""
        {"id":"a1","status":"saved","archived":false,"progress":{},
         "content":{"url":"https://www.example.com/story","platform":"web","type":"article","title":"A story",
           "creator":"Ann Writer"\#(extra)}}
        """#)
    }

    private func post(extra: String = "") -> NextItem {
        item(#"""
        {"id":"p1","status":"saved","archived":false,"progress":{},
         "content":{"url":"https://x.com/ada/status/1","platform":"x","type":"post","title":"Ada",
           "creator":"Ada","description":"Shipping today: https://zed.dev and more"\#(extra)}}
        """#)
    }

    func testAPodcastListsTheShowsEpisodesBesideItsHeroAndItsDescriptionBelow() {
        let described = podcast(extra: #","description":"This week we talk chips.\n\nGuest https://example.com","summary":"Chips.","entities":[{"name":"David Pierce","kind":"person"}]"#)
        let page = page(described, count: 4)
        XCTAssertEqual(page.meta, ["1 hr 45 min", "Spotify"])
        XCTAssertEqual(page.sideList, .siblings)
        XCTAssertEqual(page.siblingsHeading, "Episodes")
        XCTAssertEqual(page.mentionsHeading, "Hosts & Guests")
        XCTAssertEqual(page.bandSections, [.people, .glance, .about, .information, .notes])
        XCTAssertNotNil(page.aboutText)
        // Without other episodes, its chapters take the side.
        let chaptered = podcast(extra: chapterList)
        XCTAssertEqual(self.page(chaptered, count: 0).sideList, .chapters)
        XCTAssertEqual(self.page(chaptered, count: 2).bandSections, [.chapters, .information, .notes])
    }

    func testAShowsNewEpisodesComeFirstThenSavedThenFinished() {
        XCTAssertEqual(NextBookmarkPage.groupTitle(.feed, kind: .podcast), "New")
        XCTAssertEqual(NextBookmarkPage.groupTitle(.saved, kind: .podcast), "Saved")
        let saved = [podcast(extra: "")].map { var item = $0; item.id = "s"; item.content.url = "https://e/s"; return item }
        var fresh = podcast(extra: "")
        fresh.id = "f"
        fresh.content.url = "https://e/f"
        let layout = NextBookmarkLayout(
            item: podcast(), isFinished: false, siblingsLoaded: true, saved: saved, feed: [fresh], finished: [],
            now: now)
        XCTAssertEqual(layout.everything.map(\.key), [.feed, .saved])
        XCTAssertEqual(layout.everything.first?.rows.first?.when, "2d ago")
        XCTAssertEqual(layout.everything.first?.rows.first?.length, "1 hr 45 min")
    }

    func testAnArticleShowsItsReadingTimeAndOpensBesideItsHero() {
        let read = article(extra: #","readMinutes":12,"preview":"First paragraph.\n\nSecond.","summary":"Gist.","topics":["Craft"]"#)
        let page = page(read, count: 2)
        XCTAssertEqual(page.meta, ["12 min read", "example.com"])
        XCTAssertEqual(page.sideList, .opening)
        XCTAssertEqual(page.sideSections, [.opening])
        XCTAssertEqual(page.opening, "First paragraph.\n\nSecond.")
        XCTAssertEqual(page.bandSections, [.siblingCards, .topics, .information, .notes])
        XCTAssertTrue(page.information.contains(NextBookmarkFact(label: "Reading time", value: "12 min")))
        XCTAssertTrue(page.information.contains(NextBookmarkFact(label: "Author", value: "Ann Writer")))
        // Without its text: the summary and topics beside the hero instead.
        let bare = self.page(article(extra: #","summary":"Gist.","topics":["Craft"]"#), count: 0)
        XCTAssertEqual(bare.meta, ["example.com"])
        XCTAssertEqual(bare.sideSections, [.topics])
        XCTAssertEqual(bare.heroDescription?.short, "Gist.")
    }

    func testAPostIsTitledByItsWordsAndDrawnBesideItsHeroWithItsLinks() {
        let page = page(post(), count: 3)
        XCTAssertEqual(page.title, "Shipping today: https://zed.dev and more")
        XCTAssertEqual(page.meta, ["X"])
        XCTAssertEqual(page.sideSections, [.post, .postLinks])
        XCTAssertEqual(page.bandSections, [.siblingCards, .information, .notes])
        XCTAssertEqual(page.information.first, NextBookmarkFact(label: "Source", value: "X"))
        let posts = [NextPost(id: "1", text: "See https://zed.dev/ and @ada, https://x.com/ada/status/2", pictures: [])]
        XCTAssertEqual(NextBookmarkPage.postLinks(posts).map(\.host), ["zed.dev"])
    }

    func testEpisodesSayHowRecentTheyAre() {
        XCTAssertEqual(NextBookmarkText.agoLabel("2026-12-03T08:00:00Z", now: now, timeZone: .gmt), "Today")
        XCTAssertEqual(NextBookmarkText.agoLabel("2026-12-01T08:00:00Z", now: now, timeZone: .gmt), "2d ago")
        XCTAssertEqual(NextBookmarkText.agoLabel("2026-11-20T08:00:00Z", now: now, timeZone: .gmt), "20 Nov")
        XCTAssertEqual(NextBookmarkText.sourceName(platform: "", url: "https://twitter.com/a"), "X")
        XCTAssertEqual(NextBookmarkText.sourceName(platform: "web", url: "https://www.example.com/x"), "example.com")
        XCTAssertEqual(NextBookmarkText.readLabel(12), "12 min read")
        XCTAssertNil(NextBookmarkText.readLabel(nil))
    }

    // MARK: Letterbox

    /// A 32×32 picture: `bar` black rows at the top and bottom around a coloured middle.
    private func boxed(top: Int, bottom: Int) -> [UInt8] {
        var pixels: [UInt8] = []
        for row in 0..<32 {
            let black = row < top || row >= 32 - bottom
            for _ in 0..<32 { pixels += black ? [8, 8, 8, 255] : [200, 120, 40, 255] }
        }
        return pixels
    }

    func testBlackBarsBakedIntoACoverAreFoundSoTheHeroCanCropThem() {
        XCTAssertEqual(NextBookmarkLetterbox.barFraction(rgba: boxed(top: 4, bottom: 4)), 0.125)
        XCTAssertEqual(NextBookmarkLetterbox.barFraction(rgba: boxed(top: 4, bottom: 3)), 3.0 / 32)
        // One edge only, a hairline, or a mostly dark picture are not bars.
        XCTAssertEqual(NextBookmarkLetterbox.barFraction(rgba: boxed(top: 6, bottom: 0)), 0)
        XCTAssertEqual(NextBookmarkLetterbox.barFraction(rgba: boxed(top: 1, bottom: 1)), 0)
        XCTAssertEqual(NextBookmarkLetterbox.barFraction(rgba: boxed(top: 14, bottom: 14)), 0)
        XCTAssertEqual(NextBookmarkLetterbox.barFraction(rgba: []), 0)
    }

    func testABarredCoverIsEnlargedOnlyAsFarAsItsFrameNeeds() {
        let wide = 16.0 / 9, old = 4.0 / 3
        // A 4:3 cover with 16:9 inside, in a 16:9 frame: the fill already cuts the bars, so only
        // the margin is added.
        XCTAssertEqual(NextBookmarkLetterbox.zoom(bars: 0.125, pictureAspect: old, frameAspect: wide), 0.75 / 0.71, accuracy: 1e-9)
        // In a square frame the fill cuts nothing from top and bottom.
        XCTAssertEqual(NextBookmarkLetterbox.zoom(bars: 0.125, pictureAspect: old, frameAspect: 1), 1 / 0.71, accuracy: 1e-9)
        // No bars, or a frame so wide the fill cuts far past them: no zoom.
        XCTAssertEqual(NextBookmarkLetterbox.zoom(bars: 0, pictureAspect: old, frameAspect: 1), 1)
        XCTAssertEqual(NextBookmarkLetterbox.zoom(bars: 0.125, pictureAspect: old, frameAspect: 3), 1)
    }
}
