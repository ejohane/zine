import Foundation
import XCTest
@testable import ZineCore

final class NextOpenRecorderTests: XCTestCase {
    private func item(_ json: String) throws -> NextItem {
        try JSONDecoder().decode(NextItem.self, from: Data(json.utf8))
    }

    func testSendsTheLinksTheItemWasSavedFromBeforeItsCanonicalLink() throws {
        let item = try item(#"""
        {"id":"itm_1","status":"saved","archived":false,"savedAt":null,
         "progress":{"position":null,"unit":null,"completedAt":null},
         "content":{"url":"https://www.youtube.com/watch?v=abcdefghijk","type":"video","platform":"youtube"},
         "occurrences":[
           {"route":"explicit","inputUrl":"https://youtu.be/abcdefghijk"},
           {"route":"subscription"},
           {"route":"explicit","inputUrl":" https://youtu.be/abcdefghijk "},
           {"route":"explicit","inputUrl":"https://www.youtube.com/watch?v=abcdefghijk"}]}
        """#)
        XCTAssertEqual(NextOpenRecorder.urls(for: item), [
            "https://youtu.be/abcdefghijk", "https://www.youtube.com/watch?v=abcdefghijk",
        ])
    }

    func testFallsBackToTheCanonicalLinkAndCapsAtEight() throws {
        let plain = try item(#"""
        {"id":"itm_2","status":"received","archived":false,"savedAt":null,
         "progress":{"position":null,"unit":null,"completedAt":null},
         "content":{"url":"https://example.com/a","type":"article"}}
        """#)
        XCTAssertEqual(NextOpenRecorder.urls(for: plain), ["https://example.com/a"])

        var many = plain
        many.occurrences = (0..<12).map {
            NextOccurrence(id: "o\($0)", route: "explicit", inputUrl: "https://example.com/\($0)")
        }
        XCTAssertEqual(NextOpenRecorder.urls(for: many).count, 8)
    }

    func testDrawsARecentlyOpenedItemForTheWidget() throws {
        let video = try item(#"""
        {"id":"itm_abc","status":"saved","archived":false,"savedAt":null,
         "progress":{"position":null,"unit":null,"completedAt":null},
         "content":{"url":"https://www.youtube.com/watch?v=abcdefghijk","type":"video","platform":"youtube",
                    "title":"A talk","creator":{"name":"Someone"},"thumbnail":"https://i.ytimg.com/vi/x/hq.jpg"}}
        """#)
        let widget = JumpBackInWidgetItem(next: video)
        XCTAssertEqual(widget.id, "itm_abc")
        XCTAssertEqual(widget.title, "A talk")
        XCTAssertEqual(widget.creator, "Someone")
        XCTAssertEqual(widget.symbol, ContentType.video.systemImage)
        XCTAssertEqual(widget.artworkURL, URL(string: "https://i.ytimg.com/vi/x/hq.jpg"))
        XCTAssertTrue(JumpBackInWidgetItem.isNextItemID(widget.id))
        XCTAssertFalse(JumpBackInWidgetItem.isNextItemID("01HZX5B3C0ZJ8K"))

        let episode = try item(#"""
        {"id":"itm_ep","status":"received","archived":false,"savedAt":null,
         "progress":{"position":null,"unit":null,"completedAt":null},
         "content":{"url":"https://open.spotify.com/episode/1","type":"podcast_episode"}}
        """#)
        let untitled = JumpBackInWidgetItem(next: episode)
        XCTAssertEqual(untitled.symbol, ContentType.podcast.systemImage)
        XCTAssertEqual(untitled.title, "https://open.spotify.com/episode/1")
        XCTAssertEqual(untitled.creator, "")
        XCTAssertNil(untitled.artworkURL)
    }
}
