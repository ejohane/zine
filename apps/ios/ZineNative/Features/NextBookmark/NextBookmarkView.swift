import ClerkKit
import SwiftUI

/// The bookmark page on the new API, laid out like an Apple Music album or Apple Podcasts show
/// page: a hero (artwork bleeding in from the edges and colouring the page, a big centred title
/// and the creator, one row of buttons, a two-line description) beside a list that depends on the
/// kind (chapters or more from the channel, a show's episodes, an article's opening, a post and
/// its links), then a darker full-width band (people, cards, links, glance, topics, About,
/// Information, your notes). Two columns on the opened Duo; a phone or the closed Duo stacks them
/// in that order. The words and order come from `NextBookmarkPage`.
struct NextBookmarkView: View {
    @State private var store: NextBookmarkStore
    private let client: NextAPIClient
    /// Where the page was opened from; opens on it carry it.
    private let origin: NextOpenContext?

    @AppStorage(NextBookmarkPreference.key) private var pageEnabled = false
    @AppStorage(NextBookmarkPreference.pageColourKey) private var colourEnabled = NextBookmarkPreference.pageColourDefault
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Environment(\.recordNextOpen) private var recordOpen
    @Environment(\.nextOpenOrigin) private var inheritedOrigin

    @State private var tint: NextPageTint.Color?
    @State private var thread: (id: String, posts: [NextPost])?
    @State private var expanded = NextBookmarkExpanded()
    /// When the page first appeared, so a colour that arrives while it is still zooming in is
    /// eased in quickly rather than over a slow fade.
    @State private var appearedAt: Date?
    /// Whether the list beside the hero and the band below are drawn. False for the push frame,
    /// so it lays out only the hero and the placeholder rows; set a frame later, so the rest of a
    /// page already known (a reopen, kept siblings) is not built in the same frame as the hero.
    @State private var drawsRest = false
    /// The Zine link for this item (`myzine.app/s/…`), once made, in the share sheet.
    @State private var shareItem: NextZineShareItem?
    @State private var isMakingShareLink = false
    /// Whether the artwork has scrolled out from under the bars: only then does the system's
    /// soft scroll edge come back, so words never run bare under the clock and the buttons.
    @State private var pastArtwork = false
#if DEBUG
    /// `-next-bookmark-scroll <points>`: where the page scrolls to once open, for screenshots.
    @State private var debugPosition = ScrollPosition()
#endif

    /// `item` shows at once; `isPreview` marks it as only what a Home card knew (see
    /// `NextItem(preview:)`). `cache` keeps items and lists between visits, so a page opened again
    /// shows at once; the page colour, when known for the creator's picture, shows at the first
    /// frame without fading in.
    init(
        itemID: String, item: NextItem? = nil, isPreview: Bool = false, client: NextAPIClient, cache: NextItemCache? = nil,
        origin: NextOpenContext? = nil
    ) {
        self.client = client
        self.origin = origin
        let store = NextBookmarkStore(itemID: itemID, item: item, isPreview: isPreview, client: client, cache: cache)
        _store = State(initialValue: store)
        _tint = State(initialValue: Self.tintSource(of: store.item).flatMap(NextBookmarkTintReader.cached))
        _thread = State(initialValue: NextBookmarkThreadCache.posts(for: itemID).map { (itemID, $0) })
    }

    /// The picture the hero bleeds in: the item's own artwork, or for a post without a picture
    /// its author's avatar (which the API serves at 400 px).
    static func artworkURL(of item: NextItem?) -> URL? {
        guard let content = item?.content else { return nil }
        if let thumbnail = https(content.thumbnail) { return thumbnail }
        return NextBookmarkText.kindOf(content.type) == .post ? https(content.creatorImageUrl) : nil
    }

    /// The page takes its colour from the creator's avatar, so every save from one creator has
    /// the same colour (Erik, 6 Dec 2026); from the artwork only when there is no avatar.
    static func tintSource(of item: NextItem?) -> URL? {
        https(item?.content.creatorImageUrl) ?? artworkURL(of: item)
    }

    /// The page colour counts only while the page itself is on; a page opened some other way
    /// (the switch turned off since) keeps the app's colours.
    private var colourOn: Bool {
        NextBookmarkPreference.usesPageColour(pageEnabled: pageEnabled, colourEnabled: colourEnabled)
    }

    private var palette: NextBookmarkPalette {
        NextBookmarkPalette(mode: .resolve(colourOn: colourOn, tint: tint))
    }

    private var tintSource: URL? {
        colourOn ? Self.tintSource(of: store.item) : nil
    }

    private var threadKey: String? {
        guard let item = store.item, NextBookmarkText.kindOf(item.content.type) == .post, item.hasThread
        else { return nil }
        return item.id
    }

    var body: some View {
        let palette = palette
        GeometryReader { proxy in
            ScrollView {
                page(
                    width: proxy.size.width, height: proxy.size.height + proxy.safeAreaInsets.top,
                    insets: proxy.safeAreaInsets, palette: palette)
            }
            .scrollIndicators(.hidden)
            // The artwork draws on past the page's sides, under the system's controls.
            .scrollClipDisabled()
#if DEBUG
            .scrollPosition($debugPosition)
            .task {
                guard let points = NextHomeDebugDriver.argument("-next-bookmark-scroll").flatMap(Double.init) else { return }
                try? await Task.sleep(for: .seconds(2.5))
                debugPosition.scrollTo(y: points)
            }
#endif
            .refreshable { await store.load() }
            // The artwork runs up under the status and navigation bars.
            .ignoresSafeArea(.container, edges: .top)
            .modifier(NextBookmarkTopEdgeEffect(hidden: !pastArtwork))
            .onScrollGeometryChange(for: Bool.self) { geometry in
                // As soon as the page moves: the list beside the hero on the opened Duo, and a tall
                // square cover's title, reach the bars long before the picture has gone.
                geometry.contentOffset.y + geometry.contentInsets.top > 8
            } action: { _, past in
                pastArtwork = past
            }
        }
        .background(palette.canvas.ignoresSafeArea())
        .modifier(NextBookmarkBarBackground())
        .foregroundStyle(palette.ink)
        .environment(\.colorScheme, palette.isTinted ? .dark : systemScheme)
        .toolbarColorScheme(palette.isTinted ? .dark : nil, for: .navigationBar)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        // After `.toolbar`, so the bar items get it too: toolbar content takes its environment
        // from where `.toolbar` is applied, and a tint set inside it would leave Share and More
        // in the tab's orange `.tint(ZineTheme.brandAccent)`.
        .tint(palette.ink)
        .sheet(item: $shareItem) { item in
            NextZineActivityView(item: item)
                .presentationDetents([.medium, .large])
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("next-bookmark-page")
        .nextScreen("bookmark")
        .environment(\.nextOpenOrigin, origin ?? inheritedOrigin)
        .task {
            await store.load()
            store.prefetchSiblings()
            NextPerf.complete("bookmark.open.full", part: "load")
            // Nothing to colour the page from: the colour is as done as it gets.
            if tintSource == nil { NextPerf.complete("bookmark.open.full", part: "tint") }
            await store.loadBooks()
        }
        .onAppear {
            if appearedAt == nil { appearedAt = Date() }
            NextPerf.enterScreen("bookmark")
            NextPerf.endAfterFrame("bookmark.open.shell")
        }
        .onDisappear { NextPerf.endAfterFrame("back.transition") }
        .task(id: tintSource) { await loadTint(tintSource) }
        // Again on every return, so a follow changed on the blog's own page shows here.
        .task(id: store.followableSite) { await store.loadSiteFollow() }
        .task(id: threadKey) { await loadThread(threadKey) }
        .onChange(of: store.itemID) { expanded = NextBookmarkExpanded() }
#if DEBUG
        // `-next-perf-drive`: the toggles, as their buttons flip them.
        .onReceive(NotificationCenter.default.publisher(for: NextHomeDebugDriver.toggleNotification)) { note in
            ActionRowHaptics.play(style: .heavy)
            if note.object as? String == "finished" {
                store.setFinished(!store.isFinished)
            } else {
                store.setBookmarked(!store.isBookmarked)
            }
        }
#endif
    }

    @ViewBuilder private func page(
        width: CGFloat, height: CGFloat, insets: EdgeInsets, palette: NextBookmarkPalette
    ) -> some View {
        let metrics = NextBookmarkMetrics(
            width: width, topInset: insets.top, bleedLeading: insets.leading, bleedTrailing: insets.trailing,
            height: height)
        switch store.phase {
        case .gone:
            message("This save is no longer in your Zine.", palette: palette, metrics: metrics)
        case let .failed(text) where store.item == nil:
            message(text, palette: palette, metrics: metrics, retry: true)
        default:
            if let item = store.item, let layout = store.layout {
                content(item, layout: layout, metrics: metrics, palette: palette)
                    .onAppear {
                        NextPerf.endAfterFrame("bookmark.open.first")
                        drawRestAfterThisFrame()
                    }
            } else {
                message("Opening this save…", palette: palette, metrics: metrics)
            }
        }
    }

    /// The hero draws from the first frame (from the card's preview when that is all there is).
    /// Until the whole item has arrived, and for the push frame even when it is known, the list
    /// beside it holds placeholder rows of about its size and the band waits, so chapters or
    /// "More from", then the band (links and notes among it), arrive in one step, below the hero,
    /// instead of pushing each other about.
    private func content(
        _ item: NextItem, layout: NextBookmarkLayout, metrics: NextBookmarkMetrics, palette: NextBookmarkPalette
    ) -> some View {
        let page = layout.page
        let posts = posts(for: item, kind: page.kind)
        let hero = NextBookmarkHero(
            item: item, page: page, store: store, palette: palette, metrics: metrics, topInset: metrics.topInset,
            expanded: $expanded, client: client)
        let detailed = store.hasDetail && drawsRest
        let side = Group {
            if detailed {
                NextBookmarkSide(
                    item: item, layout: layout, posts: posts, store: store, client: client,
                    palette: palette, metrics: metrics, expanded: $expanded)
                    .transition(.opacity)
            } else if store.hasDetail && page.sideSections.isEmpty {
                // Known to have nothing beside the hero: no placeholder for the frame it waits.
                EmptyView()
            } else {
                NextBookmarkPlaceholderRows(palette: palette, metrics: metrics)
                    .transition(.opacity)
            }
        }
        return VStack(alignment: .leading, spacing: 0) {
            Group {
                // The hero sets its own margins, so its artwork can reach the page's edges.
                if metrics.twoColumns {
                    HStack(alignment: .top, spacing: 0) {
                        hero.frame(width: metrics.heroWidth, alignment: .top)
                        side
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(.leading, metrics.columnGap / 2)
                            .padding(.trailing, metrics.trailing)
                            .padding(.top, metrics.topInset + 12)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 40) {
                        hero
                        side
                            .padding(.leading, metrics.leading)
                            .padding(.trailing, metrics.trailing)
                    }
                }
            }
            .padding(.bottom, 44)

            if detailed {
                NextBookmarkBand(
                    item: item, layout: layout, store: store, client: client,
                    palette: palette, metrics: metrics, expanded: $expanded)
                    .padding(.top, metrics.twoColumns ? 48 : 36)
                    .padding(.bottom, 72)
                    .background(palette.band)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: store.books)
        // Fades when the item arrives; the frame-later swap of a known page is not animated.
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: store.hasDetail)
    }

    /// Lets the push frame commit with the hero alone, then draws the rest on the next turn of
    /// the main run loop, behind the placeholders that already hold its place.
    private func drawRestAfterThisFrame() {
        guard !drawsRest else { return }
        DispatchQueue.main.async { drawsRest = true }
    }

    // MARK: Toolbar

    /// Share and a "more" menu as ordinary trailing bar items, so the system places them (on an
    /// opened Duo it moves them to the right edge). The system back button stays. Both are in the
    /// page's ink (`.tint` after `.toolbar` in `body`), as the back button, never the app's orange.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if let item = store.item, let url = URL(string: item.content.url) {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    share(item, original: url)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .disabled(isMakingShareLink)
                .accessibilityIdentifier("next-bookmark-share")
                Menu {
                    ShareLink(item: url) {
                        Label("Share original link", systemImage: "link")
                    }
                    .accessibilityIdentifier("next-bookmark-share-original")
                    Button {
                        ActionRowHaptics.play()
                        recordOpen(item, (origin ?? inheritedOrigin).toLink(platform: item.content.platform))
                        openURL(url)
                    } label: {
                        Label("Open original", systemImage: "safari")
                    }
                    if let site = store.followableSite {
                        Button {
                            ActionRowHaptics.play()
                            Task { await store.toggleSiteFollow() }
                        } label: {
                            let following = store.siteFollow != nil
                            Label(
                                NextBookmarkPage.followSiteLabel(site, following: following),
                                systemImage: NextBookmarkPage.followSiteSymbol(following: following))
                        }
                        .accessibilityHint(store.siteFollow != nil ? "Unfollows it" : "")
                        .disabled(store.isWorking)
                        .accessibilityIdentifier("next-bookmark-follow-site")
                    }
                    if NextBookmarkPage.canArchive(status: item.status, isBookmarked: store.isBookmarked) {
                        Button {
                            ActionRowHaptics.play(style: .heavy)
                            store.setBookmarked(false)
                        } label: {
                            Label("Archive", systemImage: "archivebox")
                        }
                        .accessibilityIdentifier("next-bookmark-archive")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .accessibilityIdentifier("next-bookmark-more")
            }
        }
    }

    /// Shares a Zine link to the item (`myzine.app/s/…`), which opens it in Zine for anyone with the
    /// app and as a small page for anyone without. If the link can't be made, the original's.
    private func share(_ item: NextItem, original: URL) {
        ActionRowHaptics.play()
        isMakingShareLink = true
        Task {
            defer { isMakingShareLink = false }
            let name = NextZineText.authorName(
                first: Clerk.shared.user?.firstName, last: Clerk.shared.user?.lastName)
            if let link = try? await client.shareItem(id: item.id, authorName: name),
               let url = URL(string: link.url) {
                shareItem = NextZineShareItem(url: url, message: "")
            } else {
                shareItem = NextZineShareItem(url: original, message: "")
            }
        }
    }

    /// The conversation once it has arrived, else the post stored with the item.
    private func posts(for item: NextItem, kind: NextBookmarkKind) -> [NextPost] {
        guard kind == .post else { return [] }
        if let thread, thread.id == item.id, !thread.posts.isEmpty { return thread.posts }
        let content = item.content
        return [NextBookmarkThread.storedPost(
            id: item.id, title: content.title, description: content.description,
            creator: content.creator?.name, creatorURL: content.creator?.url, sourceURL: content.source?.url,
            creatorImageUrl: content.creatorImageUrl, thumbnail: content.thumbnail,
            publishedAt: content.publishedAt)]
    }

    private func message(
        _ text: String, palette: NextBookmarkPalette, metrics: NextBookmarkMetrics, retry: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(retry ? palette.ink : palette.muted)
            if retry {
                NextBookmarkOutlineButton(title: "Try again", palette: palette) {
                    Task { await store.load() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, metrics.leading)
        .padding(.trailing, metrics.trailing)
        .padding(.top, metrics.topInset + 22)
    }

    // MARK: Loading

    private func loadTint(_ url: URL?) async {
        guard let url else {
            tint = nil
            return
        }
        if let known = NextBookmarkTintReader.cached(url) {
            // Usually set already when the page was made, so its first frame had it.
            let atFirstFrame = tint == known
            tint = known
            NextPerf.event("bookmark.tint.applied", ms: NextPerf.elapsed(since: "bookmark.open.full") ?? -1,
                           detail: "cache=hit animated=0 first-frame=\(atFirstFrame ? 1 : 0)")
            NextPerf.complete("bookmark.open.full", part: "tint")
            return
        }
        tint = nil
        guard let value = await NextBookmarkTintReader.tint(for: url), !Task.isCancelled else {
            NextPerf.complete("bookmark.open.full", part: "tint")
            return
        }
        let early = appearedAt.map { Date().timeIntervalSince($0) < 0.35 } ?? true
        withAnimation(reduceMotion ? nil : .easeInOut(duration: early ? 0.15 : 0.4)) { tint = value }
        // Since the card was tapped; the colour then fades in (0.15 s during the push, else 0.4 s).
        NextPerf.event("bookmark.tint.applied", ms: NextPerf.elapsed(since: "bookmark.open.full") ?? -1,
                       detail: "cache=miss animated=\(reduceMotion ? 0 : 1) early=\(early ? 1 : 0)")
        NextPerf.complete("bookmark.open.full", part: "tint")
    }

    private func loadThread(_ id: String?) async {
        guard let id else { return }
        // A post without its conversation shows the stored post; a failure leaves it so.
        guard let raw = try? await client.material(itemID: id, field: "thread", as: NextRawThread.self),
              !Task.isCancelled
        else { return }
        let posts = NextBookmarkThread.threadPosts(raw)
        NextBookmarkThreadCache.keep(posts, for: id)
        guard thread?.id != id || thread?.posts != posts else { return }
        thread = (id, posts)
    }

    static func https(_ value: String?) -> URL? {
#if DEBUG
        // A copy of the API on this Mac serves people's photos itself, over plain HTTP.
        if let value, value.hasPrefix("http://localhost:") { return URL(string: value) }
#endif
        guard let value, value.hasPrefix("https://") else { return nil }
        return URL(string: value)
    }
}

/// Conversations already read this session, by item id, so a post opened again shows its thread
/// at its first frame instead of growing above the post when the read lands.
@MainActor
enum NextBookmarkThreadCache {
    private static var posts: [String: [NextPost]] = [:]
    private static var order: [String] = []

    static func posts(for id: String) -> [NextPost]? { posts[id] }

    static func keep(_ thread: [NextPost], for id: String) {
        guard !thread.isEmpty else { return }
        if posts.updateValue(thread, forKey: id) == nil { order.append(id) }
        while order.count > 40 { posts[order.removeFirst()] = nil }
    }

    static func removeAll() {
        posts = [:]
        order = []
    }
}

/// Which "show more" parts are open; reset when the page moves to another item.
struct NextBookmarkExpanded: Equatable {
    var siblings = false
    var about = false
    var links = false
}

/// Margins and columns by page size, as `bookmark-page.css`: two columns from about 588 points
/// wide when held sideways (the opened Duo in landscape); a phone, the closed Duo and the opened
/// Duo held upright are one column.
struct NextBookmarkMetrics {
    let width: CGFloat
    /// The status and navigation bars' height, which the artwork runs under.
    var topInset: CGFloat = 0
    /// The safe area beside the page (the system's controls at an iPad window's side): the
    /// artwork runs on under it, as Podcasts' does; the words keep to the page.
    var bleedLeading: CGFloat = 0
    var bleedTrailing: CGFloat = 0

    /// The page's height, with the bars: a page taller than it is wide is one column at any width.
    var height: CGFloat = 0

    /// Two columns only on a wide page held sideways (the opened Duo in landscape). Held upright
    /// the opened Duo is one column like the closed one: the cover on top, everything under it
    /// (Erik, 8 Dec 2026).
    var twoColumns: Bool { width >= 588 && (height <= 0 || width > height) }
    var isPhone: Bool { width < 588 }
    /// One column on a wide page (the opened Duo held upright) keeps its words to a centred
    /// reading width; the cover still runs edge to edge.
    static let readingWidth: CGFloat = 680
    var leading: CGFloat {
        if isPhone { return 16 }
        if twoColumns { return 24 }
        return max(24, ((width - Self.readingWidth) / 2).rounded())
    }
    var trailing: CGFloat { twoColumns && width > 760 ? 48 : leading }
    var columnGap: CGFloat { width <= 760 ? 40 : 56 }
    /// The title token, whose em tracking a post's headline keeps.
    static let titleStyle = ZineNextTokens.TypeScale.title
    /// The item's title: semibold at `NextBookmarkTitleScale.titleSize` with the system's own
    /// spacing at every width, lighter than the title token's tight bold.
    var titleWeight: Font.Weight { .semibold }
    var titleSize: CGFloat { NextBookmarkTitleScale.titleSize }
    var titleTracking: CGFloat { 0 }
    /// A long-form post's headline, inside the post's card beside the hero.
    var headlineSize: CGFloat { NextBookmarkTitleScale.headlineSize }
    var headlineTracking: CGFloat {
        NextBookmarkTitleScale.tracking(
            base: Self.titleStyle.size, baseTracking: Self.titleStyle.tracking, size: headlineSize)
    }
    /// The width of one column, for picture sizes.
    var columnWidth: CGFloat {
        let inner = max(0, width - leading - trailing)
        return twoColumns ? max(0, (inner - columnGap) / 2) : inner
    }

    /// The hero's share of an opened Duo: from the page's left edge to halfway across the gap.
    var heroWidth: CGFloat { twoColumns ? leading + columnWidth + columnGap / 2 : width }

    /// The artwork, edge to edge. On a phone it is the page's width: square for a show or a
    /// post's avatar, 16:9 for video and articles plus half the bars' height, which it runs under.
    /// On the opened Duo it fills the hero's column and spills into the gap, where it fades, at
    /// 16:9, so a wide cover is shown nearly whole rather than punched in (Erik, 6 Dec 2026).
    func artworkSize(kind: NextBookmarkKind) -> CGSize {
        let square = kind == .podcast || kind == .post
        let across = twoColumns ? heroWidth + columnGap / 2 : width
        let wide = across * 9 / 16 + (twoColumns ? 0 : topInset / 2)
        let tall = square ? across : wide
        // Drawn on past the page's sides under the system's controls; shaped by the page's width.
        let drawn = across + bleedLeading + (twoColumns ? 0 : bleedTrailing)
        // Never so tall that the title falls off a landscape screen.
        // One column on the opened Duo held upright may stand a little taller.
        let most: CGFloat = twoColumns ? 560 : (isPhone ? 520 : max(520, (height * 0.5).rounded()))
        return CGSize(width: drawn, height: min(tall, most))
    }

    /// A book's cover in the hero: one size for every book, whatever shape its picture is.
    var bookCoverWidth: CGFloat { isPhone ? 164 : 184 }

    /// How far the title rises into the artwork's faded foot.
    var artworkOverlap: CGFloat { twoColumns ? 72 : 60 }
}

/// Before iOS 26 the bar's own background is hidden so the artwork runs under it. On iOS 26 the
/// bar is already clear, and hiding its background would shrink the soft scroll edge to the
/// status bar, leaving words bare between the back and share buttons.
private struct NextBookmarkBarBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content.toolbarBackground(.hidden, for: .navigationBar)
        }
    }
}

/// The system's soft scroll edge at the top (iOS 26), hidden while the artwork runs under the bars
/// and back once the words would: no band of our own over the picture (Erik, 6 Dec 2026).
private struct NextBookmarkTopEdgeEffect: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(hidden, for: .top)
        } else {
            content
        }
    }
}
