import Foundation
import XCTest
@testable import ZineCore

final class NextPostsTests: XCTestCase {
    private func item(
        _ id: String, _ facts: NextPostFacts?, title: String? = nil, description: String? = nil,
        creator: String = "Ada", type: String = "post", completedAt: String? = nil
    ) -> NextItem {
        NextItem(
            id: id, status: "saved", archived: false, savedAt: nil,
            progress: NextProgress(completedAt: completedAt),
            content: NextContent(
                url: "https://x.com/i/status/\(id)", type: type, title: title, creator: NextCreator(name: creator),
                thumbnail: "https://img.example/\(id).jpg", description: description,
                publishedAt: "2026-12-19T12:00:00Z", post: facts))
    }

    private func words(_ id: String) -> NextItem { item(id, .init(handle: "ada", text: "Words \(id)")) }
    private func video(_ id: String) -> NextItem {
        item(id, .init(text: "Watch", media: .init(kind: "video", durationSeconds: 4116)))
    }

    func testDecodesThePostFactsAndSurvivesAnOddOne() throws {
        let content = { (post: String) in
            try JSONDecoder().decode(NextContent.self, from: Data(
                #"{"url":"https://x.com/i/status/1","type":"post","post":\#(post)}"#.utf8))
        }
        let read = try content(#"{"handle":"a","text":"Hi","media":{"kind":"video","durationSeconds":61}}"#)
        XCTAssertEqual(read.post, NextPostFacts(handle: "a", text: "Hi", media: .init(kind: "video", durationSeconds: 61)))
        XCTAssertEqual(try JSONDecoder().decode(NextContent.self, from: JSONEncoder().encode(read)), read)
        XCTAssertNil(try content("7").post)
    }

    func testAPostKeepsItsParagraphsArticleAndVideoLength() throws {
        let post = try XCTUnwrap(NextHomePost(item("1", .init(
            text: "One\nstill one\n\n\nTwo &amp; three", article: "Patterns",
            media: .init(kind: "video", durationSeconds: 4116, width: 1600, height: 900)))))
        XCTAssertEqual(post.paragraphs, ["One\nstill one", "Two & three"])
        XCTAssertEqual(post.article, "Patterns")
        XCTAssertNil(post.headline)
        XCTAssertEqual(post.media?.length, "1:08:36")
        XCTAssertNotNil(post.day)
        XCTAssertNil(NextHomePost(item("2", nil, type: "article")))
    }

    func testWithoutFactsAPostIsReadFromWhatItStores() throws {
        let article = try XCTUnwrap(NextHomePost(item(
            "1", nil, title: "What I Think", description: "Many people have asked", creator: "Ray Dalio (@RayDalio)")))
        XCTAssertEqual(article.headline, "What I Think")
        XCTAssertNil(article.media, "An article's cover repeats its headline")
        XCTAssertEqual(article.card.creator.handle, "@RayDalio")
        let plain = try XCTUnwrap(NextHomePost(item("2", nil, title: "Hello there https://t.co/abc")))
        XCTAssertEqual(plain.paragraphs, ["Hello there"])
        XCTAssertNil(plain.headline)
        let link = try XCTUnwrap(NextHomePost(item("3", nil, title: "https://t.co/abc")))
        XCTAssertEqual(link.paragraphs, [])
    }

    func testTheFrontPageSortsPostsIntoSectionsAndTheRestFollows() {
        var saves = (0..<10).map { words("w\($0)") }
        saves.insert(video("v"), at: 1)
        saves.insert(item("h", .init(headline: "Long")), at: 2)
        saves.append(item("done", .init(text: "x"), completedAt: "2026-12-01T00:00:00Z"))
        let sections = NextPostsPage.sections(saves)
        XCTAssertEqual(sections.map(\.title), ["Latest", "Watch", "Long reads", "Earlier"])
        XCTAssertEqual(sections[0].posts.map(\.id), (0..<8).map { "w\($0)" })
        XCTAssertEqual(sections[1].posts.map(\.id), ["v"])
        XCTAssertEqual(sections[2].posts.map(\.id), ["h"])
        XCTAssertEqual(sections[3].posts.map(\.id), ["w8", "w9"])
        XCTAssertEqual(NextPostsPage.sections([video("v")]).map(\.title), ["Watch"])
    }

    func testAnotherPageOnlyAddsToTheEnd() {
        let first = (0..<NextPostsPage.frontPage).map { $0 % 5 == 0 ? video("v\($0)") : words("w\($0)") }
        let before = NextPostsPage.sections(first)
        let after = NextPostsPage.sections(first + [video("late"), words("later")])
        XCTAssertEqual(before.dropLast(), after.dropLast())
        XCTAssertEqual(after.last?.posts, before.last!.posts + NextPostsPage.sections([video("late"), words("later")]).flatMap(\.posts).sorted { $0.id < $1.id })
    }

    func testLongWordsAreCutToAboutTheLinesThereAre() {
        let long = String(repeating: "word ", count: 200)
        XCTAssertEqual(NextHomePost.excerpt(["Short"], lines: 12, width: 40).map(\.text), ["Short"])
        let cut = NextHomePost.excerpt(["Short", long, "Never"], lines: 12, width: 40)
        XCTAssertEqual(cut.map(\.text), ["Short", long])
        XCTAssertEqual(cut.last?.lines, 11)
        let whole = NextHomePost.excerpt(["One", "Two", "Three"], lines: 2, width: 40)
        XCTAssertEqual(whole.map(\.text), ["One", "Two …"], "Left-out words are owned up to")
    }

    func testColumnsFillInOrderAndNeverMoveAPost() {
        let posts = NextPostsPage.sections((0..<8).map { words("w\($0)") })[0].posts
        let columns = NextPostsPage.columns(posts, width: 260)
        XCTAssertEqual(columns[0].map(\.id), ["w0", "w2", "w4", "w6"])
        XCTAssertEqual(columns[1].map(\.id), ["w1", "w3", "w5", "w7"])
        let fewer = NextPostsPage.columns(Array(posts.prefix(5)), width: 260)
        XCTAssertEqual(Array(columns[0].prefix(3)), fewer[0])
    }

    func testAGroupEndsWhereItsColumnsAreNearlyLevel() {
        let posts = (0..<60).compactMap { n in
            NextHomePost(item("p\(n)", .init(text: String(repeating: "some words ", count: 1 + (n * 7) % 23))))
        }
        let groups = NextPostsPage.groups(posts, width: 260)
        XCTAssertEqual(groups.flatMap { $0 }, posts, "Every post once, in order")
        for group in groups.dropLast() {
            XCTAssertTrue(NextPostsPage.groupSizes.contains(group.count))
            let heights = NextPostsPage.columns(group, width: 260).map { column in
                column.reduce(0) { $0 + NextPostsPage.height(of: $1, width: 260) + NextPostsLayout.columnPostGap }
            }
            XCTAssertLessThanOrEqual(abs(heights[0] - heights[1]), NextPostsPage.groupSlack, "No hole wider than about a line")
        }
        // More posts arriving at the end never move one already shown.
        for count in 1..<posts.count {
            let before = NextPostsPage.groups(Array(posts.prefix(count)), width: 260)
            XCTAssertEqual(before.dropLast(), groups.prefix(before.count - 1))
            XCTAssertEqual(before.last, groups[before.count - 1].prefix(before.last!.count).map { $0 })
        }
        XCTAssertEqual(NextPostsPage.wrappedLines("one\ntwo", width: 200, size: 13), 2)
    }

    func testOneColumnOnAPhoneAndOneOnEachSideOfAnOpenedDuosFold() throws {
        let phone = NextPostsLayout(NextHomeLayout(pageWidth: 402))
        XCTAssertNil(phone.columns)
        XCTAssertEqual(phone.margin, 20)
        let duo = NextPostsLayout(NextHomeLayout(pageWidth: 604, fold: 302...302))
        let columns = try XCTUnwrap(duo.columns)
        XCTAssertEqual(duo.margin, 22)
        XCTAssertEqual(columns.left, 267)
        XCTAssertEqual(columns.right, 267)
        XCTAssertEqual(columns.gap, 26)
    }
}
