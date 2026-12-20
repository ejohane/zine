import Foundation
import XCTest
@testable import ZineCore

final class NextPeopleRoundsTests: XCTestCase {
    private func entry(_ id: String, _ creator: String, _ seconds: Int, why: String? = nil) -> String {
        let line = why.map { ",\"why\":\"\($0)\"" } ?? ""
        return """
        {"id":"per_g.\(id)","kind":"appeared","at":"2026-12-18T10:00:00.000Z",
          "person":{"id":"per_g","name":"Robert Greene","imageUrl":null,"following":true},
          "title":"Robert Greene on \(creator)","creator":"\(creator)","platform":"youtube","contentType":"video",
          "url":"https://youtu.be/\(id)","imageUrl":null,"durationSeconds":\(seconds),
          "itemId":null,"status":null,"more":0,"quote":null,"people":[]\(line)}
        """
    }

    func testDecodesRoundsAndWritesTheirLines() throws {
        let json = """
        {"entries":[],"nextCursor":null,"rounds":[{"personId":"per_g","name":"Robert Greene","imageUrl":null,
          "showCount":5,"days":9,"reason":"around his new book",
          "picks":[\(entry("a", "Modern Wisdom", 6720, why: "The longest")),\(entry("b", "The Diary of a CEO", 5460, why: "Different ground"))],
          "rest":[\(entry("c", "Impact Theory", 3600)),\(entry("d", "Huberman Lab", 3600)),\(entry("e", "Lewis Howes", 3600))],
          "sameGround":"They mostly retell the book's opening chapters."}]}
        """
        let page = try JSONDecoder().decode(NextLatelyPage.self, from: Data(json.utf8))
        let round = try XCTUnwrap(page.rounds?.first)
        XCTAssertEqual(round.picks.map(\.why), ["The longest", "Different ground"])
        XCTAssertEqual(round.picks[0].entry.creator, "Modern Wisdom")
        XCTAssertEqual(round.episodes.count, 5)
        XCTAssertEqual(NextPeopleText.roundsLine(round), "5 shows in 9 days, around his new book")
        XCTAssertEqual(NextPeopleText.roundsMeta(round.picks[0].entry), "Modern Wisdom · 1 h 52 m")
        XCTAssertEqual(NextPeopleText.roundsRest(round).lead, "3 more cover the same stories.")

        var plain = round
        plain.reason = nil
        plain.sameGround = nil
        plain.days = 1
        XCTAssertEqual(NextPeopleText.roundsLine(plain), "5 shows in a day")
        XCTAssertEqual(NextPeopleText.roundsRest(plain).detail, "On Impact Theory, Huberman Lab and Lewis Howes.")
    }

    func testAnOlderServerHasNoRounds() throws {
        let page = try JSONDecoder().decode(NextLatelyPage.self, from: Data(#"{"entries":[],"nextCursor":null}"#.utf8))
        XCTAssertNil(page.rounds)
        let picks = """
        {"picks":[{"kind":"appeared","shows":[],"rounds":{"showCount":4},"entry":\(entry("a", "Modern Wisdom", 6720))}]}
        """
        let pick = try XCTUnwrap(JSONDecoder().decode(NextLatelyPicks.self, from: Data(picks.utf8)).picks.first)
        XCTAssertEqual(NextPeopleText.pickLine(pick), "Making the rounds: 4 shows")
    }
}
