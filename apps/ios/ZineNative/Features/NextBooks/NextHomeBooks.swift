import SwiftUI

/// Home's Books page: what you are reading, then what you want to read, as covers of one size like
/// the Library's Books. Home's store loads it and its filter button narrows it, as every format page.
struct NextHomeBooks: View {
    let sections: [NextHomeBookSection]
    let grid: NextBookGrid
    let transition: Namespace.ID?
    let open: (NextCardItem, NextCardSourceID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 38) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 16) {
                    NextLibrarySectionHeader(title: section.title)
                    LazyVGrid(columns: columns(section), alignment: .leading, spacing: section.isReading ? 22 : 24) {
                        ForEach(Array(section.books.enumerated()), id: \.element.id) { index, book in
                            NextHomeBookButton(
                                book: book, isReading: section.isReading, coverWidth: grid.coverWidth,
                                origin: NextOpenContext(surface: "home", section: "Books", position: index),
                                transition: transition, open: open)
                        }
                    }
                }
            }
        }
    }

    private func columns(_ section: NextHomeBookSection) -> [GridItem] {
        section.isReading
            ? Array(repeating: GridItem(.flexible(), spacing: grid.gap * 1.5, alignment: .top), count: grid.readingColumns)
            : Array(repeating: GridItem(.fixed(grid.coverWidth), spacing: grid.gap, alignment: .top), count: grid.columns)
    }
}

private struct NextHomeBookButton: View {
    let book: NextOwnBook
    let isReading: Bool
    let coverWidth: CGFloat
    let origin: NextOpenContext
    let transition: Namespace.ID?
    let open: (NextCardItem, NextCardSourceID) -> Void

    private var source: NextCardSourceID {
        NextCardSourceID(placement: .grid, itemID: book.id, page: .books, origin: origin)
    }

    var body: some View {
        Button {
            guard let card = NextCardItem(book.item.asHomeCard) else { return }
            ActionRowHaptics.play()
            open(card, source)
        } label: {
            Group {
                if isReading {
                    NextBookReadingLabel(book: book, coverWidth: coverWidth)
                } else {
                    NextBookCoverLabel(book: book, coverWidth: coverWidth)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .modifier(NextCardZoomSource(id: source, namespace: transition))
        .nextItemShown(book.id, origin: origin)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home-book")
    }
}
