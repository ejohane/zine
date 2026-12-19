import Foundation
import XCTest
@testable import ZineCore

/// How Home's "All" page is composed from `GET /v1/home`, the open saves and the inbox.
final class NextHomePageTests: XCTestCase {
    private func item(_ id: String, picture: Bool = true, status: String = "saved", position: Double? = nil) -> NextItem {
        NextItem(
            id: id, status: status, archived: false, savedAt: "2026-12-01T10:00:00.000Z",
            progress: NextProgress(position: position, unit: position == nil ? nil : "seconds", completedAt: nil),
            content: NextContent(
                url: "https://example.com/\(id)", platform: nil, type: "video", title: "Title \(id)",
                creator: NextCreator(name: "Maker"), creatorImageUrl: nil,
                thumbnail: picture ? "https://img.example/\(id).jpg" : nil, description: nil, summary: nil,
                durationSeconds: 600, preview: nil, readMinutes: nil, threadPosts: nil))
    }

    private func section(_ id: String, _ kind: String, _ title: String, _ ids: [String]) -> NextHomeSection {
        NextHomeSection(id: id, kind: kind, title: title, cards: ids.map { item($0).asHomeCard })
    }

    private func cards(_ ids: [String], picture: (String) -> Bool = { _ in true }) -> [NextCardItem] {
        ids.compactMap { NextCardItem(item($0, picture: picture($0)).asHomeCard) }
    }

    private func home(_ sections: [NextHomeSection]) -> NextHome {
        NextHome(editionId: "hed", generatedAt: nil, sections: sections, counts: nil)
    }

    private func ids(_ count: Int, _ prefix: String) -> [String] { (0..<count).map { "\(prefix)\($0)" } }

    /// A short label per element, to compare whole pages.
    private func outline(_ elements: [NextHomeElement]) -> [String] {
        elements.map { element in
            switch element {
            case let .rail(_, title, cards): "rail \(title) \(cards.map(\.id))"
            case let .grid(_, title, cards): "grid \(title) \(cards.map(\.id))"
            case let .section(_, title, blocks, _): "section \(title) \(blocks.map { $0.spread.rows.count + 1 })"
            case let .block(block, heading): "block \(heading ?? "-") \(block.spread.hero.id)"
            }
        }
    }

    private var editionHome: NextHome {
        home([
            section("resume", "resume", "Jump back in", ["r0"]),
            section("hed-c0", "collection", "Lead", ["c0", "c1", "c2"]),
            section("recent", "recent", "Just saved", ["n0", "n1", "n2", "n3", "n4"]),
            section("hed-d0", "collection", "Second", ids(7, "d")),
            section("missed", "missed", "Ones you missed", ["m0", "m1", "m2"]),
        ])
    }

    private var saves: [NextItem] {
        ["n0", "s0", "c1", "r0", "s1", "d3", "s2", "s3", "s4", "m1"].map { item($0) }
    }

    /// Just saved, the inbox, the rest of the first half of the Spotlight sections, Recently
    /// opened, the rest, the ones that got away, then everything else. Just saved leads even when
    /// the server put a lead collection before it; the other sections keep the API's order.
    func testJustSavedLeadsThenRailsFrameTheSpotlightSections() {
        let page = NextHomeFeed.page(home: editionHome, saves: saves, inbox: cards(ids(3, "i")), filter: .all)
        XCTAssertEqual(outline(page), [
            "section Just saved [4]",
            "rail Inbox [\"i0\", \"i1\", \"i2\"]",
            "section Lead [3]",
            "rail Jump back in [\"r0\"]",
            "section Second [4]",
            "rail Ones you missed [\"m0\", \"m1\", \"m2\"]",
            "block Everything else s0",
            "block - s4",
        ])
    }

    func testTheFirstRunTakesTheLargerHalfAndAbsentRailsLeaveNoGap() {
        let spotlight = (0..<5).map { section("hed-\($0)", $0 == 0 ? "recent" : "collection", "S\($0)", ["x\($0)a", "x\($0)b"]) }
        let resume = section("resume", "resume", "Recently opened", ["r0"])
        let missed = section("missed", "missed", "The ones that got away", ["m0", "m1", "m2"])
        func titles(_ sections: [NextHomeSection]) -> [String] {
            NextHomeFeed.page(home: home(sections), saves: [], inbox: [], filter: .all).map { element in
                switch element {
                case let .rail(_, title, _), let .section(_, title, _, _), let .grid(_, title, _): title
                case .block: "block"
                }
            }
        }
        XCTAssertEqual(titles([resume] + spotlight + [missed]),
                       ["S0", "S1", "S2", "Recently opened", "S3", "S4", "The ones that got away"])
        XCTAssertEqual(titles([resume] + spotlight.prefix(4) + [missed]),
                       ["S0", "S1", "Recently opened", "S2", "S3", "The ones that got away"])
        XCTAssertEqual(titles([resume, spotlight[1]]), ["S1", "Recently opened"])
        XCTAssertEqual(titles(Array(spotlight.prefix(4))), ["S0", "S1", "S2", "S3"])
        XCTAssertEqual(titles([spotlight[1], missed]), ["S1", "The ones that got away"])
    }

    func testRailsWithoutATitleUseTheirOwnNames() {
        let page = NextHomeFeed.page(home: home([
            section("resume", "resume", " ", ["r0"]), section("c", "collection", "C", ["c0", "c1"]),
            section("missed", "missed", "", ["m0", "m1", "m2"]),
        ]), saves: [], inbox: [], filter: .all)
        XCTAssertEqual(outline(page), ["section C [2]", "rail Recently opened [\"r0\"]",
                                       "rail The ones that got away [\"m0\", \"m1\", \"m2\"]"])
    }

    /// A Spotlight section is one big card and a list of at most three, however many cards it has.
    func testASectionIsOneBigCardAndAtMostThreeRows() {
        let sizes = { (count: Int) in NextHomeFeed.sectionBlocks(self.cards(self.ids(count, "x"))).map { $0.rows.count + 1 } }
        XCTAssertEqual(sizes(0), [])
        XCTAssertEqual(sizes(1), [1])
        XCTAssertEqual(sizes(2), [2])
        XCTAssertEqual(sizes(3), [3])
        XCTAssertEqual(sizes(4), [4])
        XCTAssertEqual(sizes(5), [4])
        XCTAssertEqual(sizes(8), [4])
        let first = NextHomeFeed.sectionBlocks(cards(ids(6, "x"), picture: { $0 == "x5" }))
        XCTAssertEqual(first[0].hero.id, "x0", "The big card comes from the shown four, not the backlog")
        XCTAssertEqual(first[0].rows.map(\.id), ["x1", "x2", "x3"])
        let blocks = NextHomeFeed.sectionBlocks(cards(["a", "b", "c"], picture: { $0 == "b" }))
        XCTAssertEqual(blocks[0].hero.id, "b", "The first card with a picture is the big card")
        XCTAssertEqual(blocks[0].rows.map(\.id), ["a", "c"])
    }

    /// Cards past a section's four wait as its backlog: they are not in the tail, and finishing a
    /// shown card brings the next one into the list in the same section.
    func testASectionsLaterCardsWaitAsItsBacklog() {
        let saves = (ids(7, "d") + ["s0"]).map { item($0) }
        let full = home([section("hed-d0", "collection", "Second", ids(7, "d"))])
        let page = NextHomeFeed.page(home: full, saves: saves, inbox: [], filter: .all)
        XCTAssertEqual(page.flatMap(\.cards).map(\.id), ["d0", "d1", "d2", "d3", "s0"])
        let finished = home([section("hed-d0", "collection", "Second", ["d0", "d2", "d3", "d4", "d5", "d6"])])
        let after = NextHomeFeed.page(home: finished, saves: saves.filter { $0.id != "d1" }, inbox: [], filter: .all)
        XCTAssertEqual(after.map(\.id), page.map(\.id), "The section keeps its place and id")
        XCTAssertEqual(after.flatMap(\.cards).map(\.id), ["d0", "d2", "d3", "d4", "s0"])
    }

    func testAGridCollectionShowsTwelveCardsAsAGrid() {
        var grid = section("hed-g0", "collection", "Grid", ids(14, "g"))
        grid.layout = "grid"
        let saves = (ids(14, "g") + ["s0"]).map { item($0) }
        let page = NextHomeFeed.page(home: home([grid]), saves: saves, inbox: [], filter: .all)
        XCTAssertEqual(outline(page).first, "grid Grid \(ids(12, "g"))")
        XCTAssertEqual(page.flatMap(\.cards).map(\.id), ids(12, "g") + ["s0"],
                       "Its later cards wait as its backlog, out of the tail")
        let origins = NextHomeFeed.origins(page, surface: "home", editionId: "hed", fallbackSection: "Home")
        XCTAssertEqual(origins["g7"]?.section, "Grid")
        XCTAssertEqual(origins["g7"]?.position, 7)
    }

    func testInboxRailFollowsJustSavedOrLeadsWithoutIt() {
        let inbox = cards(ids(4, "i"))
        let withRecent = NextHomeFeed.page(home: editionHome, saves: [], inbox: inbox, filter: .all)
        XCTAssertEqual(withRecent.first?.id, "recent-recent")
        XCTAssertEqual(withRecent.firstIndex { $0.id == "inbox" }, 1)
        var sections = editionHome.sections
        sections.remove(at: 2)
        let without = NextHomeFeed.page(home: home(sections), saves: [], inbox: inbox, filter: .all)
        XCTAssertEqual(without.firstIndex { $0.id == "inbox" }, 0, "First without Just saved")
        let few = NextHomeFeed.page(home: editionHome, saves: [], inbox: cards(ids(2, "i")), filter: .all)
        XCTAssertNil(few.firstIndex { $0.id == "inbox" }, "Fewer than three waiting is no rail")
    }

    func testTailKeepsTheSavesOrderWithoutAnythingShownAbove() {
        let page = NextHomeFeed.page(home: editionHome, saves: saves, inbox: [], filter: .all)
        let tail = page.compactMap { element -> NextHomeBlock? in
            if case let .block(block, _) = element { return block } else { return nil }
        }
        XCTAssertEqual(tail.flatMap { [$0.spread.hero.id] + $0.spread.rows.map(\.id) }, ["s0", "s1", "s2", "s3", "s4"])
        XCTAssertEqual(tail.map(\.index), [3, 4], "Block sides keep alternating down the whole page")

        let nothingLeft = NextHomeFeed.page(home: editionHome, saves: [item("n0"), item("c1")], inbox: [], filter: .all)
        XCTAssertFalse(outline(nothingLeft).contains { $0.hasPrefix("block") }, "No heading without a tail")
    }

    func testWithoutAnEditionThePageIsTodaysFeed() {
        let saves = ids(13, "s").map { item($0) }
        let inbox = cards(ids(3, "i"))
        let missed = home([section("resume", "resume", "Jump back in", ["r0"]),
                           section("recent", "recent", "Just saved", ["s0"]),
                           section("missed", "missed", "Ones you missed", ["m0", "m1", "m2"])])
        for home in [missed, nil] as [NextHome?] {
            let page = NextHomeFeed.page(home: home, saves: saves, inbox: inbox, filter: .all)
            let spreads = NextHomeFeed.spreads(NextHomeFeed.items(home: home, saves: saves, filter: .all))
            var expected = spreads.map { "block - \($0.hero.id)" }
            if home != nil { expected.insert("rail Ones you missed [\"m0\", \"m1\", \"m2\"]", at: 3) }
            expected.insert("rail Inbox [\"i0\", \"i1\", \"i2\"]", at: 1)
            XCTAssertEqual(outline(page), expected)
        }
        XCTAssertEqual(outline(NextHomeFeed.page(home: missed, saves: ids(3, "s").map { item($0) }, inbox: inbox, filter: .all)),
                       ["block - r0", "rail Inbox [\"i0\", \"i1\", \"i2\"]", "rail Ones you missed [\"m0\", \"m1\", \"m2\"]"],
                       "With one block both rails follow it, inbox first")
    }

    func testNoCardAppearsTwiceEvenWhenSectionsRepeat() {
        var sections = editionHome.sections
        sections.insert(section("hed-n0", "collection", "Repeat", ["n0", "c1", "z0"]), at: 3)
        sections.insert(section("hed-n0", "collection", "Same id", ["z1", "z2"]), at: 4)
        let page = NextHomeFeed.page(home: home(sections), saves: saves + [item("z0")],
                                     inbox: cards(["i0", "i1", "n1", "i2"]), filter: .all)
        let shown = page.flatMap(\.cards).map(\.id)
        XCTAssertEqual(shown.count, Set(shown).count, "\(shown)")
        XCTAssertEqual(page.map(\.id).count, Set(page.map(\.id)).count)
        XCTAssertFalse(outline(page).contains { $0.hasPrefix("section Repeat") },
                       "A collection left with one new card is not shown")
        XCTAssertTrue(outline(page).contains("block Everything else s0"))
        XCTAssertTrue(shown.contains("z0"), "Its card is still on the page, in the tail")
    }

    func testUnknownKindsShowAsBlocks() {
        var sections = editionHome.sections
        sections.insert(section("future", "spotlight", "Something new", ids(6, "f")), at: 4)
        let page = NextHomeFeed.page(home: home(sections), saves: [], inbox: [], filter: .all)
        XCTAssertTrue(outline(page).contains("section Something new [4]"))
    }

    func testSameResponsesGiveTheSamePage() {
        let first = NextHomeFeed.page(home: editionHome, saves: saves, inbox: cards(ids(3, "i")), filter: .all)
        let again = NextHomeFeed.page(home: editionHome, saves: saves, inbox: cards(ids(3, "i")), filter: .all)
        XCTAssertEqual(first, again)
        XCTAssertEqual(first.map(\.id), [
            "recent-recent", "inbox", "collection-hed-c0", "resume-resume", "collection-hed-d0",
            "missed-missed", "tail-0", "tail-1",
        ])
    }

    func testFormatFiltersAreUnaffected() {
        for filter in NextContentFilter.allCases where filter != .all {
            let page = NextHomeFeed.page(home: editionHome, saves: saves, inbox: cards(ids(3, "i")), filter: filter)
            XCTAssertEqual(outline(page), NextHomeFeed.spreads(NextHomeFeed.items(home: nil, saves: saves, filter: filter))
                .map { "block - \($0.hero.id)" })
        }
    }
}
