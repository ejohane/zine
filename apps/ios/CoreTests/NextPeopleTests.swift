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
}
