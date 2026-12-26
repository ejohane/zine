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
    @Environment(\.nextOpenOrigin) private var origin
    /// The signed-in app's reader, which stays open while the app is away (`NextReaderPresenter`).
    @Environment(\.openNextReader) private var openReader
    /// The article open in the full-screen reader, where there is no app reader (fixtures).
    @State private var readingItem: NextItem?
    /// Where the article opens instead once the reader closes, when it had no reader version.
    @State private var webFallback: URL?
    /// Finding the episode in the podcast app picked in Settings, a second at most.
    @State private var openingInPodcastApp = false

    var body: some View {
        let artwork = NextBookmarkView.artworkURL(of: item)
        // A book stands whole over the page; anything else bleeds in from its edges.
        let bleeds = artwork != nil && page.kind != .book
        VStack(alignment: .center, spacing: 0) {
            if page.kind == .book {
                NextBookHeroCover(
                    title: page.title, author: page.creator, url: artwork, palette: palette, metrics: metrics,
                    topInset: topInset)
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
                // Above the words that follow, so the Complete button's sparks fly over them.
                Group {
                    if page.kind == .book { bookActions } else { actions }
                }
                .zIndex(1)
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
            .padding(.top, bleeds
                ? -(metrics.artworkOverlap + NextBookmarkBleedArtwork.foot(for: metrics.artworkSize(kind: page.kind)))
                : 0)
        }
        .frame(maxWidth: .infinity)
        .fullScreenCover(item: $readingItem, onDismiss: {
            guard let url = webFallback else { return }
            webFallback = nil
            InAppBrowser.open(url, reader: true)
        }) { reading in
            NextReaderView(item: reading, page: store) { url in
                webFallback = url
            }
        }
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
            if let byline = item.content.byline {
                bylineLine(byline)
            } else if let creator = page.creator {
                creatorLine(creator)
            }
            if page.kind == .book {
                Text(NextBookText.facts(item, state: store.readingState, source: page.source).joined(separator: " · "))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !page.meta.isEmpty || page.left != nil {
                metaLine
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Who it is shown as being by, drawn as the creator is: a person on their own site, with their
    /// People picture, opens their page; the site they wrote it for has no page to open.
    @ViewBuilder private func bylineLine(_ byline: NextByline) -> some View {
        let label = creatorLabel(byline.name, imageURL: byline.imageUrl, isIcon: byline.kind == "site")
        if let client, let id = byline.personId {
            NavigationLink {
                NextPersonView(id: id, name: byline.name, client: client, cache: store.itemCache)
                    .zinePushedDestinationChrome()
            } label: {
                label
            }
            .buttonStyle(.nextBookmark)
            .accessibilityHint("Opens \(byline.name)'s page")
            .accessibilityIdentifier("next-bookmark-byline")
        } else {
            label.accessibilityIdentifier("next-bookmark-byline")
        }
    }

    /// The creator's name under the title, regular weight, with their picture to its left when
    /// there is one; the pair is centred under the title. It opens the creator page.
    @ViewBuilder private func creatorLine(_ creator: String) -> some View {
        if page.authors.contains(where: { page.knownPerson(named: $0) != nil }) {
            authorsLine
        } else if let name = item.creatorName {
            NextCreatorLink(name: name, imageURL: item.content.creatorImageUrl, client: client) {
                creatorLabel(creator, imageURL: item.content.creatorImageUrl)
            }
            .accessibilityIdentifier("next-bookmark-creator")
        } else {
            creatorLabel(creator, imageURL: item.content.creatorImageUrl)
        }
    }

    /// Several authors: each name opens that person's page. On one line when they fit, else one
    /// under the other.
    private var authorsLine: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(Array(page.authors.enumerated()), id: \.offset) { index, name in
                    authorName(name, separator: index < page.authors.count - 1 ? ", " : "")
                }
            }
            VStack(spacing: 4) {
                ForEach(Array(page.authors.enumerated()), id: \.offset) { _, name in
                    authorName(name, separator: "")
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func authorName(_ name: String, separator: String) -> some View {
        let label = Text(name + separator)
            .font(.system(size: NextBookmarkTitleScale.creatorSize, weight: .regular))
            .foregroundStyle(palette.ink)
            .lineLimit(1)
        if let client, let person = page.knownPerson(named: name) {
            NavigationLink {
                NextPersonView(id: person.id, name: person.name, client: client, cache: store.itemCache)
                    .zinePushedDestinationChrome()
            } label: {
                label
            }
            .buttonStyle(.nextBookmark)
            .accessibilityLabel(name)
            .accessibilityHint("Opens \(name)'s page")
            .accessibilityIdentifier("next-bookmark-author")
        } else {
            label
        }
    }

    private func creatorLabel(_ creator: String, imageURL: String?, isIcon: Bool = false) -> some View {
        HStack(spacing: 8) {
            if let avatar = NextBookmarkView.https(imageURL) {
                NextBookmarkAvatar(
                    url: avatar, size: NextBookmarkTitleScale.creatorAvatarSize, palette: palette,
                    perfName: "bookmark.hero.avatar", isIcon: isIcon)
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

    /// A book's three states, then the apps it opens in, each its mark on a round button (Erik,
    /// 24 Dec 2026): the Kindle app for a Kindle edition, Spotify for an audiobook. Under them, as
    /// quiet words, the shop it came from, which is also where a book not bought yet is found.
    private var bookActions: some View {
        let kindle = NextKindle.url(link: item.content.url)
        let audiobook = store.books.audiobook
        return VStack(spacing: 12) {
            NextReadingControl(state: store.readingState, startedBefore: item.progress.startedAt != nil, palette: palette) {
                store.tapReading($0)
            }
            if let url = URL(string: item.content.url) {
                if kindle != nil || audiobook != nil {
                    HStack(spacing: 12) {
                        if let kindle {
                            bookApp { openKindle(kindle, otherwise: url) } mark: { NextKindleMark() }
                                .accessibilityLabel("Open in Kindle")
                                .accessibilityIdentifier("next-bookmark-open-kindle")
                        }
                        if let audiobook {
                            bookApp {
                                recordOpen(item, origin.to(.platform))
                                openURL(audiobook)
                            } mark: {
                                ProviderLogoView(logo: .asset("SpotifyLogo")).frame(width: 21, height: 21)
                            }
                            .accessibilityLabel("Listen on Spotify")
                            .accessibilityIdentifier("next-bookmark-open-audiobook")
                        }
                    }
                }
                HStack(spacing: 4) {
                    if kindle == nil, let search = NextKindle.search(title: page.title, author: page.creator) {
                        bookLink("Find on Kindle", color: palette.ink) {
                            recordOpen(item, origin.to(.safari))
                            openURL(search)
                        }
                        .accessibilityIdentifier("next-bookmark-find-kindle")
                    }
                    bookLink(page.actionLabel, color: palette.muted) {
                        recordOpen(item, origin.toLink(platform: item.content.platform))
                        openURL(url)
                    }
                    .accessibilityIdentifier("next-bookmark-open")
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func bookApp(action: @escaping () -> Void, @ViewBuilder mark: () -> some View) -> some View {
        Button(action: action) {
            mark()
                .foregroundStyle(palette.ink)
                .frame(width: 48, height: 48)
                .background(palette.bubble, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.nextBookmark)
    }

    private func bookLink(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
    }

    /// The Kindle app, or the shop's page on a phone without it. Opening a book there is reading it,
    /// so one that was waiting moves to Reading.
    private func openKindle(_ kindle: URL, otherwise shop: URL) {
        UIApplication.shared.open(kindle) { opened in
            recordOpen(item, opened ? origin.to(.platform) : origin.toLink(platform: item.content.platform))
            if opened { store.openedToRead() } else { openURL(shop) }
        }
    }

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
                if page.kind == .article, item.content.platform == nil || item.content.platform == "web" {
                    recordOpen(item, origin.to(.reader))
                    // Zine's own reader; it hands back to Safari's Reader when it has no version.
                    if let openReader {
                        openReader(NextReading(item: item, page: store))
                    } else {
                        readingItem = item
                    }
                } else if page.kind == .article {
                    recordOpen(item, origin.to(.safari))
                    InAppBrowser.open(url, reader: true)
                } else if let player = NextPodcastApp.chosen(),
                          NextPodcastApp.shouldRedirect(
                            url: url, type: item.content.type, platform: item.content.platform),
                          let title = item.content.title {
                    // A followed show's episode, for someone who picked a podcast app in Settings.
                    recordOpen(item, origin.toLink(platform: item.content.platform))
                    openingInPodcastApp = true
                    Task {
                        let target = await NextPodcastApp.destination(
                            for: player, title: title, show: item.content.creator?.name,
                            durationSeconds: item.content.durationSeconds)
                        openingInPodcastApp = false
                        openURL(target ?? url)
                    }
                } else {
                    recordOpen(item, origin.toLink(platform: item.content.platform))
                    openURL(url)
                }
            } label: {
                HStack(spacing: 9) {
                    sourceMark
                    Text(NextBookmarkPage.openTitle)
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
            .disabled(openingInPodcastApp)
            .opacity(openingInPodcastApp ? 0.6 : 1)
            .layoutPriority(1)
            .accessibilityLabel(page.actionLabel)
            .accessibilityIdentifier("next-bookmark-open")

            NextFinishButton(finished: finished, palette: palette) {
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
