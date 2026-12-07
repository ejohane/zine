import SwiftUI

// The hero: the left column on a wide page, the top of a narrow one. Artwork, a centred title with
// the creator (and their picture) under it, one muted line of facts, one row of buttons, then a two-line description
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
        VStack(spacing: 4) {
            Text(page.title)
                .font(.system(size: metrics.titleSize, weight: metrics.titleWeight))
                .tracking(metrics.titleTracking)
                .foregroundStyle(palette.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let creator = page.creator {
                creatorLine(creator)
            }
            metaLine
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
    }

    /// The creator's name, smaller and lighter than the title, with their picture to its left
    /// when there is one; the pair is centred under the title.
    private func creatorLine(_ creator: String) -> some View {
        HStack(spacing: 8) {
            if let avatar = NextBookmarkView.https(item.content.creatorImageUrl) {
                NextBookmarkAvatar(
                    url: avatar, size: NextBookmarkTitleScale.creatorAvatarSize, palette: palette,
                    perfName: "bookmark.hero.avatar")
            }
            Text(creator)
                .font(.system(size: NextBookmarkTitleScale.creatorSize, weight: .regular))
                .foregroundStyle(palette.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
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
                guard let url = URL(string: item.content.url) else { return }
                if page.kind == .article {
                    InAppBrowser.open(url, reader: true)
                } else {
                    openURL(url)
                }
            } label: {
                HStack(spacing: 9) {
                    sourceMark
                    Text(NextBookmarkPage.openTitle)
                        .font(.system(size: 16, weight: .bold))
                        .lineLimit(1)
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

    /// The platform's mark before "Open", drawn in the pill's ink (as the Library page draws the
    /// same marks on its monochrome controls), so it reads on every page colour, light and dark.
    private var sourceMark: some View {
        let logo: ProviderLogo = switch page.sourceMark {
        case let .asset(name): .asset(name)
        case let .symbol(name): .system(name)
        }
        return ProviderLogoView(logo: logo)
            .frame(width: 19, height: 19)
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
        // From Home, the card's picture is in memory: it stands in, in the first frame of the
        // zoom, until this larger size is decoded (`CachedRemoteImage`).
        let picture = CachedRemoteImage(url: url, targetSize: size, perfName: "bookmark.hero.picture") {
            palette.bubble
        }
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

/// The description: two muted lines. Cut short, a bold MORE ends the second line over a fade;
/// when they fit but a fuller description exists, MORE sits on its own line under them, never
/// over the words. Open, the whole text with LESS under it. MORE and LESS are the label size
/// (13pt), bold; their 44-point targets come from padding, not type.
struct NextBookmarkHeroDescription: View {
    let description: NextBookmarkDescription
    let palette: NextBookmarkPalette
    @Binding var expanded: Bool

    @State private var shownHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    private static let size = ZineNextTokens.TypeScale.body.size
    private static let spacing: CGFloat = 8

    /// The two lines cut the text short on screen.
    private var isCut: Bool { fullHeight > shownHeight + 1 }

    var body: some View {
        Group {
            if expanded {
                VStack(alignment: .trailing, spacing: 0) {
                    words(description.expandedText)
                        .textSelection(.enabled)
                    toggle(NextBookmarkPage.lessLabel, accessibility: "Show less", alignment: .trailing)
                }
            } else {
                VStack(alignment: .trailing, spacing: 0) {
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
                            if isCut { inlineMore }
                        }
                    // The short text fits but a fuller description exists: MORE goes under the
                    // words rather than over them.
                    if !isCut, description.full != nil {
                        toggle(
                            NextBookmarkPage.moreLabel, accessibility: "Show the full description",
                            alignment: .trailing)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// MORE at the end of the cut second line, over a fade into the page colour.
    private var inlineMore: some View {
        toggle(NextBookmarkPage.moreLabel, accessibility: "Show the full description", alignment: .bottomTrailing)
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

    /// MORE or LESS a step under the description's size (capitals in bold read large at the same
    /// size), bold; the 44-point target is the frame.
    private func toggle(_ title: String, accessibility: String, alignment: Alignment) -> some View {
        Button {
            expanded.toggle()
        } label: {
            Text(title)
                .font(.system(size: ZineNextTokens.TypeScale.label.size, weight: .bold))
                .foregroundStyle(palette.ink)
                .padding(.leading, 6)
                .frame(minWidth: 44, minHeight: 44, alignment: alignment)
                .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .accessibilityLabel(accessibility)
    }
}
