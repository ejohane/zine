import Foundation
import XCTest
@testable import ZineCore

final class NextPeopleTests: XCTestCase {
    func testDecodesTheOverviewAndAPersonPage() throws {
        let overview = """
        {"circle":{"members":[{"memberId":"user_1","name":"Sam","joinedAt":"2026-12-01T00:00:00.000Z","received":1,"opened":0,"lastAt":"2026-12-02T00:00:00.000Z"}],
          "activity":[{"kind":"received","memberId":"user_1","name":"Sam","zineTitle":"For you","code":"abc","at":"2026-12-02T00:00:00.000Z"}]},
         "following":{"total":1,"people":[{"id":"per_aDphbm5hbGVl","name":"Anna Lee","imageUrl":null,
           "makes":[{"creator":"Two Hosts Pod","role":"host","platform":"web","kind":"publication","following":true}],
           "links":[{"platform":"x","handle":"annalee","url":"https://x.com/annalee","source":"notes"}],
           "following":true,"total":3,"newCount":1,"latestAt":null}]},
         "network":{"total":0,"people":[]}}
        """
        let decoded = try JSONDecoder().decode(NextPeopleOverview.self, from: Data(overview.utf8))
        XCTAssertEqual(decoded.circle.members.first?.shownName, "Sam")
        XCTAssertEqual(NextPeopleText.memberLine(decoded.circle.members[0]), "1 zine to you")
        let anna = try XCTUnwrap(decoded.following.people.first)
        XCTAssertEqual(anna.makesLine, "Two Hosts Pod")
        XCTAssertEqual(anna.links.first?.shownHandle, "@annalee")
        XCTAssertEqual(anna.links.first?.platformName, "X")

        let detail = """
        {"person":{"id":"per_x","name":"David Senra","imageUrl":"https://img","following":true,"total":42,"newCount":2,"latestAt":null,
          "links":[],"makes":[{"creator":"Founders Podcast","role":"maker","platform":"spotify","kind":"show","url":null,"imageUrl":null,
            "following":true,"total":30,"newCount":2,"with":[]}]},
         "suggestions":[]}
        """
        let page = try JSONDecoder().decode(NextPersonDetail.self, from: Data(detail.utf8))
        XCTAssertEqual(page.person?.makes.first?.kindLine, "Podcast · Following")
        let hidden = try JSONDecoder().decode(NextPersonDetail.self, from: Data(#"{"person":null,"suggestions":[]}"#.utf8))
        XCTAssertNil(hidden.person)
    }

    func testProgressLine() throws {
        let json = #"{"sources":{"total":340,"resolved":312,"failing":2},"people":{"total":290,"lookedUp":85,"withSocials":60,"withPhoto":51,"failing":1},"today":{"lookups":41,"cap":60},"lastActivityAt":null}"#
        let status = try JSONDecoder().decode(NextPeopleOverview.Status.self, from: Data(json.utf8))
        XCTAssertEqual(
            NextPeopleText.progress(status),
            "Checked 312 of 340 shows · Looked up 85 of 290 people (41 of 60 today) · 60 with socials, 51 with a photo · 3 to retry")
    }

    func testProgressLineWithPictures() throws {
        let json = #"{"sources":{"total":2,"resolved":2,"failing":0},"people":{"total":3,"lookedUp":3,"withSocials":1,"withPhoto":0,"failing":0},"today":{"lookups":3,"cap":60},"lastActivityAt":null,"pictures":{"total":4,"checked":2,"found":1,"failing":1,"lastError":"rate_limited"}}"#
        let status = try JSONDecoder().decode(NextPeopleOverview.Status.self, from: Data(json.utf8))
        XCTAssertEqual(
            NextPeopleText.progress(status),
            "Checked 2 of 2 shows · Looked up 3 of 3 people (3 of 60 today) · 1 with socials, 0 with a photo · X pictures for 1 of 4 · 1 to retry")
    }

    func testInitials() {
        XCTAssertEqual(NextPeopleText.initial("imani hart"), "I")
        XCTAssertEqual(NextPeopleText.initial(""), "•")
    }

    func testDecodesLatelyAndWritesItsLines() throws {
        let json = """
        {"entries":[{"id":"per_a.cnt_1","kind":"appeared","at":"2026-11-13T10:00:00.000Z",
          "person":{"id":"per_a","name":"Venki Ramakrishnan","imageUrl":null,"following":false},
          "title":"Nobel Prize Winner","creator":"Ryan Peterman","platform":"youtube","contentType":"video",
          "url":"https://youtu.be/x","imageUrl":"https://i.ytimg.com/x.jpg","durationSeconds":4440,
          "itemId":null,"status":null,"more":3},
          {"id":"per_b.cnt_2","kind":"made","at":"2026-11-12T10:00:00.000Z",
          "person":{"id":"per_b","name":"Thorsten Ball","imageUrl":null,"following":true},
          "title":"21 people","creator":"Amp","platform":"youtube","contentType":"video",
          "url":"https://youtu.be/y","imageUrl":null,"durationSeconds":null,
          "itemId":"itm_1","status":"inbox","more":0}],"nextCursor":null}
        """
        let page = try JSONDecoder().decode(NextLatelyPage.self, from: Data(json.utf8))
        XCTAssertEqual(page.entries.count, 2)
        XCTAssertEqual(NextPeopleText.latelyVerb(page.entries[0]), "was on")
        XCTAssertEqual(NextPeopleText.latelyMeta(page.entries[0]), "YouTube · 1 h 14 m · + 3 clips")
        XCTAssertEqual(NextPeopleText.latelyMeta(page.entries[1]), "YouTube · in your Inbox")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = try XCTUnwrap(NextPeopleText.date("2026-11-13T18:00:00.000Z"))
        let days = NextPeopleText.latelyDays(page.entries, now: now, calendar: calendar)
        XCTAssertEqual(days.map(\.day), ["Today", "Yesterday"])

        let picksJSON = """
        {"picks":[{"kind":"talked","shows":["Stratechery","Dithering","The Verge"],"entry":{"id":"per_c.cnt_3","kind":"mentioned",
          "at":"2026-11-13T10:00:00.000Z","person":{"id":"per_c","name":"Jensen Huang","imageUrl":null,"following":false},
          "title":"The affair","creator":"Stratechery","platform":"web","contentType":"podcast_episode","url":"https://s.example/1",
          "imageUrl":null,"durationSeconds":2040,"itemId":null,"status":null,"more":0}}]}
        """
        let picks = try JSONDecoder().decode(NextLatelyPicks.self, from: Data(picksJSON.utf8))
        XCTAssertEqual(NextPeopleText.pickLine(picks.picks[0]), "Came up on Stratechery, Dithering and The Verge")
    }
    func testLatelyCardNamesEveryoneOnIt() throws {
        let json = """
        {"entries":[{"id":"per_m.cnt_9","kind":"mentioned","at":"2026-11-13T09:00:00.000Z",
          "person":{"id":"per_m","name":"Robert Krulwich","imageUrl":null,"following":false},
          "title":"This Town","creator":"Johnny Harris","platform":"youtube","contentType":"video",
          "url":"https://youtu.be/z","imageUrl":null,"durationSeconds":2700,"itemId":"itm_9","status":"inbox","more":0,
          "people":[{"id":"per_m","name":"Robert Krulwich","imageUrl":null,"following":false,"kind":"mentioned"},
            {"id":"per_r","name":"Mark Rober","imageUrl":null,"following":false,"kind":"mentioned"}]},
          {"id":"per_g.cnt_8","kind":"appeared","at":"2026-11-13T08:00:00.000Z",
          "person":{"id":"per_g","name":"Carla Ruiz","imageUrl":null,"following":true},
          "title":"Carla Ruiz on Faraway","creator":"Faraway Show","platform":"youtube","contentType":"video",
          "url":"https://youtu.be/w","imageUrl":null,"durationSeconds":null,"itemId":null,"status":null,"more":0,
          "quote":" We ship small things every day. ",
          "people":[{"id":"per_g","name":"Carla Ruiz","imageUrl":null,"following":true,"kind":"appeared"},
            {"id":"per_h","name":"Ana Diaz","imageUrl":null,"following":false,"kind":"appeared"},
            {"id":"per_b","name":"Bo Martin","imageUrl":null,"following":false,"kind":"mentioned"}]}],"nextCursor":null}
        """
        let entries = try JSONDecoder().decode(NextLatelyPage.self, from: Data(json.utf8)).entries
        XCTAssertEqual(NextPeopleText.latelyNames(entries[0].alike.map(\.name)), "Robert Krulwich and Mark Rober")
        XCTAssertEqual(NextPeopleText.latelyVerb(entries[0]), "came up on")
        XCTAssertNil(NextPeopleText.latelyAlso(entries[0]))
        XCTAssertEqual(NextPeopleText.latelyVerb(entries[1]), "were on")
        XCTAssertEqual(NextPeopleText.latelyAlso(entries[1]), "also Bo Martin")
        XCTAssertEqual(NextPeopleText.latelyNames(["A", "B", "C", "D"]), "A, B and 2 more")
        XCTAssertNil(NextPeopleText.latelyQuote(entries[0]))
        XCTAssertEqual(NextPeopleText.latelyQuote(entries[1]), "\u{201C}We ship small things every day.\u{201D}")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = try XCTUnwrap(NextPeopleText.date("2026-11-13T18:00:00.000Z"))
        // Guest spots lead their day.
        XCTAssertEqual(
            NextPeopleText.latelyDays(entries, now: now, calendar: calendar)[0].entries.map(\.id),
            ["per_g.cnt_8", "per_m.cnt_9"])
    }
}
