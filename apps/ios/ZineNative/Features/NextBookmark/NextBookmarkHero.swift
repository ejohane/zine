import SwiftUI

// The hero: the left column on a wide page, the top of a narrow one, as an album or show page.
// The item's artwork bleeds in from the page's edges and fades into the page colour (the colour
// is read from the same picture), drifting slower than the page as it scrolls and stretching when
// pulled down. Over its faded foot: a big bold centred title, the creator with their picture, one
// muted line of facts ("1 hr 45 min · YouTube", "12 min read · example.com"), one row of buttons
// (Bookmark, the Open pill, Complete), then a two-line description that opens in place.

struct NextBookmarkHero: View {
    let item: NextItem
    let page: NextBookmarkPage
    let store: NextBookmarkStore
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics
    /// The status and navigation bars' height: the artwork runs under them, the words never do.
    let topInset: CGFloat
    @Binding var expanded: NextBookmarkExpanded

    @Environment(\.openURL) private var openURL

    var body: some View {
        let artwork = NextBookmarkView.artworkURL(of: item)
        VStack(alignment: .center, spacing: 0) {
            if let artwork {
                let size = metrics.artworkSize(kind: page.kind)
                // Laid out at the hero's width; on the opened Duo the picture runs on into the
                // gap beside the list, where it fades.
                NextBookmarkBleedArtwork(
                    url: artwork, size: size, fadesTrailing: metrics.twoColumns, palette: palette)
                    .frame(width: metrics.heroWidth, height: size.height, alignment: .topLeading)
            } else {
                Color.clear.frame(height: topInset + 20)
            }
            VStack(alignment: .center, spacing: 0) {
                titleBlock
                    .padding(.bottom, 22)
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
                        .padding(.top, 22)
                }
            }
            .padding(.leading, metrics.leading)
            .padding(.trailing, metrics.twoColumns ? metrics.columnGap / 2 : metrics.trailing)
            // The words rise into the artwork's faded foot, as the references' titles do.
            .padding(.top, artwork == nil ? 0 : -metrics.artworkOverlap)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Title, creator and facts

    private var titleBlock: some View {
        VStack(spacing: 8) {
            Text(page.title)
                .font(.system(size: metrics.titleSize, weight: metrics.titleWeight))
                .tracking(metrics.titleTracking)
                .foregroundStyle(palette.ink)
                .multilineTextAlignment(.center)
                .lineLimit(page.kind == .post ? 4 : 5)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let creator = page.creator {
                creatorLine(creator)
            }
            if !page.meta.isEmpty || page.left != nil {
                metaLine
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The creator's name under the title, regular weight, with their picture to its left when
    /// there is one; the pair is centred under the title.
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
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var metaLine: Text {
        let rest = page.meta.joined(separator: " · ")
        guard let left = page.left else { return Text(rest) }
        return Text("\(left) left").foregroundStyle(palette.accentText).fontWeight(.bold)
            + Text(rest.isEmpty ? "" : " · " + rest)
    }

    // MARK: Buttons

    /// Bookmark, the wide Open pill, Complete: one centred row, as the references' Play row.
    private var actions: some View {
        let bookmarked = store.isBookmarked
        let finished = store.isFinished
        return HStack(spacing: metrics.isPhone ? 14 : 18) {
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
                HStack(spacing: 9) {
                    sourceMark
                    Text(NextBookmarkPage.openTitle)
                        .font(.system(size: 17, weight: .bold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 22)
                .frame(maxWidth: 240, minHeight: 54)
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

/// The item's artwork, edge to edge: no box and no rounded corners. It fades into the page colour
/// at its foot (and at its right edge beside the opened Duo's list), with a faint shade under the
/// bars at its top so their buttons read. As the page scrolls it drifts at about half the page's
/// speed (parallax), and pulled down past the top it stretches from its foot. All of it is a
/// static mask and a render-time effect: no state changes while scrolling.
struct NextBookmarkBleedArtwork: View {
    let url: URL
    let size: CGSize
    let fadesTrailing: Bool
    let palette: NextBookmarkPalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The share of the cover's height taken by black bars at each edge (YouTube's 4:3
    /// thumbnails of 16:9 videos): the picture is enlarged until they fall outside its frame.
    @State private var bars: Double

    init(url: URL, size: CGSize, fadesTrailing: Bool, palette: NextBookmarkPalette) {
        self.url = url
        self.size = size
        self.fadesTrailing = fadesTrailing
        self.palette = palette
        _bars = State(initialValue: NextBookmarkLetterboxReader.cached(url) ?? 0)
    }

    /// How much slower than the page the picture moves as it scrolls away.
    static let drift: CGFloat = 0.45

    var body: some View {
        let height = size.height
        let moves = !reduceMotion
        let drift = Self.drift
        // From Home, the card's picture is in memory: it stands in, in the first frame of the
        // zoom, until this larger size is decoded (`CachedRemoteImage`).
        CachedRemoteImage(url: url, targetSize: size, perfName: "bookmark.hero.picture") {
            palette.bubble
        }
        .frame(width: size.width, height: size.height)
        // Crops baked-in bars off: the picture grows until they are outside the frame.
        .scaleEffect(bars > 0 ? 1 / (1 - 2 * min(0.3, bars + 0.02)) : 1)
        .clipped()
        .task(id: url) {
            let found = await NextBookmarkLetterboxReader.bars(for: url)
            if found != bars { bars = found }
        }
        .overlay(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: min(140, height * 0.3))
        }
        .mask { fade }
        .visualEffect { content, proxy in
            let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
            let pulled = max(0, y)
            return content
                .scaleEffect(moves && pulled > 0 ? 1 + pulled / max(height, 1) : 1, anchor: .bottom)
                .offset(y: moves && y < 0 ? -y * drift : 0)
        }
        .accessibilityHidden(true)
    }

    /// Opaque over the top of the picture, clear at its foot; on the opened Duo also clear at its
    /// right edge, so it melts into the page beside the list.
    private var fade: some View {
        let down = LinearGradient(
            stops: [
                .init(color: .black, location: 0), .init(color: .black, location: 0.5),
                .init(color: .black.opacity(0.55), location: 0.74), .init(color: .clear, location: 1),
            ],
            startPoint: .top, endPoint: .bottom)
        return Group {
            if fadesTrailing {
                down.mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0), .init(color: .black, location: 0.62),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .leading, endPoint: .trailing)
                }
            } else {
                down
            }
        }
    }
}

/// The description: two lines in the page ink, a little softer than the title. Cut short, a bold MORE ends the second line over a fade;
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
            .foregroundStyle(palette.ink.opacity(palette.isTinted ? 0.9 : 0.85))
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
