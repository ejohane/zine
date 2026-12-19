import Foundation
import XCTest
@testable import ZineCore

final class NextItemShareTests: XCTestCase {
    func testReadsItemLinksOnly() {
        XCTAssertEqual(NextItemLink.code(from: URL(string: "https://myzine.app/s/abc234xyz9")!), "abc234xyz9")
        XCTAssertEqual(NextItemLink.code(from: URL(string: "https://www.myzine.app/s/abc234xyz9")!), "abc234xyz9")
        XCTAssertNil(NextItemLink.code(from: URL(string: "https://myzine.app/z/abc234xyz9")!))
        XCTAssertNil(NextItemLink.code(from: URL(string: "https://example.com/s/abc234xyz9")!))
        XCTAssertNil(NextItemLink.code(from: URL(string: "http://myzine.app/s/abc234xyz9")!))
        XCTAssertNil(NextItemLink.code(from: URL(string: "https://myzine.app/s/ABC234XYZ9")!))
        XCTAssertNil(NextItemLink.code(from: URL(string: "https://myzine.app/s/abc")!))
        XCTAssertNil(NextZineLink.code(from: URL(string: "https://myzine.app/s/abc234xyz9")!))
    }

    func testDecodesASharedItem() throws {
        let json = """
        {"kind":"item","code":"abc234xyz9","url":"https://myzine.app/s/abc234xyz9","author":{"name":"Erik"},
         "sharedAt":"2026-12-19T00:00:00Z",
         "card":{"id":"itm_1","status":"saved","archived":false,"savedAt":null,
          "progress":{"position":null,"unit":null,"completedAt":null,"updatedAt":null},
          "content":{"url":"https://www.youtube.com/watch?v=abc","type":"video","title":"A talk",
           "creator":{"name":"Latent Space"},"durationSeconds":4320},
          "enrichment":{"fields":{}}}}
        """
        let shared = try JSONDecoder().decode(NextSharedItem.self, from: Data(json.utf8))
        XCTAssertEqual(shared.author.name, "Erik")
        XCTAssertEqual(shared.card.content.title, "A talk")
        XCTAssertEqual(shared.card.content.creator?.name, "Latent Space")
        XCTAssertNil(shared.card.savedAt)
    }
}
