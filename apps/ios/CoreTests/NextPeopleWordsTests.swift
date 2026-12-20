import Foundation
import XCTest
@testable import ZineCore

final class NextPeopleWordsTests: XCTestCase {
    func testDecodesPostsAndWritesTheFootnote() throws {
        let json = """
        {"posts":[
          {"id":"pst_1","platform":"bluesky","handle":"simonwillison.net","url":"https://bsky.app/profile/simonwillison.net/post/3k",
           "text":"Prompt injection is still unsolved.","createdAt":"2026-12-20T09:00:00.000Z","kind":"post",
           "link":{"url":"https://simonwillison.net/a","title":"Agents","image":null,"domain":"simonwillison.net"}},
          {"id":"pst_2","platform":"blog","handle":"simonwillison.net","url":"https://simonwillison.net/b",
           "text":"Things I learned","createdAt":"2026-12-19T09:00:00.000Z","kind":"writing"}],
         "sources":[{"platform":"bluesky","handle":"simonwillison.net","url":"https://bsky.app/profile/simonwillison.net"},
                    {"platform":"blog","handle":"simonwillison.net","url":"https://simonwillison.net"}],
         "unsupported":["x","threads"],"nextCursor":null}
        """
        let answer = try JSONDecoder().decode(NextPersonPosts.self, from: Data(json.utf8))
        XCTAssertEqual(answer.posts.count, 2)
        XCTAssertEqual(NextPersonWordsText.source(answer.posts[0]), "@simonwillison.net")
        XCTAssertEqual(NextPersonWordsText.source(answer.posts[1]), "Blog")
        XCTAssertTrue(answer.posts[1].isWriting)
        XCTAssertNil(answer.posts[1].link)
        XCTAssertEqual(
            NextPersonWordsText.footnote(sources: answer.sources ?? [], unsupported: answer.unsupported ?? []),
            "From Bluesky and their blog. X and Threads aren\u{2019}t included.")
        // An older or leaner answer still decodes.
        let lean = try JSONDecoder().decode(NextPersonPosts.self, from: Data(#"{"posts":[{"id":"p"}]}"#.utf8))
        XCTAssertNil(lean.sources)
        XCTAssertEqual(NextPersonWordsText.footnote(sources: [], unsupported: []), "")
    }

    func testRelativeTimes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = try XCTUnwrap(NextPeopleText.date("2026-12-20T15:00:00.000Z"))
        XCTAssertEqual(NextPersonWordsText.when("2026-12-20T12:00:00.000Z", now: now, calendar: calendar), "3 h")
        XCTAssertEqual(NextPersonWordsText.when("2026-12-19T12:00:00.000Z", now: now, calendar: calendar), "yesterday")
        XCTAssertEqual(NextPersonWordsText.when("2026-12-18T12:00:00.000Z", now: now, calendar: calendar), "2 d")
        XCTAssertNil(NextPersonWordsText.when(nil, now: now, calendar: calendar))
    }

    func testPostedLatelyLines() throws {
        let json = """
        {"entries":[{"id":"per_x.post:pst_1","kind":"posted","at":"2026-12-20T09:00:00.000Z",
          "person":{"id":"per_x","name":"Simon Willison","imageUrl":null,"following":true},
          "title":"Things I learned","creator":"simonwillison.net","platform":"blog","contentType":"article",
          "url":"https://simonwillison.net/b","imageUrl":null,"durationSeconds":null,"itemId":null,"status":null,"more":0,"quote":null,
          "people":[{"id":"per_x","name":"Simon Willison","imageUrl":null,"following":true,"kind":"posted"}]}],"nextCursor":null}
        """
        let entry = try XCTUnwrap(JSONDecoder().decode(NextLatelyPage.self, from: Data(json.utf8)).entries.first)
        XCTAssertEqual(NextPeopleText.latelyVerb(entry), "wrote on")
        XCTAssertEqual(NextPeopleText.latelyPlace(entry), "their blog")
        var post = entry
        post.platform = "bluesky"
        XCTAssertEqual(NextPeopleText.latelyVerb(post), "posted on")
        XCTAssertEqual(NextPeopleText.latelyPlace(post), "Bluesky")
        XCTAssertEqual(NextPeopleText.latelyMeta(post), "Bluesky")
    }
}
