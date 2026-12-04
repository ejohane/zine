import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// Whether the Home tab shows Home on the new API. A preview switch in Settings while the new
/// Home replaces the old one.
enum NextHomePreference {
    static let key = "zine.nextHome.enabled"
}

/// Home on the new API ("Spotlight", after `apps/next-web`): blocks of one big card beside three
/// rows, sides swapping from block to block, with the inbox as a sideways rail after the first.
/// Read-only for now: a card opens the original.
struct NextHomeView: View {
    @State private var store: NextHomeStore
    @Environment(\.openURL) private var openURL
    /// Opens a card on the new bookmark page, with the card it came from; without it a card opens
    /// the original.
    private let openBookmark: ((NextCardItem, NextCardSourceID) -> Void)?
    /// The namespace the bookmark page zooms in, so each card is a zoom source.
    private let transition: Namespace.ID?

    init(
        client: NextAPIClient, transition: Namespace.ID? = nil,
        openBookmark: ((NextCardItem, NextCardSourceID) -> Void)? = nil
    ) {
        _store = State(initialValue: NextHomeStore(client: client))
        self.transition = transition
        self.openBookmark = openBookmark
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = NextHomeLayout(pageWidth: proxy.size.width, fold: Self.verticalFold(proxy))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    tabs(layout)
                    page(layout)
                }
                .padding(.horizontal, layout.margin)
                .padding(.top, 8)
                .padding(.bottom, 44)
            }
            .scrollIndicators(.hidden)
            .refreshable { await store.load() }
        }
        .background(Ember.canvas)
        .task {
            if store.phase == .idle { await store.load() }
        }
        .sensoryFeedback(.selection, trigger: store.filter)
    }

    /// A fold running top to bottom, in this view's coordinates.
    private static func verticalFold(_ proxy: GeometryProxy) -> ClosedRange<CGFloat>? {
        NextHomeLayout.verticalFold(division: proxy.zineDivision)
    }

    private func open(_ item: NextCardItem, from source: NextCardSourceID) {
        if let openBookmark {
            openBookmark(item, source)
        } else {
            openURL(item.url)
        }
    }

    // MARK: Filters

    private func tabs(_ layout: NextHomeLayout) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(NextContentFilter.allCases, id: \.self) { filter in
                    tab(filter)
                }
            }
            .padding(.horizontal, layout.margin)
            .frame(minWidth: layout.pageWidth)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -layout.margin)
        .padding(.bottom, layout.tabsBottom)
    }

    private func tab(_ filter: NextContentFilter) -> some View {
        let selected = store.filter == filter
        return Button {
            Task { await store.select(filter) }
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
            .frame(height: 48)
            .foregroundStyle(selected ? Ember.canvas : Ember.ink)
            .background(selected ? Ember.ink : Ember.bubble,
                        in: .rect(cornerRadius: ZineNextTokens.Radius.bubble))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Page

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
            scale: block.heroScale, width: block.heroWidth, transition: transition, open: open)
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
                             transition: transition, open: open)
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
                                     width: NextCardDesign.tileWidth * scale, transition: transition, open: open)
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
