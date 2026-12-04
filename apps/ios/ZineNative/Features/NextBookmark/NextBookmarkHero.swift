import SwiftUI

// The hero: the left column on a wide page, the top of a narrow one. Artwork, a centred title with
// the creator under it, one muted line of facts, one row of buttons, then a two-line description
// that opens in place. A post shows its own stack, left-aligned, instead of artwork and title.

struct NextBookmarkHero: View {
    let item: NextItem
    let page: NextBookmarkPage
    let posts: [NextPost]
    let store: NextBookmarkStore
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics
    @Binding var expanded: NextBookmarkExpanded

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            if page.kind == .post {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(posts) { post in
                        NextBookmarkPostView(
                            post: post, context: post.id != posts.last?.id, palette: palette, metrics: metrics)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
                .padding(.bottom, 24)
            } else {
                artwork
                titleBlock
                    .padding(.bottom, 20)
            }
            actions
            if let failure = store.failure {
                NextBookmarkAlert(text: failure, palette: palette)
                    .padding(.top, 16)
            } else if let notice = store.notice {
                Text(notice)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
            if let description = page.heroDescription {
                NextBookmarkHeroDescription(description: description, palette: palette, expanded: $expanded.about)
                    .padding(.top, 20)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Artwork

    @ViewBuilder private var artwork: some View {
        if let url = NextBookmarkView.https(item.content.thumbnail) {
            let size = artworkSize
            NextBookmarkArtwork(url: url, size: size, palette: palette)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
                .padding(.bottom, 24)
        }
    }

    /// 16:9 across the column for video and articles; a square for podcasts, smaller than the
    /// column so the title stays near the top of the screen.
    private var artworkSize: CGSize {
        let column = metrics.columnWidth
        if page.kind == .podcast {
            let side = min(column, metrics.isPhone ? 300 : 380)
            return CGSize(width: side, height: side)
        }
        return CGSize(width: column, height: column * 9 / 16)
    }

    // MARK: Title, creator and facts

    private var titleBlock: some View {
        VStack(spacing: 2) {
            Text(page.title)
                .font(.system(size: metrics.titleSize, weight: metrics.titleWeight))
                .tracking(metrics.titleTracking)
                .foregroundStyle(palette.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let creator = page.creator {
                Text(creator)
                    .font(.system(size: metrics.titleSize, weight: .regular))
                    .tracking(metrics.titleTracking)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            metaLine
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }

    private var metaLine: Text {
        let rest = page.meta.joined(separator: " · ")
        guard let left = page.left else { return Text(rest) }
        return Text("\(left) left").foregroundStyle(palette.accentText).fontWeight(.bold)
            + Text(rest.isEmpty ? "" : " · " + rest)
    }

    // MARK: Buttons

    /// Bookmark, the wide Open pill, finished: one centred row, as the references' Play row.
    private var actions: some View {
        let bookmarked = store.isBookmarked
        let finished = store.isFinished
        return HStack(spacing: metrics.isPhone ? 12 : 16) {
            NextBookmarkRoundButton(
                symbol: bookmarked ? "bookmark.fill" : "bookmark", pressed: bookmarked, haptic: .medium,
                palette: palette
            ) {
                store.setBookmarked(!bookmarked)
            }
            .accessibilityLabel(NextBookmarkPage.bookmarkLabel(bookmarked))
            .accessibilityIdentifier("next-bookmark-toggle")

            Button {
                if let url = URL(string: item.content.url) { openURL(url) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: sourceSymbol)
                        .font(.system(size: 17, weight: .semibold))
                    Text(page.actionLabel)
                        .font(.system(size: 16, weight: .bold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 22)
                .frame(maxWidth: 260, minHeight: 52)
                .foregroundStyle(palette.canvas)
                .background(palette.ink, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.nextBookmark)
            .layoutPriority(1)
            .accessibilityLabel(page.actionLabel)
            .accessibilityIdentifier("next-bookmark-open")

            NextBookmarkRoundButton(symbol: "checkmark", pressed: finished, haptic: .medium, palette: palette) {
                store.setFinished(!finished)
            }
            .disabled(!store.canFinish)
            .accessibilityLabel(NextBookmarkPage.finishedLabel(finished))
            .accessibilityIdentifier("next-bookmark-finished")
        }
        .frame(maxWidth: .infinity)
    }

    /// The main button's mark: YouTube's play box, a play triangle for anything else that plays,
    /// an arrow for anything read.
    private var sourceSymbol: String {
        if item.content.platform == "youtube" { return "play.rectangle.fill" }
        return page.kind == .video || page.kind == .podcast ? "play.fill" : "arrow.up.right"
    }
}

/// The item's picture. On a neutral page: a clean rounded picture with a hairline edge. On a
/// tinted page there is no edge at all: the picture feathers out into the page colour on every
/// side, over a faint glow, so it sits in the page rather than on it. Both are static masks and
/// gradients, drawn once.
struct NextBookmarkArtwork: View {
    let url: URL
    let size: CGSize
    let palette: NextBookmarkPalette

    var body: some View {
        let picture = CachedRemoteImage(url: url, targetSize: size) { palette.bubble }
            .frame(width: size.width, height: size.height)
            .clipped()
        Group {
            if palette.isTinted {
                picture
                    .mask { feather }
                    .background {
                        RadialGradient(
                            colors: [palette.glow, .clear], center: .center, startRadius: 0,
                            endRadius: max(size.width, size.height) * 0.75)
                            .frame(width: size.width * 1.4, height: size.height * 1.4)
                    }
            } else {
                picture
                    .clipShape(.rect(cornerRadius: ZineNextTokens.Radius.media))
                    .overlay {
                        RoundedRectangle(cornerRadius: ZineNextTokens.Radius.media)
                            .strokeBorder(palette.line, lineWidth: ZineNextTokens.Size.rule)
                    }
            }
        }
        .accessibilityHidden(true)
    }

    /// Opaque in the middle, clear at the edges: a horizontal fade masked by a vertical one.
    private var feather: some View {
        let edge = min(size.width, size.height) * 0.16
        return fade(edge / max(size.width, 1), startPoint: .leading, endPoint: .trailing)
            .mask { fade(edge / max(size.height, 1), startPoint: .top, endPoint: .bottom) }
    }

    private func fade(_ fraction: CGFloat, startPoint: UnitPoint, endPoint: UnitPoint) -> LinearGradient {
        let f = min(0.45, max(0, fraction))
        return LinearGradient(
            stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: f),
                .init(color: .black, location: 1 - f), .init(color: .clear, location: 1),
            ],
            startPoint: startPoint, endPoint: endPoint)
    }
}

/// The description: two muted lines with a bold MORE at the end of the second when there is more
/// to read; open, the whole text with LESS under it. The same size and spacing either way.
struct NextBookmarkHeroDescription: View {
    let description: NextBookmarkDescription
    let palette: NextBookmarkPalette
    @Binding var expanded: Bool

    @State private var shownHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    private static let size = ZineNextTokens.TypeScale.body.size
    private static let spacing: CGFloat = 8

    /// Cut short on screen, or the description says more than its opening prose.
    private var canOpen: Bool { description.full != nil || fullHeight > shownHeight + 1 }

    var body: some View {
        Group {
            if expanded {
                VStack(alignment: .trailing, spacing: 2) {
                    words(description.expandedText)
                        .textSelection(.enabled)
                    toggle(NextBookmarkPage.lessLabel, accessibility: "Show less")
                }
            } else {
                words(description.short, lines: 2)
                    .textSelection(.enabled)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
                    .background(alignment: .topLeading) {
                        words(description.short)
                            .hidden()
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                            .accessibilityHidden(true)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if canOpen {
                            toggle(NextBookmarkPage.moreLabel, accessibility: "Show the full description")
                                .background(alignment: .bottomTrailing) {
                                    // Fades the cut line into the page colour ahead of MORE.
                                    HStack(spacing: 0) {
                                        LinearGradient(
                                            colors: [palette.canvas.opacity(0), palette.canvas],
                                            startPoint: .leading, endPoint: .trailing)
                                            .frame(width: 44)
                                        palette.canvas
                                    }
                                    .frame(height: Self.size * 1.3)
                                    .padding(.leading, -44)
                                    .accessibilityHidden(true)
                                }
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func words(_ text: String, lines: Int? = nil) -> some View {
        Text(text)
            .font(.system(size: Self.size))
            .lineSpacing(Self.spacing)
            .foregroundStyle(palette.muted)
            .multilineTextAlignment(.leading)
            .lineLimit(lines)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ title: String, accessibility: String) -> some View {
        Button {
            expanded.toggle()
        } label: {
            Text(title)
                .font(.system(size: Self.size, weight: .bold))
                .foregroundStyle(palette.ink)
                .padding(.leading, 6)
                .frame(minWidth: 44, minHeight: 44, alignment: .bottomTrailing)
                .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .accessibilityLabel(accessibility)
    }
}
