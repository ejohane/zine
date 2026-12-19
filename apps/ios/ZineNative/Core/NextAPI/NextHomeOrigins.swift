import Foundation

extension NextHomeFeed {
    /// Where each card on a Home page sits, for its `item_shown` and the open it leads to: the
    /// section's title (a rail's, an edited section's, or the heading over the loose blocks, else
    /// `fallbackSection`) and the card's place in it, from 0, counting a block's big card before
    /// its rows. Loose blocks share one count under the heading above them. A card that shows
    /// twice keeps its first place.
    static func origins(
        _ elements: [NextHomeElement], surface: String, editionId: String?, fallbackSection: String
    ) -> [String: NextOpenContext] {
        var origins: [String: NextOpenContext] = [:]
        func place(_ cards: [NextCardItem], section: String, from start: Int) {
            for (offset, card) in cards.enumerated() where origins[card.id] == nil {
                origins[card.id] = NextOpenContext(
                    surface: surface, section: section, position: start + offset, editionId: editionId)
            }
        }
        var looseSection = fallbackSection
        var loosePosition = 0
        for element in elements {
            switch element {
            case let .rail(_, title, cards), let .grid(_, title, cards):
                place(cards, section: title, from: 0)
            case let .section(_, title, blocks, more):
                place(blocks.flatMap { [$0.spread.hero] + $0.spread.rows } + more, section: title, from: 0)
            case let .block(block, heading):
                if let heading, heading != looseSection {
                    looseSection = heading
                    loosePosition = 0
                }
                let cards = [block.spread.hero] + block.spread.rows
                place(cards, section: looseSection, from: loosePosition)
                loosePosition += cards.count
            }
        }
        return origins
    }
}
