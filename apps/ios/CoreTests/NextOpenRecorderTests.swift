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
}
