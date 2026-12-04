import SwiftUI

/// The bookmark page on the new API, laid out like an album or show page: a hero (artwork, centred
/// title and creator, one row of buttons, a two-line description) beside a list (chapters, or more
/// from the creator, then links and small facts), then a darker full-width band (people, cards,
/// glance, topics, your notes). Two columns when there is room; a phone stacks them in that order.
/// The words and order come from `NextBookmarkPage`.
struct NextBookmarkView: View {
    @State private var store: NextBookmarkStore
    private let client: NextAPIClient

    @AppStorage(NextBookmarkPreference.key) private var pageEnabled = false
    @AppStorage(NextBookmarkPreference.pageColourKey) private var colourEnabled = false
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    @State private var tint: NextPageTint.Color?
    @State private var thread: (id: String, posts: [NextPost])?
    @State private var expanded = NextBookmarkExpanded()

    init(itemID: String, item: NextItem? = nil, client: NextAPIClient) {
        self.client = client
        _store = State(initialValue: NextBookmarkStore(itemID: itemID, item: item, client: client))
    }

    /// The page colour counts only while the page itself is on; a page opened some other way
    /// (the switch turned off since) keeps the app's colours.
    private var colourOn: Bool {
        NextBookmarkPreference.usesPageColour(pageEnabled: pageEnabled, colourEnabled: colourEnabled)
    }

    private var palette: NextBookmarkPalette {
        NextBookmarkPalette(mode: .resolve(colourOn: colourOn, tint: tint))
    }

    /// The creator's avatar, or the item's picture only when there is no avatar.
    private var tintSource: URL? {
        guard colourOn, let content = store.item?.content else { return nil }
        return Self.https(content.creatorImageUrl) ?? Self.https(content.thumbnail)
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
                page(width: proxy.size.width, palette: palette)
            }
            .scrollIndicators(.hidden)
            .refreshable { await store.load() }
        }
        .background(palette.canvas.ignoresSafeArea())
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("next-bookmark-page")
        .task {
            await store.load()
            NextPerf.complete("bookmark.open.full", part: "load")
            // Nothing to colour the page from: the colour is as done as it gets.
            if tintSource == nil { NextPerf.complete("bookmark.open.full", part: "tint") }
        }
        .onAppear {
            NextPerf.enterScreen("bookmark")
            NextPerf.endAfterFrame("bookmark.open.shell")
        }
        .onDisappear { NextPerf.endAfterFrame("back.transition") }
        .task(id: tintSource) { await loadTint(tintSource) }
        .task(id: threadKey) { await loadThread(threadKey) }
        .onChange(of: store.itemID) { expanded = NextBookmarkExpanded() }
#if DEBUG
        // `-next-perf-drive`: the toggles, as their buttons flip them.
        .onReceive(NotificationCenter.default.publisher(for: NextHomeDebugDriver.toggleNotification)) { note in
            ActionRowHaptics.play(style: .medium)
            if note.object as? String == "finished" {
                store.setFinished(!store.isFinished)
            } else {
                store.setBookmarked(!store.isBookmarked)
            }
        }
#endif
    }

    @ViewBuilder private func page(width: CGFloat, palette: NextBookmarkPalette) -> some View {
        let metrics = NextBookmarkMetrics(width: width)
        switch store.phase {
        case .gone:
            message("This save is no longer in your Zine.", palette: palette, metrics: metrics)
        case let .failed(text) where store.item == nil:
            message(text, palette: palette, metrics: metrics, retry: true)
        default:
            if let item = store.item {
                content(item, metrics: metrics, palette: palette)
                    .onAppear { NextPerf.endAfterFrame("bookmark.open.first") }
            } else {
                message("Opening this save…", palette: palette, metrics: metrics)
            }
        }
    }

    private func content(_ item: NextItem, metrics: NextBookmarkMetrics, palette: NextBookmarkPalette) -> some View {
        let start = NextPerf.isLogging ? NextPerf.now() : 0
        let siblings = NextBookmarkSiblings.orderSiblings(
            saved: store.savedSiblings, feed: store.feedSiblings, finished: store.finishedSiblings,
            currentId: item.id)
        let count = siblings.reduce(0) { $0 + $1.items.count }
        let layout = NextBookmarkPage(
            item: item, isFinished: store.isFinished, siblingsLoaded: store.siblingsLoaded, siblingCount: count)
        // `-next-perf-log`: each evaluation of the page's content, and what its layout costs.
        if NextPerf.isLogging {
            NextPerf.event("bookmark.layout", ms: NextPerf.now() - start, detail: "siblings=\(count)")
        }
        let posts = posts(for: item, kind: layout.kind)
        let hero = NextBookmarkHero(
            item: item, page: layout, posts: posts, store: store, palette: palette, metrics: metrics,
            expanded: $expanded)
        let side = NextBookmarkSide(
            item: item, page: layout, everything: siblings, store: store, client: client,
            palette: palette, metrics: metrics, expanded: $expanded)
        return VStack(alignment: .leading, spacing: 0) {
            Group {
                if metrics.twoColumns {
                    HStack(alignment: .top, spacing: metrics.columnGap) {
                        hero.frame(maxWidth: .infinity, alignment: .top)
                        side.frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 40) {
                        hero
                        side
                    }
                }
            }
            .padding(.leading, metrics.leading)
            .padding(.trailing, metrics.trailing)
            .padding(.top, 12)
            .padding(.bottom, 44)

            NextBookmarkBand(
                item: item, page: layout, everything: siblings, store: store, client: client,
                palette: palette, metrics: metrics)
                .padding(.top, metrics.twoColumns ? 48 : 36)
                .padding(.bottom, 72)
                .background(palette.band)
        }
    }

    // MARK: Toolbar

    /// Share and a "more" menu as ordinary trailing bar items, so the system places them (on an
    /// opened Duo it moves them to the right edge). The system back button stays. Both are in the
    /// page's ink (`.tint` after `.toolbar` in `body`), as the back button, never the app's orange.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if let item = store.item, let url = URL(string: item.content.url) {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("next-bookmark-share")
                Menu {
                    Button {
                        openURL(url)
                    } label: {
                        Label("Open original", systemImage: "safari")
                    }
                    if NextBookmarkPage.canArchive(status: item.status, isBookmarked: store.isBookmarked) {
                        Button {
                            ActionRowHaptics.play(style: .medium)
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
        .padding(.top, 22)
    }

    // MARK: Loading

    private func loadTint(_ url: URL?) async {
        guard let url else {
            tint = nil
            return
        }
        if let known = NextBookmarkTintReader.cached(url) {
            tint = known
            NextPerf.event("bookmark.tint.applied", ms: NextPerf.elapsed(since: "bookmark.open.full") ?? -1,
                           detail: "cache=hit animated=0")
            NextPerf.complete("bookmark.open.full", part: "tint")
            return
        }
        tint = nil
        guard let value = await NextBookmarkTintReader.tint(for: url), !Task.isCancelled else {
            NextPerf.complete("bookmark.open.full", part: "tint")
            return
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.4)) { tint = value }
        // Since the card was tapped; the colour then fades in over 0.4 s.
        NextPerf.event("bookmark.tint.applied", ms: NextPerf.elapsed(since: "bookmark.open.full") ?? -1,
                       detail: "cache=miss animated=\(reduceMotion ? 0 : 1)")
        NextPerf.complete("bookmark.open.full", part: "tint")
    }

    private func loadThread(_ id: String?) async {
        guard let id else { return }
        // A post without its conversation shows the stored post; a failure leaves it so.
        guard let raw = try? await client.material(itemID: id, field: "thread", as: NextRawThread.self),
              !Task.isCancelled
        else { return }
        thread = (id, NextBookmarkThread.threadPosts(raw))
    }

    static func https(_ value: String?) -> URL? {
        guard let value, value.hasPrefix("https://") else { return nil }
        return URL(string: value)
    }
}

/// Which "show more" parts are open; reset when the page moves to another item.
struct NextBookmarkExpanded: Equatable {
    var siblings = false
    var about = false
    var links = false
}

/// Margins and columns by page width, as `bookmark-page.css`: two columns from about 588 points.
struct NextBookmarkMetrics {
    let width: CGFloat

    var twoColumns: Bool { width >= 588 }
    var isPhone: Bool { width < 588 }
    var leading: CGFloat { isPhone ? 16 : 24 }
    var trailing: CGFloat { width <= 760 ? (isPhone ? 16 : 24) : 48 }
    var columnGap: CGFloat { width <= 760 ? 40 : 56 }
    /// The title token's weight and em tracking, at `NextBookmarkTitleScale.titleSize` (the
    /// ramp's reading size, 17pt) at every width.
    static let titleStyle = ZineNextTokens.TypeScale.title
    var titleWeight: Font.Weight { Self.titleStyle.weight }
    var titleSize: CGFloat { NextBookmarkTitleScale.titleSize }
    var titleTracking: CGFloat {
        NextBookmarkTitleScale.tracking(
            base: Self.titleStyle.size, baseTracking: Self.titleStyle.tracking, size: titleSize)
    }
    /// A post's headline is its page heading in place of a title: the title's size and tracking,
    /// so nothing on the page but the section headings is larger than a title.
    var headlineSize: CGFloat { titleSize }
    var headlineTracking: CGFloat { titleTracking }
    /// The width of one column, for picture sizes.
    var columnWidth: CGFloat {
        let inner = max(0, width - leading - trailing)
        return twoColumns ? max(0, (inner - columnGap) / 2) : inner
    }
}
