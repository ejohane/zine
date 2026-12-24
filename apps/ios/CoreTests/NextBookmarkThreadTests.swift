import Foundation
import XCTest
@testable import ZineCore

final class NextBookmarkThreadTests: XCTestCase {
    private func stored(_ title: String, _ description: String, thumbnail: String = "https://pbs.example/p.jpg") -> NextPost {
        NextBookmarkThread.storedPost(
            id: "a", title: title, description: description, creator: "Uber Engineering (@UberEng)",
            creatorImageUrl: nil, thumbnail: thumbnail, publishedAt: "2026-11-23T23:29:14.000Z")
    }

    func testAPlainPostShowsItsWordsOnceItsTitleIsOnlyTheirStart() {
        let post = stored("It’s incredible that this…", "It’s incredible that this\nworked")
        XCTAssertNil(post.headline)
        XCTAssertEqual(post.text, "It’s incredible that this\nworked")
        XCTAssertEqual(post.handle, "@UberEng")
        XCTAssertEqual(post.name, "Uber Engineering")
        XCTAssertEqual(post.date, "2026-11-23T23:29:14.000Z")
        XCTAssertEqual(post.pictures, [NextPost.Picture(url: URL(string: "https://pbs.example/p.jpg")!)])
    }

    func testAnAvatarStoredAsThePictureIsNotShownAsThePostsPicture() {
        XCTAssertEqual(stored("Plain", "Plain words", thumbnail: "https://pbs.twimg.com/profile_images/1/a_normal.jpg").pictures, [])
        let same = NextBookmarkThread.storedPost(
            id: "a", title: "Plain", description: "Plain words", creator: "Ann",
            creatorImageUrl: "https://pbs.example/ann.jpg", thumbnail: "https://pbs.example/ann.jpg", publishedAt: nil)
        XCTAssertEqual(same.pictures, [])
        XCTAssertEqual(same.avatarURL, URL(string: "https://pbs.example/ann.jpg"))
    }

    func testALongFormPostKeepsItsHeadlineAboveItsOpeningLines() {
        let post = stored("How Uber Evals Skills", "Skills at Enterprise Scale\nA skill is")
        XCTAssertEqual(post.headline, "How Uber Evals Skills")
        XCTAssertEqual(post.text, "Skills at Enterprise Scale\nA skill is")
    }

    func testAPostWithNothingStoredButATitleShowsTheTitleAsItsWords() {
        let post = stored("Only this", "")
        XCTAssertNil(post.headline)
        XCTAssertEqual(post.text, "Only this")
    }

    func testTheProfileAddressGivesTheHandleBeforeTheSource() {
        let post = NextBookmarkThread.storedPost(
            id: "a", title: nil, description: "hi", creator: "joel", creatorURL: "https://x.com/joelhooks",
            sourceURL: "https://x.com/other", creatorImageUrl: nil, thumbnail: nil, publishedAt: nil)
        XCTAssertEqual(post.handle, "@joelhooks")
        let fromSource = NextBookmarkThread.storedPost(
            id: "a", title: nil, description: "hi", creator: "joel", sourceURL: "https://x.com/other",
            creatorImageUrl: nil, thumbnail: nil, publishedAt: nil)
        XCTAssertEqual(fromSource.handle, "@other")
    }

    private let threadJSON = #"""
    {"selectedId":"3",
     "posts":[
       {"id":"3","author_id":"u1","text":"@b agreed &amp; https://t.co/link",
        "entities":{"urls":[{"url":"https://t.co/link","expanded_url":"https://example.com/a"}]},
        "referenced_tweets":[{"id":"2","type":"replied_to"}]},
       {"id":"1","author_id":"u2","text":"Look https://t.co/pic","attachments":{"media_keys":["m1","gone"]},
        "entities":{"urls":[{"url":"https://t.co/pic","media_key":"m1"}]}},
       {"id":"2","author_id":"u2","text":"second","referenced_tweets":[{"id":"1","type":"replied_to"}]},
       {"id":"4","author_id":"u1","text":"a later reply","referenced_tweets":[{"id":"3","type":"replied_to"}]}],
     "users":[{"id":"u1","name":"A","username":"a","profile_image_url":"https://pbs.example/a_normal.jpg"},
              {"id":"u2","name":"B","username":"b"}],
     "media":[{"media_key":"m1","url":"https://pbs.example/m1.jpg","width":4,"height":3}]}
    """#

    private func thread() throws -> NextRawThread {
        try JSONDecoder().decode(NextRawThread.self, from: Data(threadJSON.utf8))
    }

    func testAConversationRunsFromTheFirstPostRepliedToDownToTheSavedOne() throws {
        let posts = NextBookmarkThread.threadPosts(try thread())
        XCTAssertEqual(posts.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(posts[0].name, "B")
        XCTAssertEqual(posts[0].handle, "@b")
        XCTAssertEqual(posts[0].text, "Look")
        XCTAssertEqual(posts[0].pictures, [NextPost.Picture(url: URL(string: "https://pbs.example/m1.jpg")!, width: 4, height: 3)])
        XCTAssertEqual(posts[2].text, "@b agreed & https://example.com/a")
        XCTAssertEqual(posts[2].avatarURL, URL(string: "https://pbs.example/a_200x200.jpg"))
        XCTAssertNil(posts[0].avatarURL)
    }

    func testAPostThatIsOnlyItsArticlesLinkShowsTheArticlesHeadline() throws {
        let json = #"{"selectedId":"1","posts":[{"id":"1","text":"https://t.co/a","article":{"title":"Coordinating agents"}}]}"#
        let post = try XCTUnwrap(NextBookmarkThread.threadPosts(
            try JSONDecoder().decode(NextRawThread.self, from: Data(json.utf8))).first)
        XCTAssertEqual(post.headline, "Coordinating agents")
        XCTAssertEqual(post.text, "")
    }

    func testAConversationWithoutTheSavedPostGivesNothing() throws {
        var other = try thread()
        other.selectedId = "9"
        XCTAssertEqual(NextBookmarkThread.threadPosts(other), [])
        XCTAssertEqual(NextBookmarkThread.threadPosts(nil), [])
    }

    func testAReplyLoopEndsAndOddFieldsReadAsMissing() throws {
        let json = #"""
        {"selectedId":"1","posts":[
          {"id":"1","text":"one","created_at":7,"referenced_tweets":[{"id":"2","type":"replied_to"}]},
          {"id":"2","text":"two","referenced_tweets":[{"id":"1","type":"replied_to"}]}],
         "media":"nope"}
        """#
        let posts = NextBookmarkThread.threadPosts(try JSONDecoder().decode(NextRawThread.self, from: Data(json.utf8)))
        XCTAssertEqual(posts.map(\.id), ["2", "1"])
        XCTAssertNil(posts[1].date)
        XCTAssertNil(posts[1].name)
    }
}
