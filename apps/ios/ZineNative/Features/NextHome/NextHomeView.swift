import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// Whether the Home tab shows Home on the new API. A preview switch in Settings while the new
/// Home replaces the old one.
enum NextHomePreference {
    static let key = "zine.nextHome.enabled"
}

/// Home on the new API ("Spotlight", after `apps/next-web`): blocks of one big card beside three
/// rows, sides swapping from block to block, with the inbox as a sideways rail after the first.
/// The filter pills sit at the top with Settings beside them; under them each filter is a page of
/// its own, side by side, so a swipe moves to the next or previous filter. A page loads when it is
/// first shown and keeps its cards and scroll position while another is showing.
/// Read-only for now: a card opens the original.
struct NextHomeView: View {
    /// One store per filter, made up front and loaded lazily.
    @State private var stores: [NextContentFilter: NextHomeStore]
    /// The filter whose page is showing. It changes when a pill is tapped or a swipe settles on
    /// another page, never part-way through a drag, so the selection haptic plays once.
    @State private var selection = NextContentFilter.all
    /// The page the pager is scrolled to, as it moves.
    @State private var pagerPosition: NextContentFilter? = .all
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Opens a card on the new bookmark page, with the card it came from; without it a card opens
    /// the original.
    private let openBookmark: ((NextCardItem, NextCardSourceID) -> Void)?
    /// Opens Settings, from the round button at the end of the filter row.
    private let openSettings: (() -> Void)?
    /// The namespace the bookmark page zooms in, so each card is a zoom source.
    private let transition: Namespace.ID?

    init(
        client: NextAPIClient, transition: Namespace.ID? = nil,
        openBookmark: ((NextCardItem, NextCardSourceID) -> Void)? = nil,
        openSettings: (() -> Void)? = nil
    ) {
        _stores = State(initialValue: Dictionary(uniqueKeysWithValues: NextContentFilter.allCases.map {
            ($0, NextHomeStore(client: client, filter: $0))
        }))
        self.transition = transition
        self.openBookmark = openBookmark
        self.openSettings = openSettings
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = NextHomeLayout(pageWidth: proxy.size.width, fold: Self.verticalFold(proxy))
            VStack(spacing: 0) {
                filterRow(layout)
                    .padding(.top, NextHomeLayout.tabsTop)
                pager(layout)
            }
        }
        .background(Ember.canvas)
        .sensoryFeedback(.selection, trigger: selection)
    }

    /// A fold running top to bottom, in this view's coordinates.
    private static func verticalFold(_ proxy: GeometryProxy) -> ClosedRange<CGFloat>? {
        NextHomeLayout.verticalFold(division: proxy.zineDivision)
    }

    private var motion: Animation? { reduceMotion ? nil : .smooth }

    private func open(_ item: NextCardItem, from source: NextCardSourceID) {
        if let openBookmark {
            openBookmark(item, source)
        } else {
            openURL(item.url)
        }
    }

    // MARK: Filters

    /// The pills, scrolling sideways when they do not fit (centred when they do, as on the web),
    /// and Settings pinned after them.
    private func filterRow(_ layout: NextHomeLayout) -> some View {
        let settingsWidth = openSettings == nil ? 0 : NextHomeLayout.tabHeight + layout.margin
        return HStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: layout.tabGap) {
                        ForEach(NextContentFilter.allCases, id: \.self) { filter in
                            tab(filter).id(filter)
                        }
                    }
                    .padding(.leading, layout.margin)
                    .padding(.trailing, openSettings == nil ? layout.margin : layout.tabGap)
                    .frame(minWidth: max(0, layout.pageWidth - settingsWidth))
                }
                .scrollIndicators(.hidden)
                .onChange(of: selection) { _, filter in
                    withAnimation(motion) { reader.scrollTo(filter) }
                }
            }
            if let openSettings {
                settingsButton(openSettings)
                    .padding(.trailing, layout.margin)
            }
        }
        .frame(height: NextHomeLayout.tabHeight)
    }

    private func tab(_ filter: NextContentFilter) -> some View {
        let selected = selection == filter
        return Button {
            show(filter)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: filter.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(selected ? Ember.accent : Ember.accentText)
                    .frame(width: 20, height: 20)
                Text(filter.title)
                    .font(.system(size: 14, weight: .semibold))
            }
            .padding(.leading, 14)
            .padding(.trailing, 18)
            .frame(height: NextHomeLayout.tabHeight)
            .foregroundStyle(selected ? Ember.canvas : Ember.ink)
            .background(selected ? Ember.ink : Ember.bubble,
                        in: .rect(cornerRadius: ZineNextTokens.Radius.bubble))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func settingsButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "gearshape")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .frame(width: NextHomeLayout.tabHeight, height: NextHomeLayout.tabHeight)
                .background(Ember.bubble, in: .circle)
                .contentShape(.circle)
        }
        // Plain-looking with a light tap of feedback on press, as the bookmark page's buttons.
        .buttonStyle(.nextBookmark)
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("home-settings-button")
    }

    /// A tapped pill selects its filter at once and slides the pages to it.
    private func show(_ filter: NextContentFilter) {
        guard filter != selection else { return }
        selection = filter
        withAnimation(motion) { pagerPosition = filter }
    }

    // MARK: Pages

    /// One page per filter, side by side, one page per swipe. A swipe that starts on the inbox
    /// rail scrolls the rail; the pill row sits above the pages.
    private func pager(_ layout: NextHomeLayout) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(NextContentFilter.allCases, id: \.self) { filter in
                    if let store = stores[filter] {
                        NextHomePage(
                            store: store, layout: layout,
                            isShown: filter == selection || filter == pagerPosition,
                            transition: transition, open: open)
                            .frame(width: layout.pageWidth)
                            .id(filter)
                    }
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        .scrollPosition(id: $pagerPosition)
        .onScrollPhaseChange { _, phase in
            // A swipe has settled on a page: its filter becomes the selection.
            guard phase == .idle, let page = pagerPosition, page != selection else { return }
            selection = page
        }
        // Pages are as wide as the safe area: keep the next one from showing under a side bar (the
        // opened Duo's tab bar) while still drawing under the bars above and below.
        .mask { Rectangle().ignoresSafeArea(.container, edges: .vertical) }
    }
}

/// One filter's page of Home: its own vertical scroll, pull to refresh and paging.
private struct NextHomePage: View {
    let store: NextHomeStore
    let layout: NextHomeLayout
    /// The page is on screen or being swiped to; the first time, it loads.
    let isShown: Bool
    let transition: Namespace.ID?
    let open: (NextCardItem, NextCardSourceID) -> Void

    var body: some View {
        ScrollView {
            page(layout)
                .padding(.horizontal, layout.margin)
                .padding(.top, layout.tabsBottom)
                .padding(.bottom, 44)
        }
        .scrollIndicators(.hidden)
        .refreshable { await store.load() }
        .onChange(of: isShown, initial: true) { _, shown in
            // Not tied to the view's lifetime: swiping past a page must not cancel its first load.
            guard shown, store.phase == .idle else { return }
            Task { await store.load() }
        }
    }

    @ViewBuilder private func page(_ layout: NextHomeLayout) -> some View {
        switch store.phase {
        case .idle, .loading where store.cards.isEmpty:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 240)
        case let .failed(message):
            notice(message, action: "Try again") { Task { await store.load() } }
        default:
            if store.cards.isEmpty {
                notice(store.filter == .all ? "Nothing saved yet." : "Nothing saved here yet.")
            } else {
                spreads(layout)
            }
        }
    }

    private func spreads(_ layout: NextHomeLayout) -> some View {
        LazyVStack(alignment: .leading, spacing: layout.blockGap) {
            ForEach(Array(store.spreads.enumerated()), id: \.element.id) { index, spread in
                block(spread, layout: layout, index: index)
                if index == 0, store.showsInboxRail {
                    inboxRail(layout)
                }
            }
            more
        }
    }

    @ViewBuilder private var more: some View {
        if let error = store.loadMoreError {
            notice(error, action: "Try again") { Task { await store.loadMore() } }
        } else if store.nextCursor != nil {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 56)
                .onAppear { Task { await store.loadMore() } }
        }
    }

    @ViewBuilder private func block(_ spread: NextSpread, layout: NextHomeLayout, index: Int) -> some View {
        let block = layout.block(index)
        let hero = NextCardView(
            item: spread.hero,
            size: .large(stage: layout.heroStage(block, rowCount: spread.rows.count)),
            scale: block.heroScale, width: block.heroWidth, transition: transition, page: store.filter,
            open: open)
        if spread.rows.isEmpty {
            hero
        } else if block.twoColumns {
            HStack(alignment: .top, spacing: block.gap) {
                if block.heroOnRight {
                    rows(spread.rows, block: block, layout: layout)
                    hero
                } else {
                    hero
                    rows(spread.rows, block: block, layout: layout)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: block.gap) {
                hero
                rows(spread.rows, block: block, layout: layout)
            }
        }
    }

    /// The short list beside the big card, with a rule between rows.
    private func rows(_ items: [NextCardItem], block: NextHomeLayout.Block, layout: NextHomeLayout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(Ember.line)
                        .frame(height: 1)
                        .padding(.bottom, layout.rowTop)
                }
                NextCardView(item: item, size: .row, scale: block.rowScale, width: block.rowsWidth,
                             transition: transition, page: store.filter, open: open)
                    .padding(.bottom, index < items.count - 1 ? layout.rowBottom : 0)
            }
        }
        .frame(width: block.rowsWidth, alignment: .topLeading)
    }

    /// What waits in the inbox, sideways, running off the right edge of the page.
    private func inboxRail(_ layout: NextHomeLayout) -> some View {
        let scale = layout.tileScale
        return VStack(alignment: .leading, spacing: 20) {
            Text("Inbox")
                .font(.system(size: layout.pageWidth <= 520 ? 22 : 26, weight: .bold))
                .tracking(-0.04 * 26)
                .foregroundStyle(Ember.ink)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 20 * scale) {
                    ForEach(store.inboxCards) { item in
                        NextCardView(item: item, size: .tile, scale: scale,
                                     width: NextCardDesign.tileWidth * scale, transition: transition,
                                     page: store.filter, open: open)
                    }
                }
                .scrollTargetLayout()
                .padding(.trailing, layout.margin)
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .padding(.trailing, -layout.margin)
        }
    }

    private func notice(_ message: String, action: String? = nil, perform: @escaping () -> Void = {}) -> some View {
        VStack(spacing: 14) {
            Text(message)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ember.muted)
                .multilineTextAlignment(.center)
            if let action {
                Button(action, action: perform)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .padding(.horizontal, 18)
                    .frame(height: 44)
                    .background(Ember.bubble, in: .capsule)
                    .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }
}

private extension NextContentFilter {
    var title: String {
        switch self {
        case .all: "All"
        case .articles: "Articles"
        case .videos: "Videos"
        case .podcasts: "Podcasts"
        case .posts: "Posts"
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .articles: "doc.text"
        case .videos: "play"
        case .podcasts: "headphones"
        case .posts: "text.bubble"
        }
    }
}
