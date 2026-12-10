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

    func testInitials() {
        XCTAssertEqual(NextPeopleText.initial("imani hart"), "I")
        XCTAssertEqual(NextPeopleText.initial(""), "•")
    }
}
