import Nuke
import SwiftUI

/// Hands a Home page's cards to `AppImagePrefetchQueue`, top to bottom, with the pictures each
/// card will ask for at the size it will draw them (`NextCardPictures`). Each card reports itself
/// as it appears (`NextCardView`); the queue then decodes the next cards' pictures into memory.
/// Registering starts the page's first screen, so a filter page next door has its pictures
/// before it is swiped to.
///
/// The walk follows `NextHomePage` (`block`, `rows`, `rail` in `NextHomeView.swift`): the big card
/// of a block, then its rows; a rail's tiles in order.
struct NextHomePicturePrefetch: ViewModifier {
    let page: NextContentFilter
    let elements: [NextHomeElement]
    let layout: NextHomeLayout

    /// About the first screen of a phone's Home: a block's big card, its rows and a few tiles.
    static let firstScreen = 6

    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        content
            .onAppear(perform: register)
            .onChange(of: Signature(ids: elements.map(\.id), layout: layout, scale: displayScale)) { register() }
    }

    private struct Signature: Equatable {
        var ids: [String]
        var layout: NextHomeLayout
        var scale: CGFloat
    }

    private func register() {
        AppImagePrefetchQueue.shared.register(
            page: "\(page)", positions: Self.positions(elements, page: page, layout: layout, displayScale: displayScale),
            firstScreen: Self.firstScreen)
    }

    @MainActor static func positions(
        _ elements: [NextHomeElement], page: NextContentFilter, layout: NextHomeLayout, displayScale: CGFloat
    ) -> [(key: AnyHashable, requests: [ImageRequest])] {
        var positions: [(key: AnyHashable, requests: [ImageRequest])] = []
        func add(_ item: NextCardItem, _ placement: NextCardPlacement, size: NextCardSize, scale: CGFloat, width: CGFloat) {
            let key = NextCardSourceID(placement: placement, itemID: item.id, page: page)
            let requests = NextCardPictures.requests(
                item, size: size, scale: scale, width: width, displayScale: displayScale)
            positions.append((AnyHashable(key), requests))
        }
        func add(_ placed: NextHomeBlock) {
            let block = layout.block(placed.index)
            let spread = placed.spread
            add(spread.hero, .hero, size: .large(stage: layout.heroStage(block, rowCount: spread.rows.count)),
                scale: block.heroScale, width: block.heroWidth)
            for row in spread.rows {
                add(row, .row, size: .row, scale: block.rowScale, width: block.rowsWidth)
            }
        }
        for element in elements {
            switch element {
            case let .rail(_, _, cards):
                let scale = layout.tileScale
                for card in cards {
                    add(card, .inbox, size: .tile, scale: scale, width: NextCardDesign.tileWidth * scale)
                }
            case let .grid(_, _, cards):
                let columns = layout.gridColumns
                for (index, card) in cards.enumerated() {
                    let left = index % NextHomeFeed.gridPage < NextHomeFeed.gridPage / 2
                    add(card, .grid, size: .compact, scale: layout.gridScale,
                        width: left ? columns.left : columns.right)
                }
            case let .section(_, _, blocks, more):
                blocks.forEach(add)
                let columns = layout.gridColumns
                for (index, card) in more.enumerated() {
                    add(card, .grid, size: .compact, scale: layout.gridScale,
                        width: index % 2 == 0 ? columns.left : columns.right)
                }
            case let .block(placed, _):
                add(placed)
            }
        }
        return positions
    }
}

extension View {
    /// Prefetches the pictures of a Home page's cards as it scrolls (`NextHomePicturePrefetch`).
    func nextHomePicturePrefetch(
        _ page: NextContentFilter, elements: [NextHomeElement], layout: NextHomeLayout
    ) -> some View {
        modifier(NextHomePicturePrefetch(page: page, elements: elements, layout: layout))
    }
}
