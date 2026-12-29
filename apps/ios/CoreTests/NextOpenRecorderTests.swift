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

    func testAWidgetTapOpensEverythingButArticlesInItsOwnApp() throws {
        func link(_ url: String, _ type: String, savedFrom: String? = nil) throws -> String? {
            let occurrences = savedFrom.map { #"[{"route":"explicit","inputUrl":"\#($0)"}]"# } ?? "[]"
            return JumpBackInWidgetItem(next: try item(#"""
            {"id":"itm_1","status":"saved","archived":false,"savedAt":null,
             "progress":{"position":null,"unit":null,"completedAt":null},
             "content":{"url":"\#(url)","type":"\#(type)"},"occurrences":\#(occurrences)}
            """#)).link?.absoluteString
        }
        XCTAssertEqual(try link("https://www.amazon.com/dp/B079WVJZCH", "book"),
                       "https://read.amazon.com/application/book?action=open&asin=B079WVJZCH")
        XCTAssertEqual(try link("https://www.amazon.com/dp/0316436500", "book"), "https://www.amazon.com/dp/0316436500")
        for (url, type) in [
            ("https://www.youtube.com/watch?v=abcdefghijk", "video"),
            ("https://open.spotify.com/episode/1", "podcast_episode"),
            ("https://x.com/i/status/1", "post"),
        ] { XCTAssertEqual(try link(url, type), url) }

        // Articles are read in Zine, apart from posts the Substack app opens.
        XCTAssertNil(try link("https://www.seangoedecke.com/weak-engineers/", "article"))
        XCTAssertNil(try link("https://generativeprogrammer.com/p/code-mode", "article"))
        XCTAssertNil(try link("https://support.substack.com/hc/articles/1", "article"))
        XCTAssertEqual(
            try link("https://generativeprogrammer.substack.com/p/12-mcp-patterns?r=1", "article"),
            "https://generativeprogrammer.substack.com/p/12-mcp-patterns")
        XCTAssertEqual(
            try link("https://generativeprogrammer.com/p/code-mode", "article",
                     savedFrom: "https://open.substack.com/pub/generativeprogrammer/p/code-mode?r=1&utm_medium=ios"),
            "https://open.substack.com/pub/generativeprogrammer/p/code-mode")
    }
}
