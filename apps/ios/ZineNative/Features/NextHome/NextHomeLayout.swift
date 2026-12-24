import CoreGraphics

/// Home's layout for a page width, after `apps/next-web` (`SpotlightHome.tsx`,
/// `spotlight-home.css`). It depends on the page, never the device model, so every iPhone Duo
/// posture and rotation gets what its screen has room for: a big card beside three rows, or
/// stacked over them. A fold running top to bottom falls in the gap between the columns.
struct NextHomeLayout: Equatable {
    /// Home draws cards a little under their designed size (Erik, 28 Nov 2026).
    static let typeScale: CGFloat = 0.88
    static let rowMax: CGFloat = 1.25
    static let heroMax: CGFloat = 1.7
    /// Space kept between content and a fold.
    static let foldClearance: CGFloat = 12
    /// The narrowest column worth splitting at a fold.
    static let foldColumnMin: CGFloat = 260

    let pageWidth: CGFloat
    /// A fold running top to bottom, in page coordinates.
    var fold: ClosedRange<CGFloat>? = nil

    /// One block's columns and magnification.
    struct Block: Equatable {
        var twoColumns: Bool
        /// The big card's column, and whether it sits on the right.
        var heroWidth: CGFloat
        var heroOnRight: Bool
        var rowsWidth: CGFloat
        var gap: CGFloat
        var rowScale: CGFloat
        var heroScale: CGFloat
        /// The big card's magnification were it drawn whole.
        var heroOwnScale: CGFloat
    }

    var margin: CGFloat { pageWidth > 900 ? 48 : pageWidth > 520 ? 24 : 16 }
    var content: CGFloat { max(0, pageWidth - 2 * margin) }

    /// The columns either side of the fold, when both have room.
    var foldColumns: (left: CGFloat, right: CGFloat)? {
        guard let fold else { return nil }
        let left = fold.lowerBound - Self.foldClearance - margin
        let right = pageWidth - margin - fold.upperBound - Self.foldClearance
        return left >= Self.foldColumnMin && right >= Self.foldColumnMin ? (left, right) : nil
    }

    /// A `grid` section's two columns: either side of a fold when there is one, else halves of
    /// the content width.
    struct GridColumns: Equatable {
        var left: CGFloat
        var right: CGFloat
        var gap: CGFloat
        /// Above and below each cell, inside the rules between rows.
        var rowPadding: CGFloat
    }

    var gridColumns: GridColumns {
        let padding: CGFloat = pageWidth <= 520 ? 9 : 11
        if let fold = foldColumns {
            return GridColumns(left: fold.left, right: fold.right,
                               gap: max(0, content - fold.left - fold.right), rowPadding: padding)
        }
        let gap: CGFloat = pageWidth <= 520 ? 14 : content <= 720 ? 28 : 42
        let half = max(0, (content - gap) / 2)
        return GridColumns(left: half, right: half, gap: gap, rowPadding: padding)
    }

    /// A grid cell's magnification: designed size on a phone, a little larger on wider pages.
    var gridScale: CGFloat { pageWidth <= 520 ? 1 : 1.12 }

    /// Only a page as narrow as a phone stacks the big card over its rows.
    var twoColumns: Bool { foldColumns != nil || content > 540 }
    /// Between blocks, and around the rails: between Home's sections. Tightened by about a sixth
    /// (Erik, 5 Dec 2026: "make the sections slightly closer together"), then by a third more
    /// (Erik, 8 Dec 2026: "tighten all the spacing between the sections").
    var blockGap: CGFloat { pageWidth <= 520 ? 24 : content <= 720 ? 30 : 40 }
    /// Above each list row after the first, under its dividing line.
    var rowTop: CGFloat { pageWidth <= 520 ? 20 : 28 }
    let rowBottom: CGFloat = 6
    /// Under the filter row, before a page's first card at rest.
    var tabsBottom: CGFloat { pageWidth <= 900 ? 28 : 40 }
    /// Above and below the Pick for me line, between the filter row and a page's first card.
    var pickLineGap: CGFloat { pageWidth <= 520 ? 16 : 20 }
    /// Between the filter pills. They float apart as separate pieces of glass, as the system
    /// apps' do (Erik, 4 Dec 2026, after Health on the opened Duo); a phone's row scrolls
    /// sideways and keeps a little less.
    var tabGap: CGFloat { pageWidth > 520 ? 20 : 16 }
    /// Inside a pill: before its icon and after its title.
    var pillLeading: CGFloat { pageWidth > 520 ? 18 : 14 }
    var pillTrailing: CGFloat { pageWidth > 520 ? 22 : 18 }
    /// The filter row's height: the pills and the Settings button beside them.
    static let tabHeight: CGFloat = 48
    /// The least room between the Settings button and the tab bar under it, on a Duo's side strip.
    static let settingsAboveTabBar: CGFloat = 12
    /// The top of the first button in a Duo's side strip (Home's Settings, Library's Search, the
    /// reader's Back), from the top of the strip: under the status items even while a Live
    /// Activity shows. With music playing or a timer running, the system lengthens the Dynamic
    /// Island down the strip and moves the clock and signal below it, to 229 points on a closed
    /// Duo; at the old 174 (just under them with no activity, seen in the Simulator, 5 Dec 2026)
    /// the reader's Back sat hidden under them (Erik, 21 Dec 2026). An app cannot read where the
    /// status items end, so the buttons always start below the lower place. Where that leaves too
    /// little room, Home and Library keep their buttons in the row and the reader floats its own.
    static let stripSettingsTop: CGFloat = 244
    /// A top safe area at least this tall is a status bar (or Dynamic Island) above Home.
    static let statusBarMin: CGFloat = 24

    /// Above the filter row. Under a status bar a small gap; with nothing above it (an opened Duo,
    /// whose status items are in the side strip, or a phone on its side) half a pill's height, so
    /// the row floats clear of the edge with the page showing above it.
    static func tabsTop(safeAreaTop: CGFloat) -> CGFloat {
        safeAreaTop >= statusBarMin ? 12 : tabHeight / 2
    }

    /// Where a page's first card starts at rest, from the top safe area's edge: under the row and
    /// its gap. Pages scroll under the row from there.
    func contentTop(safeAreaTop: CGFloat) -> CGFloat {
        Self.tabsTop(safeAreaTop: safeAreaTop) + Self.tabHeight + tabsBottom
    }

    var tileScale: CGFloat { pageWidth <= 520 ? 0.9 : 0.95 }

    /// Magnification for a card given `width`: never under the designed size (before Home's type
    /// scale), never over `limit`.
    static func fit(_ width: CGFloat, _ limit: CGFloat) -> CGFloat {
        min(limit, max(1, width / NextCardDesign.wide)) * typeScale
    }

    /// Block `index` swaps sides with the one before it.
    func block(_ index: Int) -> Block {
        let flipped = index % 2 == 1
        let hero: CGFloat, rows: CGFloat, gap: CGFloat
        if let sides = foldColumns {
            (hero, rows) = flipped ? (sides.right, sides.left) : (sides.left, sides.right)
            gap = content - sides.left - sides.right
        } else if twoColumns {
            gap = content <= 720 ? 28 : min(112, max(40, content * 0.06))
            let share: CGFloat = content <= 720 ? 1.15 / 2.15 : 1.25 / 2.25
            hero = (content - gap) * share
            rows = content - gap - hero
        } else {
            (hero, rows) = (content, content)
            gap = min(112, max(40, content * 0.06))
        }
        let rowScale = Self.fit(rows, Self.rowMax)
        let own = Self.fit(hero, Self.heroMax)
        return Block(
            twoColumns: twoColumns, heroWidth: hero, heroOnRight: twoColumns && flipped,
            rowsWidth: rows, gap: gap, rowScale: rowScale,
            // The big card's type matches the rows' (Erik, 2 Dec 2026).
            heroScale: min(own, rowScale), heroOwnScale: own)
    }

    func rowsHeight(_ count: Int, scale: CGFloat) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * NextCardDesign.row * scale + CGFloat(count - 1) * (rowTop + rowBottom + 1)
    }

    /// The big card's picture height. Beside a list of three or four (an edition's collection can
    /// have four) the card is exactly as tall as the list; beside fewer the picture keeps the size
    /// it would have if the card were magnified whole.
    func heroStage(_ block: Block, rowCount: Int) -> CGFloat {
        if block.twoColumns, rowCount >= 3 {
            let matched = rowsHeight(min(rowCount, 4), scale: block.rowScale)
                - NextCardDesign.largeText * block.heroScale
            if matched > 80 * block.heroScale { return matched }
        }
        return min(block.heroWidth * 9 / 16, NextCardDesign.stage * block.heroOwnScale)
    }
}

/// Designed card sizes, in the web cards' units.
enum NextCardDesign {
    static let wide: CGFloat = 392
    static let large: CGFloat = 368
    static let stage: CGFloat = wide * 9 / 16
    /// What a large card holds under its picture.
    static let largeText: CGFloat = large - stage
    /// A list row on Home: the compact card plus room between its text and footer.
    static let row: CGFloat = 84 + 20
    /// A grid cell (`NextCardSize.compact`): its 40-unit thumbnail and two lines of title.
    static let compact: CGFloat = 48
    static let tileWidth: CGFloat = NextTileDesign.width
    static var tileHeight: CGFloat { NextTileDesign.height }
}

/// A rail tile, part by part, in designed units. Every tile on a rail is one height with its footer
/// at the foot. The height holds `titleLines` of title and `summaryLines` of description; a shorter
/// title gives its spare room to the description, under the creator line that follows the title
/// directly (Erik, 10 Dec 2026), and a tile with no description leaves that room empty (Erik, 4 Dec 2026:
/// a four-line title pushed the footer out of the tile). The web tile (`cards.css`, 188 x 258) lets
/// its content take whatever the title leaves; native fixes it at the web's own split for a
/// three-line title, so the height is the sum of the parts below and cannot drift from them.
enum NextTileDesign {
    static let width: CGFloat = 188
    /// The picture, 16:9 across the tile, and the space under it.
    static let stage: CGFloat = width * 9 / 16
    static let stageGap: CGFloat = 10
    static let titleSize: CGFloat = 16
    static let titleLine: CGFloat = 19
    static let titleLines = 3
    static let titleGap: CGFloat = 6
    /// The creator row: its avatar's height.
    static let creator: CGFloat = 24
    static let summaryTop: CGFloat = 4
    static let summarySize: CGFloat = 13
    static let summaryLine: CGFloat = 17
    static let summaryLines = 1
    static let footer: CGFloat = 28

    /// The height a line of text takes on screen: its designed line, or the system font's own
    /// line height when that is taller (about 1.2 times its size), so reserved room always holds
    /// the lines it is reserved for.
    static func drawnLine(size: CGFloat, line: CGFloat) -> CGFloat { max(line, size * 1.2) }

    static var title: CGFloat { CGFloat(titleLines) * drawnLine(size: titleSize, line: titleLine) }

    /// The description's line limit under a title of `titleLines` lines: its own line plus as many
    /// as fit in the title room the title leaves empty, so the footer never moves.
    static func summaryLines(afterTitleLines lines: Int) -> Int {
        let spare = CGFloat(titleLines - min(max(lines, 1), titleLines)) * drawnLine(size: titleSize, line: titleLine)
        return summaryLines + Int(spare / drawnLine(size: summarySize, line: summaryLine))
    }
    static var summary: CGFloat { CGFloat(summaryLines) * drawnLine(size: summarySize, line: summaryLine) }

    /// Everything under the picture. A post tile has no picture and gives its text this and the
    /// picture's room together, so it is as tall as the others.
    static var text: CGFloat { title + titleGap + creator + summaryTop + summary + footer }
    static var height: CGFloat { stage + stageGap + text }

    /// A rail's tile height: the full height, unless no tile on it has a picture to show (a rail
    /// of text-only posts), when the picture's room is left out, so a rail of short posts is not
    /// a row of mostly empty boxes (Erik, 8 Dec 2026: far too much room under the inbox).
    static func railHeight(_ cards: [NextCardItem]) -> CGFloat {
        cards.contains { $0.kind != .post || $0.hasPicture } ? height : text
    }
}

extension NextHomeLayout {
    /// A fold running top to bottom (an opened iPhone Duo): the horizontal span of a hinge rect
    /// that is taller than wide, or nil without one.
    static func verticalFold(division: CGRect?) -> ClosedRange<CGFloat>? {
        guard let division, division.height > division.width else { return nil }
        return division.minX...division.maxX
    }

    /// Where the Settings button sits on a Duo with the tab bar in a side strip, in window
    /// coordinates: in the strip past Home's trailing edge, centred over the tab bar's capsule, at
    /// the top of the strip just under the status items (Erik, 5 Dec 2026: "the right side
    /// space"; level with the pills the system frosts it). Nil (the button stays at the end of the
    /// filter row) unless the tab bar is in that strip and narrow enough to be its vertical
    /// capsule, with room for the button above it.
    static func stripSettingsCenter(
        home: CGRect, trailingInset: CGFloat, tabBar: CGRect?
    ) -> CGPoint? {
        guard let tabBar, trailingInset >= tabHeight, !tabBar.isEmpty,
              tabBar.minX >= home.maxX - 1, tabBar.width <= trailingInset + 1
        else { return nil }
        let center = CGPoint(x: tabBar.midX, y: home.minY + stripSettingsTop + tabHeight / 2)
        guard center.y + tabHeight / 2 + settingsAboveTabBar <= tabBar.minY else { return nil }
        return center
    }

    /// Space between buttons stacked in a side strip.
    static let stripButtonGap: CGFloat = 12

    /// Where `count` buttons sit in a Duo's side strip, top to bottom from where Settings sits on
    /// Home (Library's Search and New collection; Erik, 8 Dec 2026: "move the search and plus to
    /// the right side ... when horizontal"). Nil unless every one fits above the tab bar.
    static func stripButtonCenters(
        home: CGRect, trailingInset: CGFloat, tabBar: CGRect?, count: Int
    ) -> [CGPoint]? {
        guard count > 0, let tabBar,
              let first = stripSettingsCenter(home: home, trailingInset: trailingInset, tabBar: tabBar)
        else { return nil }
        let step = tabHeight + stripButtonGap
        let centers = (0..<count).map { CGPoint(x: first.x, y: first.y + CGFloat($0) * step) }
        guard let last = centers.last, last.y + tabHeight / 2 + settingsAboveTabBar <= tabBar.minY else { return nil }
        return centers
    }

    /// Home's buttons in a Duo's side strip; nil for one that does not go there.
    struct HomeStrip: Equatable {
        var pick: CGPoint?
        var settings: CGPoint?
        var filter: CGPoint?
    }

    /// Pick for me over Settings over the format pages' filter button. With room for two the
    /// filter button stays in the filter row; with room for one only Settings is here.
    static func homeStrip(home: CGRect, trailingInset: CGFloat, tabBar: CGRect?) -> HomeStrip {
        for count in [3, 2, 1] {
            guard let centers = stripButtonCenters(
                home: home, trailingInset: trailingInset, tabBar: tabBar, count: count) else { continue }
            return count == 1 ? HomeStrip(settings: centers[0])
                : HomeStrip(pick: centers[0], settings: centers[1], filter: count == 3 ? centers[2] : nil)
        }
        return HomeStrip()
    }
}

/// Where a card sits on Home. The same item can show twice (in a block and on the inbox rail),
/// so the zoom into the bookmark page comes from, and returns to, the card that was tapped.
enum NextCardPlacement: String, Hashable, Sendable {
    case hero
    case row
    case inbox
    case grid
    /// The one card of Pick for me.
    case pick
}

/// The matched-transition source of one card on Home. Each filter is its own page and an item can
/// be on more than one (under "All" and under its format), so the page is part of the source too.
struct NextCardSourceID: Hashable, Sendable {
    var placement: NextCardPlacement
    var itemID: String
    var page: NextContentFilter = .all
    /// Where the card sits (section, place, edition), carried to the bookmark page for the open it
    /// leads to. Not part of the card's identity as a zoom source.
    var origin: NextOpenContext? = nil

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.placement == rhs.placement && lhs.itemID == rhs.itemID && lhs.page == rhs.page
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(placement)
        hasher.combine(itemID)
        hasher.combine(page)
    }
}
