import Foundation
import XCTest
@testable import ZineCore

final class NextZineTests: XCTestCase {
    func testReadsZineLinksOnly() {
        XCTAssertEqual(NextZineLink.code(from: URL(string: "https://myzine.app/z/abc234xyz9")!), "abc234xyz9")
        XCTAssertEqual(NextZineLink.code(from: URL(string: "https://www.myzine.app/z/abc234xyz9")!), "abc234xyz9")
        XCTAssertNil(NextZineLink.code(from: URL(string: "https://myzine.app/item/abc234xyz9")!))
        XCTAssertNil(NextZineLink.code(from: URL(string: "https://example.com/z/abc234xyz9")!))
        XCTAssertNil(NextZineLink.code(from: URL(string: "http://myzine.app/z/abc234xyz9")!))
        XCTAssertNil(NextZineLink.code(from: URL(string: "https://myzine.app/z/ABC234XYZ9")!))
        XCTAssertNil(NextZineLink.code(from: URL(string: "https://myzine.app/z/abc")!))
    }

    func testLaysOutSharedZineLikeHome() throws {
        func card(_ id: String, note: String? = nil) -> String {
            let noteField = note.map { #","note":"\#($0)""# } ?? ""
            return #"{"id":"\#(id)","savedAt":null,"progress":{"position":null,"unit":null,"completedAt":null},"content":{"url":"https://example.com/\#(id)","type":"article","title":"T \#(id)","creator":{"name":"Maker"}}\#(noteField)}"#
        }
        let json = """
        {"kind":"public","title":"Start here","intro":null,"author":{"name":"Erik"},"publishedAt":"2026-12-09T00:00:00Z",
         "sections":[
          {"id":"s1","title":"Lead","layout":"lead","cards":[\(card("a", note: "Watch this first")),\(card("b")),\(card("c")),\(card("d")),\(card("e"))]},
          {"id":"s2","title":"Rail","layout":"rail","cards":[\(card("f")),\(card("g"))]},
          {"id":"s4","title":"Grid","layout":"grid","cards":[\(card("h")),\(card("i"))]},
          {"id":"s5","title":"Future","layout":"mosaic","cards":[\(card("j"))]},
          {"id":"s3","title":"Empty","layout":"lead","cards":[]}]}
        """
        let shared = try JSONDecoder().decode(NextSharedZine.self, from: Data(json.utf8))
        let sections = NextZineFeed.sections(shared)
        XCTAssertEqual(sections.first?.cards.first?.description, "Erik: Watch this first")
        XCTAssertEqual(sections.first?.cards.first?.note, "Erik: Watch this first", "a grid cell shows the note too")
        XCTAssertNil(sections.first?.cards.last?.note)

        let elements = NextZineFeed.elements(sections)
        XCTAssertEqual(elements.count, 4, "an empty section is left out")
        guard case let .section(id, title, blocks, more) = elements[0] else { return XCTFail("lead is a section") }
        XCTAssertEqual(id, "zine-s1")
        XCTAssertEqual(title, "Lead")
        XCTAssertEqual(blocks.count, 1, "five cards make one block of four")
        XCTAssertEqual(blocks.first?.spread.rows.count, 3)
        XCTAssertEqual(more.map(\.id), ["e"], "the fifth follows the block as a grid cell")
        guard case let .rail(railID, _, cards) = elements[1] else { return XCTFail("rail is a rail") }
        XCTAssertEqual(NextZineFeed.sectionID(railID), "s2")
        XCTAssertEqual(cards.map(\.id), ["f", "g"])
        guard case let .grid(_, gridTitle, gridCards) = elements[2] else { return XCTFail("grid is a grid") }
        XCTAssertEqual(gridTitle, "Grid")
        XCTAssertEqual(gridCards.map(\.id), ["h", "i"])
        guard case .section = elements[3] else { return XCTFail("an unknown layout reads as lead") }
    }

    func testLeadSectionNeverLeavesAShortBlock() throws {
        func cards(_ count: Int) throws -> [NextCardItem] {
            try (0..<count).compactMap { index in
                let json = #"{"id":"c\#(index)","savedAt":null,"progress":{"position":null,"unit":null,"completedAt":null},"content":{"url":"https://example.com/\#(index)","type":"article","title":"T","creator":{"name":"Maker"}}}"#
                return NextCardItem(try JSONDecoder().decode(NextHomeCard.self, from: Data(json.utf8)))
            }
        }
        XCTAssertNotNil(NextZineFeed.leadSplit(try cards(1)).block, "one card is a big card")
        for count in [2, 3] {
            let split = NextZineFeed.leadSplit(try cards(count))
            XCTAssertNil(split.block, "\(count) cards are a grid alone")
            XCTAssertEqual(split.more.count, count)
        }
        for count in [4, 6, 9] {
            let split = NextZineFeed.leadSplit(try cards(count))
            XCTAssertEqual(split.block?.rows.count, 3)
            XCTAssertEqual(split.more.count, count - 4)
        }
    }
}
