import Foundation
import XCTest
@testable import ZineCore

/// The Inbox tab on the new API draws `/v1` inbox items as its list's rows.
final class NextInboxTests: XCTestCase {
    private func page(_ json: String) throws -> NextItemPage {
        try JSONDecoder().decode(NextItemPage.self, from: Data(json.utf8))
    }

    private func item(id: String, status: String = "received", archived: Bool = false, content: String) -> String {
        """
        {"id":"\(id)","status":"\(status)","archived":\(archived),"savedAt":null,
         "progress":{"position":null,"unit":null,"completedAt":null},"content":\(content)}
        """
    }

    func testAnInboxItemBecomesAnInboxRowWithItsV1ID() throws {
        let video = item(id: "itm_video", content: """
            {"url":"https://www.youtube.com/watch?v=abc","platform":"youtube","type":"video",
             "title":"How to Build a Factory","creator":"Latent Space","durationSeconds":5400,
             "thumbnail":"https://i.ytimg.com/vi/abc/hqdefault.jpg","publishedAt":"2026-12-07T10:00:00.000Z"}
            """)
        let post = item(id: "itm_post", content: """
            {"url":"https://x.com/i/status/1","platform":"x","type":"post",
             "title":"@dvause hah\\n\\nlegendary","creator":{"name":"joel"}}
            """)
        let saved = item(id: "itm_saved", status: "saved", content: """
            {"url":"https://example.com/a","platform":"web","type":"article","title":"Saved"}
            """)
        let unknown = item(id: "itm_odd", content: """
            {"url":"https://example.com/b","platform":"web","type":"something_new","title":"Odd"}
            """)
        let response = NextInbox.page(try page("""
            {"items":[\(video),\(post),\(saved),\(unknown)],"nextCursor":"next"}
            """))

        XCTAssertEqual(response.items.map(\.id), ["itm_video", "itm_post"],
                       "Only what still waits, in a format the list knows")
        XCTAssertEqual(response.nextCursor, "next")
        let row = try XCTUnwrap(response.items.first)
        XCTAssertEqual(row.itemId, "itm_video")
        XCTAssertEqual(row.state, "INBOX")
        XCTAssertEqual(row.contentType, .video)
        XCTAssertEqual(row.provider, .youtube)
        XCTAssertEqual(row.creator, "Latent Space")
        XCTAssertEqual(row.duration, 5400)
        XCTAssertEqual(row.consumptionLabel, "1 hr 30 min")
        let postRow = response.items[1]
        XCTAssertEqual(postRow.contentType, .post)
        XCTAssertEqual(postRow.provider, .x)
        XCTAssertEqual(postRow.title, "@dvause hah  legendary")
    }

    func testFormatsMapToTheAPIsTypes() {
        XCTAssertEqual(NextInbox.types(nil), [])
        XCTAssertEqual(NextInbox.types(.podcast), ["podcast_episode"])
        XCTAssertEqual(NextInbox.types(.post), ["post", "thread"])
        for type in ContentType.allCases {
            for apiType in NextInbox.types(type) {
                XCTAssertEqual(NextInbox.contentType(apiType), type, apiType)
            }
        }
    }
}
