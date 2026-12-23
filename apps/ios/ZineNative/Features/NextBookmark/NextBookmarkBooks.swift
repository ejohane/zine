import SwiftUI

// Books on the bookmark page: a book's own hero, the books a save names, and the saves a book
// came up in.

/// The top of a book's page: its cover whole and centred, over a soft blur of itself that fills
/// the page's top and fades into its colour.
struct NextBookHeroCover: View {
    let title: String
    let author: String?
    let url: URL?
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics
    let topInset: CGFloat

    var body: some View {
        let cover = NextBookCover.size(metrics.bookCoverWidth)
        let top = topInset + 20
        NextBookCover(title: title, author: author, url: url, width: metrics.bookCoverWidth)
            .padding(.top, top)
            .padding(.bottom, 26)
            .frame(width: metrics.heroWidth)
            .background(alignment: .topLeading) {
                if let url { backdrop(url, height: top + cover.height + 190) }
            }
    }

    private func backdrop(_ url: URL, height: CGFloat) -> some View {
        let width = metrics.heroWidth + metrics.bleedLeading + (metrics.twoColumns ? metrics.columnGap / 2 : metrics.bleedTrailing)
        let reach: CGFloat = 80
        // A small decode drawn large: the blur costs no detail.
        return CachedRemoteImage(url: url, targetSize: CGSize(width: 72, height: 108)) { palette.bubble }
            .frame(width: width + reach * 2, height: height + reach)
            .blur(radius: 48)
            .frame(width: width, height: height)
            .clipped()
            .opacity(0.75)
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0), .init(color: .black, location: 0.45),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
            .mask {
                LinearGradient(
                    colors: metrics.twoColumns ? [.black, .black, .clear] : [.black, .black],
                    startPoint: .leading, endPoint: .trailing)
            }
            .offset(x: -metrics.bleedLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The books a save names, each to be added to your books in one tap.
struct NextBookmarkBooks: View {
    let heading: String
    let books: [NextBook]
    let store: NextBookmarkStore
    let client: NextAPIClient
    let palette: NextBookmarkPalette

    @State private var showsAll = false
    private static let limit = 6

    var body: some View {
        let shown = showsAll ? books : Array(books.prefix(Self.limit))
        VStack(alignment: .leading, spacing: 0) {
            NextBookmarkHeading(text: heading).padding(.bottom, 4)
            ForEach(shown) { book in
                NextBookRow(
                    book: book, palette: palette, isAdding: store.addingBooks.contains(book.id), client: client,
                    cache: store.itemCache
                ) { state in
                    Task { await store.addBook(book, state) }
                }
            }
            if books.count > Self.limit {
                NextBookmarkOutlineButton(
                    title: showsAll ? "Show fewer" : "Show all \(books.count) books", palette: palette
                ) { showsAll.toggle() }
                    .padding(.top, 16)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("next-bookmark-books")
    }
}

/// The saves a book was added from, newest first; each opens its page.
struct NextBookmarkCameFrom: View {
    let sources: [NextBookSource]
    let store: NextBookmarkStore
    let client: NextAPIClient
    let palette: NextBookmarkPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NextBookmarkHeading(text: "Where it came up").padding(.bottom, 4)
            ForEach(sources) { source in
                NavigationLink {
                    NextBookmarkView(
                        itemID: source.itemId, client: client, cache: store.itemCache,
                        origin: NextOpenContext(surface: "bookmark"))
                        .zineTabStackPage()
                } label: {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(source.title ?? "A save")
                                .font(.system(size: 16))
                                .foregroundStyle(palette.ink)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            if !source.line.isEmpty {
                                Text(source.line)
                                    .font(.system(size: 14))
                                    .foregroundStyle(palette.muted)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.muted)
                    }
                    .padding(.vertical, 12)
                    .contentShape(.rect)
                }
                .buttonStyle(.nextBookmark)
                .overlay(alignment: .bottom) { NextBookmarkRule(palette: palette) }
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("next-bookmark-came-from")
    }
}
