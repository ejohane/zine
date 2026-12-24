import CoreGraphics
import Foundation
import XCTest
@testable import ZineCore

final class NextHomeLayoutTests: XCTestCase {
    func testPhoneWidthStacksAtHomesTypeScale() {
        let layout = NextHomeLayout(pageWidth: 390)
        XCTAssertFalse(layout.twoColumns)
        XCTAssertEqual(layout.margin, 16)
        XCTAssertEqual(layout.tabGap, 16, "A phone's pills keep a little less room; the row scrolls")
        XCTAssertEqual(NextHomeLayout.tabHeight, 48)
        let block = layout.block(1)
        XCTAssertFalse(block.heroOnRight, "Stacked blocks never swap sides")
        XCTAssertEqual(block.heroWidth, 358)
        XCTAssertEqual(block.rowScale, 0.88, accuracy: 0.0001)
        XCTAssertEqual(layout.heroStage(block, rowCount: 3), NextCardDesign.stage * 0.88, accuracy: 0.01)
    }

    /// The pills float apart, as the system apps' glass pills do, with room above the row where
    /// nothing (no status bar) sits over it.
    func testFloatingPillsAreSpacedOutAndClearOfTheTop() {
        let phone = NextHomeLayout(pageWidth: 390)
        let wide = NextHomeLayout(pageWidth: 860, fold: 424...436)
        XCTAssertEqual(wide.tabGap, 20)
        XCTAssertEqual(wide.pillLeading, 18)
        XCTAssertEqual(wide.pillTrailing, 22)
        XCTAssertEqual(phone.pillLeading, 14)
        XCTAssertEqual(phone.pillTrailing, 18)
        // Under a phone's status bar a small gap; at a bare top edge half a pill's height.
        XCTAssertEqual(NextHomeLayout.tabsTop(safeAreaTop: 62), 12)
        XCTAssertEqual(NextHomeLayout.tabsTop(safeAreaTop: 0), NextHomeLayout.tabHeight / 2)
        XCTAssertEqual(NextHomeLayout.tabsTop(safeAreaTop: 0), 24)
        // A page's first card at rest sits under the row and its gap.
        XCTAssertEqual(phone.contentTop(safeAreaTop: 62), 12 + 48 + 28)
        XCTAssertEqual(wide.contentTop(safeAreaTop: 0), 24 + 48 + 28)
    }

    /// On a Duo Settings sits in the side strip, centred over the tab bar's capsule, just under
    /// the status items; anywhere the tab bar is not a capsule in that strip, it stays in the row.
    func testSettingsGoesInTheSideStripUnderTheStatusItems() {
        // The Duo in the Simulator: Home 382 wide, an 84-point strip, the capsule low in it.
        let home = CGRect(x: 0, y: 0, width: 382, height: 644)
        let capsule = CGRect(x: 394, y: 392, width: 48, height: 262)
        let center = NextHomeLayout.stripSettingsCenter(
            home: home, trailingInset: 84, tabBar: capsule)
        // Below where a Live Activity pushes the clock and signal (229 on a closed Duo).
        XCTAssertEqual(center, CGPoint(x: 418, y: 244 + 24))
        XCTAssertGreaterThan(center!.y - 24, 229)
        // A phone on its side: the tab bar is along the bottom, inside Home's width.
        XCTAssertNil(NextHomeLayout.stripSettingsCenter(
            home: home, trailingInset: 62, tabBar: CGRect(x: 250, y: 620, width: 400, height: 60)))
        // A bar filling the strip, or a capsule reaching up past the button, leaves no room.
        XCTAssertNil(NextHomeLayout.stripSettingsCenter(
            home: home, trailingInset: 84, tabBar: CGRect(x: 382, y: 0, width: 84, height: 644)))
        XCTAssertNil(NextHomeLayout.stripSettingsCenter(
            home: home, trailingInset: 84, tabBar: CGRect(x: 394, y: 220, width: 48, height: 400)))
        // No strip, or no tab bar.
        XCTAssertNil(NextHomeLayout.stripSettingsCenter(
            home: home, trailingInset: 0, tabBar: capsule))
        XCTAssertNil(NextHomeLayout.stripSettingsCenter(
            home: home, trailingInset: 84, tabBar: nil))
    }

    func testLibraryButtonsStackInTheSideStripWhenTheyFit() {
        let home = CGRect(x: 0, y: 0, width: 382, height: 644)
        let capsule = CGRect(x: 394, y: 392, width: 48, height: 262)
        let centers = NextHomeLayout.stripButtonCenters(home: home, trailingInset: 84, tabBar: capsule, count: 2)
        XCTAssertEqual(centers, [CGPoint(x: 418, y: 268), CGPoint(x: 418, y: 328)])
        // The second button would reach the capsule.
        XCTAssertNil(NextHomeLayout.stripButtonCenters(
            home: home, trailingInset: 84, tabBar: CGRect(x: 394, y: 350, width: 48, height: 300), count: 2))
        // A phone on its side keeps them in the title row.
        XCTAssertNil(NextHomeLayout.stripButtonCenters(
            home: home, trailingInset: 62, tabBar: CGRect(x: 250, y: 620, width: 400, height: 60), count: 2))
        XCTAssertNil(NextHomeLayout.stripButtonCenters(home: home, trailingInset: 84, tabBar: capsule, count: 0))
    }

    func testHomeStripTakesAsManyButtonsAsFit() {
        let home = CGRect(x: 0, y: 0, width: 382, height: 644)
        func strip(tabBarTop: CGFloat, inset: CGFloat = 84) -> NextHomeLayout.HomeStrip {
            NextHomeLayout.homeStrip(
                home: home, trailingInset: inset, tabBar: CGRect(x: 394, y: tabBarTop, width: 48, height: 262))
        }
        let (first, second, third) = (CGPoint(x: 418, y: 268), CGPoint(x: 418, y: 328), CGPoint(x: 418, y: 388))
        XCTAssertEqual(strip(tabBarTop: 424), .init(pick: first, settings: second, filter: third))
        XCTAssertEqual(strip(tabBarTop: 392), .init(pick: first, settings: second), "The Duo's own capsule")
        XCTAssertEqual(strip(tabBarTop: 350), .init(settings: first))
        XCTAssertEqual(strip(tabBarTop: 392, inset: 0), .init())
    }

    func testTabletWidthsKeepTwoColumnsAndSwapSides() {
        for width: CGFloat in [600, 676, 1000, 1366] {
            let layout = NextHomeLayout(pageWidth: width)
            XCTAssertTrue(layout.twoColumns, "\(width)")
            let first = layout.block(0), second = layout.block(1)
            XCTAssertFalse(first.heroOnRight)
            XCTAssertTrue(second.heroOnRight)
            XCTAssertGreaterThan(first.heroWidth, first.rowsWidth)
            XCTAssertEqual(first.heroWidth + first.gap + first.rowsWidth, layout.content, accuracy: 0.001)
            XCTAssertLessThanOrEqual(first.heroScale, first.rowScale)
        }
    }

    func testBigCardBesideThreeRowsIsAsTallAsTheList() {
        let layout = NextHomeLayout(pageWidth: 1000)
        let block = layout.block(0)
        let stage = layout.heroStage(block, rowCount: 3)
        XCTAssertEqual(stage + NextCardDesign.largeText * block.heroScale,
                       layout.rowsHeight(3, scale: block.rowScale), accuracy: 0.001)
        for width: CGFloat in [600, 1000] {
            let wide = NextHomeLayout(pageWidth: width), four = wide.block(0)
            XCTAssertEqual(wide.heroStage(four, rowCount: 4) + NextCardDesign.largeText * four.heroScale,
                           wide.rowsHeight(4, scale: four.rowScale), accuracy: 0.001,
                           "Beside an edition's four rows the big card is as tall as the list")
        }
        XCTAssertEqual(layout.heroStage(block, rowCount: 1), min(block.heroWidth * 9 / 16,
                       NextCardDesign.stage * block.heroOwnScale), accuracy: 0.001)
    }

    func testAFoldFallsBetweenTheColumns() {
        let layout = NextHomeLayout(pageWidth: 1020, fold: 500...520)
        let first = layout.block(0), second = layout.block(1)
        XCTAssertEqual(first.heroWidth, 440)
        XCTAssertEqual(first.rowsWidth, 440)
        XCTAssertEqual(layout.margin + first.heroWidth + NextHomeLayout.foldClearance, 500)
        XCTAssertEqual(first.gap, 44)
        XCTAssertTrue(second.heroOnRight)

        let uneven = NextHomeLayout(pageWidth: 1020, fold: 600...620)
        XCTAssertEqual(uneven.block(0).heroWidth, 540)
        XCTAssertEqual(uneven.block(1).heroWidth, 340, "A flipped block's big card takes the right side")

        let nearEdge = NextHomeLayout(pageWidth: 1020, fold: 250...270)
        XCTAssertNil(nearEdge.foldColumns)
        XCTAssertTrue(nearEdge.twoColumns)
        XCTAssertNil(NextHomeLayout(pageWidth: 400, fold: 190...210).foldColumns)
    }

    func testOnlyATallDivisionIsAVerticalFold() {
        XCTAssertEqual(NextHomeLayout.verticalFold(division: CGRect(x: 500, y: 0, width: 20, height: 900)), 500...520)
        XCTAssertNil(NextHomeLayout.verticalFold(division: CGRect(x: 0, y: 400, width: 900, height: 20)),
                     "A fold running across (the Duo on its side) is not one")
        XCTAssertNil(NextHomeLayout.verticalFold(division: nil))
    }

    /// A rail of text-only posts leaves out the picture's room; any tile with a picture keeps it.
    func testARailOfTextOnlyPostsIsShorter() {
        let url = URL(string: "https://example.invalid/rail")!
        func card(_ id: String, _ kind: NextCardKind, picture: URL? = nil) -> NextCardItem {
            NextCardItem(id: id, kind: kind, url: url, title: nil,
                         creator: .init(name: "joel", handle: nil, avatarURL: nil), description: nil,
                         body: "@dvause tragic tbh", pictureURL: picture, durationMinutes: nil,
                         savedAt: nil, progress: nil)
        }
        let posts = [card("a", .post), card("b", .post), card("c", .post)]
        XCTAssertEqual(NextTileDesign.railHeight(posts), NextTileDesign.text, accuracy: 0.0001)
        XCTAssertLessThan(NextTileDesign.railHeight(posts), NextCardDesign.tileHeight)
        XCTAssertEqual(NextTileDesign.railHeight(posts + [card("d", .post, picture: url)]),
                       NextCardDesign.tileHeight, accuracy: 0.0001)
        XCTAssertEqual(NextTileDesign.railHeight(posts + [card("e", .article)]),
                       NextCardDesign.tileHeight, accuracy: 0.0001)
    }

    func testATileIsTheSumOfItsReservedParts() {
        typealias Tile = NextTileDesign
        XCTAssertEqual(Tile.titleLines, 3, "A title keeps room for three lines, however short")
        XCTAssertEqual(Tile.summaryLines, 1, "and the description for one, there or not")
        XCTAssertEqual(NextCardDesign.tileWidth, 188)
        XCTAssertEqual(Tile.stage, 188 * 9 / 16, accuracy: 0.0001)
        // Each reserved line is at least as tall as the system font draws it (about 1.2x its size).
        XCTAssertGreaterThanOrEqual(Tile.title, CGFloat(Tile.titleLines) * Tile.titleSize * 1.2)
        XCTAssertGreaterThanOrEqual(Tile.summary, CGFloat(Tile.summaryLines) * Tile.summarySize * 1.2)
        let parts = Tile.stage + Tile.stageGap + Tile.title + Tile.titleGap + Tile.creator
            + Tile.summaryTop + Tile.summary + Tile.footer
        XCTAssertEqual(NextCardDesign.tileHeight, parts, accuracy: 0.0001)
        XCTAssertEqual(NextCardDesign.tileHeight, 252.35, accuracy: 0.0001)
        XCTAssertEqual(Tile.stage + Tile.stageGap + Tile.text, NextCardDesign.tileHeight, accuracy: 0.0001,
                       "A post tile gives its text the picture's room and is as tall as the rest")
        for width: CGFloat in [390, 600, 1000] {
            let scale = NextHomeLayout(pageWidth: width).tileScale
            XCTAssertEqual(NextCardDesign.tileHeight * scale, parts * scale, accuracy: 0.0001)
        }
    }

    func testCardSourcesDifferForTheSameItemInTwoPlaces() {
        let inBlock = NextCardSourceID(placement: .row, itemID: "i1")
        let onRail = NextCardSourceID(placement: .inbox, itemID: "i1")
        XCTAssertNotEqual(inBlock, onRail, "The zoom returns to the card that was tapped")
        XCTAssertEqual(inBlock, NextCardSourceID(placement: .row, itemID: "i1"))
        XCTAssertNotEqual(inBlock, NextCardSourceID(placement: .row, itemID: "i1", page: .articles),
                          "The same item on two filter pages is two sources")
    }
}
