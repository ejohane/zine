import SwiftUI

// What books are drawn with wherever they show: the cover, the three-state control and a row for a
// book the catalogue knows.

/// A book's cover standing on the page. Every cover is the same shape (2:3) at the width it is
/// given, so a row of them lines up (Erik, 23 Dec 2026): a picture of another shape is cropped to
/// fill it. The spine's crease and the shadow make it a book rather than a thumbnail. Without a
/// picture its title and author are set on a plain cover.
struct NextBookCover: View {
    let title: String
    var author: String? = nil
    let url: URL?
    let width: CGFloat

    static let aspect: CGFloat = 1.5
    static func size(_ width: CGFloat) -> CGSize { CGSize(width: width, height: (width * aspect).rounded()) }

    var body: some View {
        let size = Self.size(width)
        let near = max(1, width * 0.02), far = max(2, width * 0.045)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: near, bottomLeadingRadius: near, bottomTrailingRadius: far, topTrailingRadius: far)
        Group {
            if let url {
                CachedRemoteImage(url: url, targetSize: size) { plain }
            } else {
                plain
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .overlay { crease }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.black.opacity(0.1), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.12), radius: width * 0.015, y: width * 0.01)
        .shadow(color: .black.opacity(0.2), radius: width * 0.07, y: width * 0.045)
        .accessibilityHidden(true)
    }

    /// Light along the spine's edge, then the shadow of the hinge.
    private var crease: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.16), location: 0), .init(color: .white.opacity(0.22), location: 0.018),
                .init(color: .black.opacity(0.14), location: 0.045), .init(color: .white.opacity(0.1), location: 0.065),
                .init(color: .clear, location: 0.12),
            ],
            startPoint: .leading, endPoint: .trailing)
            .allowsHitTesting(false)
    }

    private var plain: some View {
        VStack(alignment: .leading, spacing: width * 0.05) {
            Text(NextBookText.shortTitle(title))
                .font(.system(size: max(7, width * 0.115), weight: .semibold, design: .serif))
                .lineLimit(6)
            if let author, width >= 60 {
                Text(author).font(.system(size: max(6, width * 0.075))).opacity(0.8).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
        .padding(.leading, width * 0.14)
        .padding(.trailing, width * 0.08)
        .padding(.top, width * 0.14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(NextBookmarkPalette.color(NextLibraryText.monogramColor(for: title)))
    }
}

/// A book page's row of buttons: want to read, reading, read. The state it is in is the wide pill
/// with its name; the other two are round. A tap on another moves the pill there; a tap on the pill
/// goes one step back, and from the first takes the book off your books. Read is the Complete
/// button's green, with its sparks and haptic (`NextFinishButton`).
struct NextReadingControl: View {
    let state: NextReadingState?
    /// Whether there is a "Reading" to step back to from "Read".
    var startedBefore = false
    let palette: NextBookmarkPalette
    let tap: (NextReadingState) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var celebrations = 0
    @State private var sprayStart: Date?

    private static let height: CGFloat = 48

    var body: some View {
        HStack(spacing: 12) {
            ForEach(NextReadingState.allCases, id: \.self) { stop in
                button(stop)
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.78), value: state)
        .task(id: celebrations) {
            guard sprayStart != nil else { return }
            try? await Task.sleep(for: .seconds(NextFinishSpray.duration))
            if !Task.isCancelled { sprayStart = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reading state")
        .accessibilityIdentifier("next-reading-control")
    }

    private func button(_ stop: NextReadingState) -> some View {
        let isCurrent = stop == state
        // Not kept yet: the first stop still says what it does, but as an offer, not a state.
        let isWide = isCurrent || (state == nil && stop == .want)
        return Button {
            press(stop)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: stop.symbol(filled: isCurrent))
                    .font(.system(size: 17, weight: isCurrent ? .bold : .medium))
                    .contentTransition(.symbolEffect(.replace))
                if isWide {
                    Text(stop.title)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, isWide ? 20 : 0)
            .frame(minWidth: isWide ? 168 : Self.height, minHeight: Self.height)
            .foregroundStyle(ink(stop, isCurrent: isCurrent))
            .background(fill(stop, isCurrent: isCurrent), in: .capsule)
            // A name on its way out leaves with its pill, not over the button beside it.
            .clipShape(.capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.nextBookmark)
        .background {
            if stop == .read, let sprayStart {
                NextFinishSpray(start: sprayStart, seed: UInt64(celebrations))
                    .frame(width: NextFinishSpray.side, height: NextFinishSpray.side)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(stop.title)
        .accessibilityHint(hint(stop))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier("next-reading-\(stop.rawValue)")
    }

    private func press(_ stop: NextReadingState) {
        if stop == .read, state != .read {
            ActionRowHaptics.celebrate()
            if !reduceMotion {
                celebrations += 1
                sprayStart = .now
            }
        } else {
            sprayStart = nil
        }
        tap(stop)
    }

    private func fill(_ stop: NextReadingState, isCurrent: Bool) -> Color {
        guard isCurrent else { return palette.bubble }
        return stop == .read ? ZineNextTokens.Colors.done : palette.ink
    }

    private func ink(_ stop: NextReadingState, isCurrent: Bool) -> Color {
        guard isCurrent else { return palette.ink }
        return stop == .read ? ZineNextTokens.Colors.onDone : palette.canvas
    }

    private func hint(_ stop: NextReadingState) -> String {
        guard stop == state else { return "Moves the book to \(stop.title)" }
        guard let back = stop.stepBack(wasStarted: startedBefore) else { return "Takes the book off your books" }
        return "Moves the book back to \(back.title)"
    }
}

/// A book by the catalogue's facts: its cover, title and author, and either "Want to read" to add
/// it or where it already is. Holding it offers all three states.
struct NextBookRow: View {
    let book: NextBook
    let palette: NextBookmarkPalette
    var isAdding = false
    var client: NextAPIClient? = nil
    var cache: NextItemCache? = nil
    let add: (NextReadingState) -> Void

    static let coverWidth: CGFloat = 48

    var body: some View {
        HStack(spacing: 14) {
            if let client, let itemID = book.itemId, book.state != nil {
                NavigationLink {
                    NextBookmarkView(
                        itemID: itemID, client: client, cache: cache, origin: NextOpenContext(surface: "bookmark"))
                        .zineTabStackPage()
                } label: {
                    words
                }
                .buttonStyle(.nextBookmark)
            } else {
                words
            }
            status
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            NextBookmarkRule(palette: palette).padding(.leading, Self.coverWidth + 14)
        }
        .contentShape(.rect)
        .contextMenu {
            ForEach(NextReadingState.allCases, id: \.self) { state in
                Button {
                    choose(state)
                } label: {
                    Label(state.title, systemImage: state.symbol(filled: book.state == state))
                }
                .disabled(book.state == state)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var words: some View {
        HStack(spacing: 14) {
            NextBookCover(
                title: book.title, author: book.author, url: NextBookmarkView.https(book.cover), width: Self.coverWidth)
            VStack(alignment: .leading, spacing: 3) {
                Text(NextBookText.shortTitle(book.title))
                    .font(.system(size: 16))
                    .foregroundStyle(palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let author = book.author {
                    Text(author)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var status: some View {
        if let state = book.state {
            HStack(spacing: 5) {
                Image(systemName: state.symbol(filled: true)).font(.system(size: 11, weight: .bold))
                Text(state.title).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(palette.muted)
            .fixedSize()
            .transition(.opacity)
            .accessibilityElement(children: .combine)
        } else {
            Button {
                choose(.want)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                    Text(NextReadingState.want.title).font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(palette.ink)
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background(palette.bubble, in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.capsule)
                .fixedSize()
            }
            .buttonStyle(.nextBookmark)
            .disabled(isAdding)
            .opacity(isAdding ? 0.5 : 1)
            .accessibilityLabel("Want to read \(book.title)")
            .accessibilityIdentifier("next-book-add")
        }
    }

    private func choose(_ state: NextReadingState) {
        if state == .read { ActionRowHaptics.celebrate() }
        add(state)
    }
}

/// An e-reader, for opening a book in Kindle: the open book is already the Reading stop's. A solid
/// body around a page of text, deeper under the screen, as heavy as the Spotify mark beside it.
struct NextKindleMark: View {
    var body: some View {
        ZStack(alignment: .top) {
            Path { path in
                path.addRoundedRect(in: CGRect(x: 0, y: 0, width: 16, height: 21), cornerSize: CGSize(width: 3, height: 3), style: .continuous)
                path.addRoundedRect(in: CGRect(x: 2, y: 2, width: 12, height: 14), cornerSize: CGSize(width: 1, height: 1))
            }
            .fill(style: FillStyle(eoFill: true))
            VStack(alignment: .leading, spacing: 2) {
                ForEach(0..<3, id: \.self) { line in
                    Capsule().frame(width: line == 2 ? 5 : 8, height: 1.5)
                }
            }
            .padding(.top, 4.75)
        }
        .frame(width: 16, height: 21)
        .accessibilityHidden(true)
    }
}
