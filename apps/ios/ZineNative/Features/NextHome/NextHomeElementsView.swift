import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// Home's elements as Home draws them: headed sections of blocks (a big card beside its rows),
/// sideways rails of tiles, and loose blocks. Home's pages use it, and so do zines, which are laid
/// out like Home. Its body is a `ForEach`, so inside a lazy stack each element is laid out lazily.
///
/// An editor can put a control on each card (`cardAccessory`, top trailing) and beside each
/// section's or rail's heading (`headingAccessory`, given the element's id).
struct NextHomeElementsView<CardAccessory: View, HeadingAccessory: View>: View {
    let elements: [NextHomeElement]
    let layout: NextHomeLayout
    let transition: Namespace.ID?
    let page: NextContentFilter
    let open: (NextCardItem, NextCardSourceID) -> Void
    @ViewBuilder var cardAccessory: (NextCardItem) -> CardAccessory
    @ViewBuilder var headingAccessory: (String) -> HeadingAccessory

    /// Set by Home: its cards record `item_shown` and carry their place to the open.
    @Environment(\.nextHomeShownScope) private var shownScope

    var body: some View {
        let origins = shownScope.map {
            NextHomeFeed.origins(elements, surface: $0.surface, editionId: $0.editionId, fallbackSection: $0.fallbackSection)
        } ?? [:]
        ForEach(elements) { element in
            switch element {
            case let .rail(_, title, cards) where cards.isEmpty:
                // A rail whose cards are still on their way keeps its place.
                railPlaceholder(title, layout: layout)
            case let .rail(id, title, cards):
                rail(id, title, cards: cards, layout: layout, origins: origins)
            case let .grid(id, title, cards):
                VStack(alignment: .leading, spacing: Self.headingGap) {
                    headed(id, title, layout: layout)
                    NextGridPages(
                        cards: cards, layout: layout, transition: transition, page: page, open: open,
                        cardAccessory: cardAccessory, origins: origins)
                }
            case let .section(id, title, blocks, more):
                VStack(alignment: .leading, spacing: Self.headingGap) {
                    headed(id, title, layout: layout)
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: layout.blockGap) {
                            ForEach(blocks) { placed in
                                block(placed.spread, layout: layout, index: placed.index, origins: origins)
                            }
                        }
                        if !more.isEmpty {
                            if !blocks.isEmpty {
                                Rectangle().fill(Ember.line).frame(height: 1).padding(.top, layout.rowTop)
                            }
                            moreGrid(more, layout: layout, origins: origins)
                        }
                    }
                }
            case let .block(placed, heading: title?):
                VStack(alignment: .leading, spacing: Self.headingGap) {
                    heading(title, layout: layout)
                    block(placed.spread, layout: layout, index: placed.index, origins: origins)
                }
            case let .block(placed, heading: nil):
                block(placed.spread, layout: layout, index: placed.index, origins: origins)
            }
        }
    }

    /// A heading with the editor's control, if any, at its end.
    private func headed(_ id: String, _ title: String, layout: NextHomeLayout) -> some View {
        HStack(alignment: .center, spacing: 12) {
            heading(title, layout: layout)
            headingAccessory(id)
        }
    }

    /// Between a heading and what it titles.
    static var headingGap: CGFloat { 14 }

    /// A section's or rail's heading. An edition's titles can be long, so it wraps rather than
    /// cutting off.
    private func heading(_ title: String, layout: NextHomeLayout) -> some View {
        Text(title)
            .font(.system(size: layout.pageWidth <= 520 ? 22 : 26, weight: .bold))
            .tracking(-0.04 * 26)
            .foregroundStyle(Ember.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }


    @ViewBuilder private func block(
        _ spread: NextSpread, layout: NextHomeLayout, index: Int, origins: [String: NextOpenContext]
    ) -> some View {
        let block = layout.block(index)
        let hero = NextCardView(
            item: spread.hero,
            size: .large(stage: layout.heroStage(block, rowCount: spread.rows.count)),
            scale: block.heroScale, width: block.heroWidth, transition: transition, page: page,
            open: open)
            .overlay(alignment: .topTrailing) { cardAccessory(spread.hero) }
            .modifier(NextHomeCardActivity(itemID: spread.hero.id, origin: origins[spread.hero.id]))
        if spread.rows.isEmpty {
            hero
        } else if block.twoColumns {
            HStack(alignment: .top, spacing: block.gap) {
                if block.heroOnRight {
                    rows(spread.rows, block: block, layout: layout, origins: origins)
                    hero
                } else {
                    hero
                    rows(spread.rows, block: block, layout: layout, origins: origins)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: block.gap) {
                hero
                rows(spread.rows, block: block, layout: layout, origins: origins)
            }
        }
    }

    /// The short list beside the big card, with a rule between rows.
    private func rows(
        _ items: [NextCardItem], block: NextHomeLayout.Block, layout: NextHomeLayout, origins: [String: NextOpenContext]
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(Ember.line)
                        .frame(height: 1)
                        .padding(.bottom, layout.rowTop)
                }
                NextCardView(item: item, size: .row, scale: block.rowScale, width: block.rowsWidth,
                             transition: transition, page: page, open: open)
                    .overlay(alignment: .topTrailing) { cardAccessory(item) }
                    .modifier(NextHomeCardActivity(itemID: item.id, origin: origins[item.id]))
                    .padding(.bottom, index < items.count - 1 ? layout.rowBottom : 0)
            }
        }
        .frame(width: block.rowsWidth, alignment: .topLeading)
    }

    /// A section's cards past its block (or all of a short one), in Home's grid cells: two
    /// columns filled across, row by row, as many rows as it takes, with a rule between rows.
    /// Nothing pages or hides: a zine shows everything in it.
    private func moreGrid(
        _ cards: [NextCardItem], layout: NextHomeLayout, origins: [String: NextOpenContext]
    ) -> some View {
        let columns = layout.gridColumns
        let rows = stride(from: 0, to: cards.count, by: 2).map { Array(cards[$0..<min($0 + 2, cards.count)]) }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, pair in
                if index > 0 { Rectangle().fill(Ember.line).frame(height: 1) }
                HStack(alignment: .top, spacing: columns.gap) {
                    ForEach(Array(pair.enumerated()), id: \.element.id) { column, item in
                        let width = column == 0 ? columns.left : columns.right
                        VStack(alignment: .leading, spacing: 6) {
                            NextCardView(item: item, size: .compact, scale: layout.gridScale, width: width,
                                         transition: transition, page: page, open: open)
                                .overlay(alignment: .topTrailing) { cardAccessory(item) }
                                .modifier(NextHomeCardActivity(itemID: item.id, origin: origins[item.id]))
                            // The zine owner's note, which a small cell has no line for.
                            if let note = item.note {
                                Text(note)
                                    .font(.system(size: 13 * layout.gridScale))
                                    .foregroundStyle(Ember.muted)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(width: width, alignment: .topLeading)
                    }
                }
                .padding(.vertical, columns.rowPadding)
            }
        }
    }

    /// A sideways rail of tiles running off the right edge of the page: what waits in the inbox, or
    /// old saves you missed.
    private func rail(
        _ id: String, _ title: String, cards: [NextCardItem], layout: NextHomeLayout, origins: [String: NextOpenContext]
    ) -> some View {
        let scale = layout.tileScale
        let tileHeight = NextTileDesign.railHeight(cards)
        return VStack(alignment: .leading, spacing: Self.headingGap) {
            headed(id, title, layout: layout)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 20 * scale) {
                    ForEach(cards) { item in
                        NextCardView(item: item, size: .tile, scale: scale,
                                     width: NextCardDesign.tileWidth * scale, transition: transition,
                                     page: page, tileHeight: tileHeight, open: open)
                            .overlay(alignment: .topTrailing) { cardAccessory(item) }
                            .modifier(NextHomeCardActivity(itemID: item.id, origin: origins[item.id]))
                    }
                }
                .scrollTargetLayout()
                .padding(.trailing, layout.margin)
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .padding(.trailing, -layout.margin)
        }
    }

    /// A rail's heading over empty tiles of the rail's height.
    private func railPlaceholder(_ title: String, layout: NextHomeLayout) -> some View {
        let scale = layout.tileScale
        return VStack(alignment: .leading, spacing: Self.headingGap) {
            heading(title, layout: layout)
            HStack(alignment: .top, spacing: 20 * scale) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 12 * scale)
                        .fill(Ember.bubble)
                        .frame(width: NextCardDesign.tileWidth * scale, height: NextCardDesign.tileHeight * scale)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
            .padding(.trailing, -layout.margin)
        }
        .accessibilityHidden(true)
    }

}

extension NextHomeElementsView where CardAccessory == EmptyView, HeadingAccessory == EmptyView {
    init(
        elements: [NextHomeElement], layout: NextHomeLayout, transition: Namespace.ID?, page: NextContentFilter,
        open: @escaping (NextCardItem, NextCardSourceID) -> Void
    ) {
        self.init(
            elements: elements, layout: layout, transition: transition, page: page, open: open,
            cardAccessory: { _ in EmptyView() }, headingAccessory: { _ in EmptyView() })
    }
}

/// A `grid` section's cards: pages of six small cells, two columns and three rows, side by side
/// in a sideways scroll that rests on a page at a time, with a dot per page under them (the old
/// Home's Jump Back In dots: orange for the page in view). On a phone a page takes Home's width;
/// on an opened Duo each column sits on its own side of the fold (Erik, 17 Dec 2026).
private struct NextGridPages<CardAccessory: View>: View {
    let cards: [NextCardItem]
    let layout: NextHomeLayout
    let transition: Namespace.ID?
    let page: NextContentFilter
    let open: (NextCardItem, NextCardSourceID) -> Void
    let cardAccessory: (NextCardItem) -> CardAccessory
    let origins: [String: NextOpenContext]

    @State private var shown: Int? = 0

    private var pages: [[NextCardItem]] {
        stride(from: 0, to: cards.count, by: NextHomeFeed.gridPage).map {
            Array(cards[$0..<min($0 + NextHomeFeed.gridPage, cards.count)])
        }
    }

    var body: some View {
        let columns = layout.gridColumns
        let pages = pages
        VStack(alignment: .center, spacing: 12) {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: layout.margin) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, cells in
                        grid(cells, columns: columns)
                            .frame(width: layout.content, alignment: .topLeading)
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
            .scrollPosition(id: $shown)
            .scrollClipDisabled()
            if pages.count > 1 {
                HStack(spacing: 7) {
                    ForEach(pages.indices, id: \.self) { index in
                        Circle()
                            .fill(index == (shown ?? 0) ? Ember.accent : Ember.muted.opacity(0.3))
                            .frame(width: 7, height: 7)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Pages")
                .accessibilityValue("Page \((shown ?? 0) + 1) of \(pages.count)")
            }
        }
        .onChange(of: cards.map(\.id)) { _, _ in
            shown = min(shown ?? 0, max(pages.count - 1, 0))
        }
    }

    /// One page: cells fill the left column top to bottom, then the right, with a rule between rows.
    private func grid(_ cells: [NextCardItem], columns: NextHomeLayout.GridColumns) -> some View {
        let rows = NextHomeFeed.gridPage / 2
        return HStack(alignment: .top, spacing: columns.gap) {
            ForEach(0..<2, id: \.self) { column in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<rows, id: \.self) { row in
                        let index = column * rows + row
                        if row > 0 {
                            Rectangle().fill(Ember.line).frame(height: 1)
                        }
                        Group {
                            if cells.indices.contains(index) {
                                cell(cells[index], width: column == 0 ? columns.left : columns.right)
                            } else {
                                Color.clear.frame(height: NextCardDesign.compact * layout.gridScale)
                            }
                        }
                        .padding(.vertical, columns.rowPadding)
                    }
                }
                .frame(width: column == 0 ? columns.left : columns.right, alignment: .topLeading)
            }
        }
    }

    private func cell(_ item: NextCardItem, width: CGFloat) -> some View {
        NextCardView(item: item, size: .compact, scale: layout.gridScale, width: width,
                     transition: transition, page: page, open: open)
            .overlay(alignment: .topTrailing) { cardAccessory(item) }
            .modifier(NextHomeCardActivity(itemID: item.id, origin: origins[item.id]))
    }
}

/// What Home's cards record (`item_shown`) and carry to an open: set by Home on its pages, not by
/// zines, which are laid out the same way.
struct NextHomeShownScope: Equatable {
    var surface: String
    var editionId: String?
    var fallbackSection: String
}

private struct NextHomeShownScopeKey: EnvironmentKey {
    static let defaultValue: NextHomeShownScope? = nil
}

extension EnvironmentValues {
    var nextHomeShownScope: NextHomeShownScope? {
        get { self[NextHomeShownScopeKey.self] }
        set { self[NextHomeShownScopeKey.self] = newValue }
    }
}

/// A Home card's `item_shown` and origin, when Home gave it a place.
private struct NextHomeCardActivity: ViewModifier {
    let itemID: String
    let origin: NextOpenContext?

    func body(content: Content) -> some View {
        if let origin {
            content.nextItemShown(itemID, origin: origin)
        } else {
            content
        }
    }
}
