import Foundation
import XCTest
@testable import ZineCore

final class NextBookmarkTextTests: XCTestCase {
    typealias Text = NextBookmarkText

    func testKinds() {
        XCTAssertEqual(Text.kindOf("video"), .video)
        XCTAssertEqual(Text.kindOf("podcast_episode"), .podcast)
        XCTAssertEqual(Text.kindOf("show"), .podcast)
        XCTAssertEqual(Text.kindOf("thread"), .post)
        XCTAssertEqual(Text.kindOf("account"), .post)
        XCTAssertEqual(Text.kindOf("book"), .book)
        XCTAssertEqual(Text.kindOf("unknown"), .article)
    }

    func testHosts() {
        XCTAssertEqual(Text.hostOf("https://www.example.com/a"), "example.com")
        XCTAssertEqual(Text.hostOf("https://open.spotify.com/episode/a"), "open.spotify.com")
        XCTAssertEqual(Text.hostOf("not a url"), "")
    }

    func testLengthsAndChapterTimes() {
        XCTAssertEqual(Text.lengthLabel(4424), "1 hr 14 min")
        XCTAssertEqual(Text.lengthLabel(3600), "1 hr")
        XCTAssertEqual(Text.lengthLabel(20), "1 min")
        XCTAssertEqual(Text.lengthLabel(3420), "57 min")
        XCTAssertNil(Text.lengthLabel(0))
        XCTAssertNil(Text.lengthLabel(nil))
        XCTAssertEqual(Text.chapterStamp(244), "4:04")
        XCTAssertEqual(Text.chapterStamp(3700), "1:01:40")
        XCTAssertEqual(Text.chapterStamp(-5), "0:00")
    }

    func testTheMainButtonSaysWhereItOpens() {
        XCTAssertEqual(Text.actionLabel(platform: "youtube", url: "https://www.youtube.com/watch?v=a"), "Open in YouTube")
        XCTAssertEqual(Text.actionLabel(platform: "spotify", url: "https://open.spotify.com/episode/a"), "Open in Spotify")
        XCTAssertEqual(Text.actionLabel(platform: "x", url: "https://x.com/i/status/1"), "Open in X")
        XCTAssertEqual(Text.actionLabel(platform: "web", url: "https://www.example.com/a"), "Open example.com")
        XCTAssertEqual(Text.actionLabel(platform: "web", url: "not a url"), "Open")
    }

    func testTheMainButtonShowsThePlatformsMark() {
        XCTAssertEqual(Text.sourceMark(platform: "youtube", url: "https://www.youtube.com/watch?v=a"), .asset("YouTubeLogo"))
        XCTAssertEqual(Text.sourceMark(platform: "spotify", url: "https://open.spotify.com/episode/a"), .asset("SpotifyLogo"))
        XCTAssertEqual(Text.sourceMark(platform: "x", url: "https://x.com/i/status/1"), .asset("XLogo"))
        XCTAssertEqual(Text.sourceMark(platform: "substack", url: "https://a.example.com/p/b"), .asset("SubstackLogo"))
        XCTAssertEqual(Text.sourceMark(platform: "web", url: "https://writer.substack.com/p/b"), .asset("SubstackLogo"),
                       "By host when the platform says only web")
        XCTAssertEqual(Text.sourceMark(platform: "", url: "https://youtu.be/a"), .asset("YouTubeLogo"))
        XCTAssertEqual(Text.sourceMark(platform: "web", url: "https://podcasts.apple.com/us/podcast/a"),
                       .symbol("dot.radiowaves.left.and.right"))
        XCTAssertEqual(Text.sourceMark(platform: "web", url: "https://www.example.com/a"), .symbol("safari.fill"))
        XCTAssertEqual(Text.sourceMark(platform: "rss", url: "not a url"), .symbol("safari.fill"))
        XCTAssertEqual(Text.sourceMark(platform: "web", url: "https://notyoutube.com/a"), .symbol("safari.fill"))
    }

    func testOnlyYouTubeChaptersLinkToTheirMoment() {
        XCTAssertEqual(
            Text.chapterURL("https://www.youtube.com/watch?v=abc", platform: "youtube", seconds: 93.4),
            "https://www.youtube.com/watch?v=abc&t=93s")
        XCTAssertEqual(
            Text.chapterURL("https://www.youtube.com/watch?t=5s&v=abc", platform: "youtube", seconds: 10),
            "https://www.youtube.com/watch?t=10s&v=abc")
        XCTAssertEqual(Text.chapterURL("https://youtu.be", platform: "youtube", seconds: 1), "https://youtu.be/?t=1s")
        XCTAssertNil(Text.chapterURL("https://open.spotify.com/episode/a", platform: "spotify", seconds: 93))
        XCTAssertNil(Text.chapterURL("not a url", platform: "youtube", seconds: 93))
    }

    func testDays() {
        let utc = TimeZone(identifier: "UTC")!
        let now = Text.parseDate("2026-12-03T12:00:00Z")!
        XCTAssertEqual(Text.dayLabel("2026-11-23T23:29:14.000Z", now: now, timeZone: utc), "23 Nov")
        XCTAssertEqual(Text.dayLabel("2025-03-01T08:00:00Z", now: now, timeZone: utc), "1 Mar 2025")
        XCTAssertEqual(Text.dayLabel("2026-02-07", now: now, timeZone: utc), "7 Feb")
        XCTAssertNil(Text.dayLabel(nil, now: now, timeZone: utc))
        XCTAssertNil(Text.dayLabel("someday", now: now, timeZone: utc))
    }

    func testInitials() {
        XCTAssertEqual(Text.initials("Ken Wheeler"), "KW")
        XCTAssertEqual(Text.initials("Jean-Luc van der Berg"), "JB")
        XCTAssertEqual(Text.initials("Prince"), "P")
        XCTAssertEqual(Text.initials("  "), "")
    }

    private let episodeDescription = """
    Ken joins to show off his work. Also: kids and bots.
    Recorded November 18, 2026.

    CHAPTERS
    00:00 Cold Open
    01:33 Family

    LINKS
    Replit https://replit.com
    Grok Bot: https://x.ai/bot.
    Replit again https://replit.com
    https://example.com/bare
    Dillon - https://x.com/dillon - https://dillon.example/
    """

    func testTheProseStopsAtTheChapterList() {
        XCTAssertEqual(
            Text.aboutText(episodeDescription),
            "Ken joins to show off his work. Also: kids and bots.\nRecorded November 18, 2026.")
        XCTAssertEqual(Text.aboutText("00:00 Intro\n01:00 Next"), "00:00 Intro\n01:00 Next")
        XCTAssertEqual(Text.aboutText("About this.\nhttps://example.com/only"), "About this.")
        XCTAssertEqual(Text.aboutText("Notes\nLinksys is a brand"), "Notes\nLinksys is a brand")
        XCTAssertEqual(Text.aboutText(nil), "")
    }

    func testNamedLinksOnceEachSkippingBareLinksAndSocialLists() {
        XCTAssertEqual(Text.episodeLinks(episodeDescription), [
            NextEpisodeLink(label: "Replit", url: "https://replit.com", host: "replit.com"),
            NextEpisodeLink(label: "Grok Bot", url: "https://x.ai/bot", host: "x.ai"),
        ])
        XCTAssertEqual(Text.episodeLinks(nil), [])
        XCTAssertEqual(
            Text.episodeLinks("• Sponsor — https://sponsor.example/a"),
            [NextEpisodeLink(label: "Sponsor", url: "https://sponsor.example/a", host: "sponsor.example")])
    }

    func testAPostReadsAsWrittenAndKeepsAShortLinkZineCannotPlace() {
        XCTAssertEqual(
            Text.postText("Tom &amp; Jerry &lt;3\n\nRead the announcement https://t.co/abc123 "),
            "Tom & Jerry <3\n\nRead the announcement https://t.co/abc123")
        XCTAssertEqual(Text.postText("&amp;lt;"), "&lt;", "Undone in the web's order")
    }

    func testNameAndHandle() {
        XCTAssertEqual(Text.splitCreator("Addy Osmani (@addyosmani)"), NextCreatorParts(name: "Addy Osmani", handle: "@addyosmani"))
        XCTAssertEqual(Text.splitCreator("joel", profileURL: "https://x.com/joelhooks"), NextCreatorParts(name: "joel", handle: "@joelhooks"))
        XCTAssertEqual(Text.splitCreator(nil), NextCreatorParts(name: nil, handle: nil))
        XCTAssertEqual(Text.splitCreator("Ann", profileURL: "https://x.com/ann/status/1"), NextCreatorParts(name: "Ann", handle: nil))
    }

    func testLinksAndMentionsBecomeLinksAnEmailAddressDoesNot() {
        XCTAssertEqual(Text.linkParts("hi @ken see https://www.example.com/a/. mail a@b.co"), [
            NextTextPart(text: "hi "),
            NextTextPart(text: "@ken", href: "https://x.com/ken"),
            NextTextPart(text: " see "),
            NextTextPart(text: "example.com/a", href: "https://www.example.com/a/"),
            NextTextPart(text: ". mail a@b.co"),
        ])
        XCTAssertEqual(Text.linkParts("@@ken @a"), [
            NextTextPart(text: "@@ken "),
            NextTextPart(text: "@a", href: "https://x.com/a"),
        ])
        XCTAssertEqual(Text.linkParts(""), [])
    }
}
