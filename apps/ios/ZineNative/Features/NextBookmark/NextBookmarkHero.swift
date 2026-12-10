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
    /// Opens the creator page from the creator line.
    var client: NextAPIClient? = nil

    @Environment(\.openURL) private var openURL
    @Environment(\.recordNextOpen) private var recordOpen

    /// Prototype: a YouTube video plays here, in YouTube's embedded player, in place of its
    /// cover; a Spotify episode or track in Spotify's compact player under the buttons.
    @State private var playing = false
    /// The player's error when it can't play here; Open then goes to the service's app.
    @State private var playerError: Int?

    /// What plays inline, unless it already refused to play here.
    private var inlinePlayer: NextInlinePlayer? {
        playerError == nil ? NextInlinePlayer.of(item) : nil
    }

    /// The YouTube player standing in for the cover, while it plays.
    private var videoPlayer: NextInlinePlayer? {
        guard playing, case .youtube? = inlinePlayer else { return nil }
        return inlinePlayer
    }

    /// The Spotify player under the buttons, while it plays.
    private var audioPlayer: NextInlinePlayer? {
        guard playing, case .spotify? = inlinePlayer else { return nil }
        return inlinePlayer
    }

    var body: some View {
        let artwork = videoPlayer == nil ? NextBookmarkView.artworkURL(of: item) : nil
        VStack(alignment: .center, spacing: 0) {
            if let videoPlayer {
                videoPlayerView(videoPlayer)
            } else if let artwork {
                let size = metrics.artworkSize(kind: page.kind)
                let foot = NextBookmarkBleedArtwork.foot(for: size)
                // Laid out at the hero's width; it runs on past the page's sides into the space
                // under the system's controls, and on the opened Duo into the gap beside the
                // list, where it fades. Its blurred foot lies under the title.
                NextBookmarkBleedArtwork(
                    url: artwork, size: size, foot: foot, fadesTrailing: metrics.twoColumns, palette: palette)
                    .frame(width: size.width, height: size.height + foot, alignment: .topLeading)
                    .offset(x: -metrics.bleedLeading)
                    .frame(width: metrics.heroWidth, height: size.height + foot, alignment: .topLeading)
            } else {
                Color.clear.frame(height: topInset + 20)
            }
            VStack(alignment: .center, spacing: 0) {
                titleBlock
                    .padding(.bottom, 22)
                actions
                if let audioPlayer {
                    embedded(audioPlayer)
                        .frame(height: NextSpotifyEmbed.height)
                        .clipShape(.rect(cornerRadius: 12))
                        .frame(maxWidth: 560)
                        .padding(.top, 20)
                        .transition(.opacity)
                }
                if let playerError, let failed = NextInlinePlayer.of(item) {
                    Text(failed.message(forError: playerError))
                        .font(.system(size: 13))
                        .foregroundStyle(palette.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                }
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
            .padding(.top, artwork.map { _ in
                -(metrics.artworkOverlap + NextBookmarkBleedArtwork.foot(for: metrics.artworkSize(kind: page.kind)))
            } ?? 0)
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
                .lineLimit(3)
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
    /// there is one; the pair is centred under the title. It opens the creator page.
    @ViewBuilder private func creatorLine(_ creator: String) -> some View {
        if let name = item.creatorName {
            NextCreatorLink(name: name, imageURL: item.content.creatorImageUrl, client: client) {
                creatorLabel(creator)
            }
            .accessibilityIdentifier("next-bookmark-creator")
        } else {
            creatorLabel(creator)
        }
    }

    private func creatorLabel(_ creator: String) -> some View {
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
                symbol: bookmarked ? "bookmark.fill" : "bookmark", pressed: bookmarked, haptic: .heavy,
                palette: palette
            ) {
                store.setBookmarked(!bookmarked)
            }
            .accessibilityLabel(NextBookmarkPage.bookmarkLabel(bookmarked))
            .accessibilityIdentifier("next-bookmark-toggle")

            Button {
                guard let url = URL(string: item.content.url) else { return }
                recordOpen(item)
                if !playing, inlinePlayer != nil {
                    withAnimation(.easeInOut(duration: 0.25)) { playing = true }
                } else if page.kind == .article {
                    InAppBrowser.open(url, reader: true)
                } else {
                    openURL(url)
                }
            } label: {
                HStack(spacing: 9) {
                    sourceMark
                    Text(showsPlay ? "Play" : NextBookmarkPage.openTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: 216, minHeight: 48)
                .foregroundStyle(palette.canvas)
                .background(palette.ink, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.nextBookmark)
            .layoutPriority(1)
            .accessibilityLabel(showsPlay ? "Play here" : page.actionLabel)
            .accessibilityIdentifier("next-bookmark-open")

            NextBookmarkRoundButton(symbol: "checkmark", pressed: finished, haptic: .heavy, palette: palette) {
                store.setFinished(!finished)
            }
            .disabled(!store.canFinish)
            .accessibilityLabel(NextBookmarkPage.finishedLabel(finished))
            .accessibilityIdentifier("next-bookmark-finished")
        }
        .frame(maxWidth: .infinity)
    }

    /// Before the video starts, the pill plays it here; once it is playing, it opens YouTube.
    private var showsPlay: Bool { !playing && inlinePlayer != nil }

    // MARK: Player (prototype)

    /// YouTube's player at 16:9, under the status and navigation bars: edge to edge in one column,
    /// inset with rounded corners in the opened Duo's hero column.
    private func videoPlayerView(_ player: NextInlinePlayer) -> some View {
        let inset = metrics.twoColumns
        return VStack(spacing: 0) {
            Color.clear.frame(height: topInset)
            embedded(player)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(.rect(cornerRadius: inset ? 12 : 0))
                .padding(.leading, inset ? metrics.leading : 0)
                .padding(.trailing, inset ? metrics.columnGap / 2 : 0)
        }
        .frame(width: metrics.heroWidth)
        .padding(.bottom, 20)
        .transition(.opacity)
    }

    /// The service's player; when it refuses, the page goes back to the cover and Open.
    private func embedded(_ player: NextInlinePlayer) -> some View {
        NextEmbeddedPlayerView(player: player, start: NextInlinePlayer.startSeconds(for: item)) { event in
            if case let .failed(code) = event {
                withAnimation(.easeInOut(duration: 0.25)) {
                    playerError = code
                    playing = false
                }
            }
        }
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

/// The item's artwork, edge to edge: no box, no rounded corners and no hard edge anywhere. Its foot
/// dissolves into a blurred continuation of itself (the picture and its mirror image under it,
/// softened), which then fades into the page colour, as Podcasts does (Erik, 7 Dec 2026); on the
/// opened Duo it also melts away at its right edge beside the list. Nothing shades its top. As the
/// page scrolls it drifts at about half the page's speed (parallax), and pulled down past the top
/// it stretches from its foot. All of it is a static mask and a render-time effect: no state
/// changes while scrolling.
struct NextBookmarkBleedArtwork: View {
    let url: URL
    /// The picture's own frame; the blurred foot runs `foot` points further down.
    let size: CGSize
    let foot: CGFloat
    let fadesTrailing: Bool
    let palette: NextBookmarkPalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether the cover has black bars baked in (YouTube's 4:3 thumbnails of 16:9 videos), and
    /// its shape: the picture is enlarged just enough that they fall outside its frame.
    @State private var cover: NextBookmarkLetterboxReader.Cover

    init(url: URL, size: CGSize, foot: CGFloat, fadesTrailing: Bool, palette: NextBookmarkPalette) {
        self.url = url
        self.size = size
        self.foot = foot
        self.fadesTrailing = fadesTrailing
        self.palette = palette
        _cover = State(initialValue: NextBookmarkLetterboxReader.cached(url) ?? .plain)
    }

    /// How much slower than the page the picture moves as it scrolls away.
    static let drift: CGFloat = 0.45
    /// The blur of the continuation, in points.
    static let softness: CGFloat = 28

    /// How far the blurred continuation runs below the picture.
    static func foot(for size: CGSize) -> CGFloat {
        (min(200, size.height * 0.45)).rounded()
    }

    var body: some View {
        let height = size.height
        let full = height + foot
        let moves = !reduceMotion
        let drift = Self.drift
        let zoom = NextBookmarkLetterbox.zoom(
            bars: cover.bars, pictureAspect: cover.aspect, frameAspect: Double(size.width / max(height, 1)))
        // Wider than the frame by the blur's reach each side, so the softened edges fall outside.
        let reach = Self.softness * 2
        let soft = CGSize(width: size.width + reach * 2, height: height)
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                blurSource(size: soft, zoom: zoom)
                blurSource(size: soft, zoom: zoom).scaleEffect(x: 1, y: -1)
            }
            .blur(radius: Self.softness)
            .frame(width: size.width, height: full, alignment: .top)

            // From Home, the card's picture is in memory: it stands in, in the first frame of the
            // zoom, until this larger size is decoded (`CachedRemoteImage`).
            CachedRemoteImage(url: url, targetSize: size, perfName: "bookmark.hero.picture") {
                palette.bubble
            }
            .frame(width: size.width, height: height)
            // Crops baked-in bars off: the picture grows until they are outside the frame.
            .scaleEffect(zoom)
            .clipped()
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0), .init(color: .black, location: 0.58),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
        }
        .frame(width: size.width, height: full, alignment: .top)
        .clipped()
        .task(id: url) {
            let found = await NextBookmarkLetterboxReader.cover(for: url)
            if found != cover { cover = found }
        }
        .mask { fade(pictureShare: height / max(full, 1)) }
        .visualEffect { content, proxy in
            let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
            let pulled = max(0, y)
            return content
                .scaleEffect(moves && pulled > 0 ? 1 + pulled / max(full, 1) : 1, anchor: .bottom)
                .offset(y: moves && y < 0 ? -y * drift : 0)
        }
        .accessibilityHidden(true)
    }

    /// A small decode of the picture for the blur, drawn large: softness costs no detail.
    private func blurSource(size: CGSize, zoom: Double) -> some View {
        let across: CGFloat = 72
        return CachedRemoteImage(
            url: url, targetSize: CGSize(width: across, height: (across * size.height / max(size.width, 1)).rounded())
        ) {
            palette.bubble
        }
        .frame(width: size.width, height: size.height)
        .scaleEffect(zoom)
        .clipped()
    }

    /// Opaque over the picture, clear at the end of its blurred foot; on the opened Duo also
    /// clear at its right edge, so it melts into the page beside the list.
    private func fade(pictureShare: CGFloat) -> some View {
        let down = LinearGradient(
            stops: [
                .init(color: .black, location: 0), .init(color: .black, location: pictureShare * 0.8),
                .init(color: .black.opacity(0.6), location: pictureShare + (1 - pictureShare) * 0.35),
                .init(color: .clear, location: 1),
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
    private static let spacing: CGFloat = 3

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
                        // The cut line fades out ahead of MORE: the words themselves go clear, with no
                        // backing of their own, so over the cover's blurred foot no box shows.
                        .mask { cutFade }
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

    /// MORE at the end of the cut second line.
    private var inlineMore: some View {
        toggle(NextBookmarkPage.moreLabel, accessibility: "Show the full description", alignment: .bottomTrailing)
    }

    /// Opaque, except when cut short: then the second line fades to clear ahead of MORE.
    @ViewBuilder private var cutFade: some View {
        if isCut {
            VStack(spacing: 0) {
                Color.black
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 44)
                    Color.clear.frame(width: 56)
                }
                .frame(height: Self.size * 1.3 + Self.spacing)
            }
        } else {
            Color.black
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
