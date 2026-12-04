import CoreGraphics
import XCTest
@testable import ZineCore

final class NextHomeLayoutTests: XCTestCase {
    func testPhoneWidthStacksAtHomesTypeScale() {
        let layout = NextHomeLayout(pageWidth: 390)
        XCTAssertFalse(layout.twoColumns)
        XCTAssertEqual(layout.margin, 16)
        XCTAssertEqual(layout.tabGap, 16, "The filter pills are spread out")
        XCTAssertEqual(NextHomeLayout.tabHeight, 48)
        let block = layout.block(1)
        XCTAssertFalse(block.heroOnRight, "Stacked blocks never swap sides")
        XCTAssertEqual(block.heroWidth, 358)
        XCTAssertEqual(block.rowScale, 0.88, accuracy: 0.0001)
        XCTAssertEqual(layout.heroStage(block, rowCount: 3), NextCardDesign.stage * 0.88, accuracy: 0.01)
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
