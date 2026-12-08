import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// The Library tab on the new API (docs/design/creator-library/SPEC.md, "Library page"), shown
/// when the Next preference (`NextHomePreference`) is on. It is the root of the Library tab's own
/// `NavigationStack`; everything it opens is pushed there.
///
/// Home's neutral canvas with Home's floating glass filter pills (and a glass search circle at
/// their end), no bar behind them, the page scrolling up under them. The filter applies to every
/// section. On a phone or the closed Duo one column: title, shelves, Recently saved, Creators,
/// Collections, Tags. From about 588 points (the opened Duo, an iPad upright) shelves and
/// Collections on the left beside Recently saved on the right, the fold between them, then
/// Creators, Continue and Tags full width below.
struct NextLibraryView: View {
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var stores: NextLibraryStores
    @State private var filter: NextContentFilter = .all
    @State private var haptic = NextHomeSelectionHaptic()
    @State private var isVisible = false
    @State private var showsSearch = false
    @State private var openShelf: NextLibraryShelf?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
#if DEBUG
    /// `-next-library-scroll <points>`: where the page scrolls to once loaded, for screenshots.
    @State private var debugPosition = ScrollPosition()
    @State private var debugSearch = ""
#endif

    init(client: NextAPIClient, cache: NextItemCache? = nil) {
        self.client = client
        self.cache = cache
        _stores = State(initialValue: NextLibraryStores(client: client))
    }

    private var store: NextLibraryStore { stores[filter] }

    var body: some View {
        GeometryReader { proxy in
            let fold = NextHomeLayout.verticalFold(division: proxy.zineDivision)
            let layout = NextHomeLayout(pageWidth: proxy.size.width, fold: fold)
            let columns = NextLibraryColumns(width: proxy.size.width, fold: fold)
            ScrollView {
                NextLibraryPageContent(
                    store: store, columns: columns, filter: filter, client: client, cache: cache,
                    open: { openShelf = $0 })
                    .padding(.top, layout.tabsBottom - 8)
                    .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .refreshable { await store.load() }
#if DEBUG
            .scrollPosition($debugPosition)
#endif
            .modifier(NextHomeNoTopEdgeEffect())
            .safeAreaInset(edge: .top, spacing: 0) {
                NextLibraryFilterRow(filter: filter, layout: layout, motion: motion, select: select) {
                    showsSearch = true
                }
                .padding(.top, NextHomeLayout.tabsTop(safeAreaTop: proxy.safeAreaInsets.top))
                .background { NextHomeTopFade() }
            }
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationDestination(isPresented: $showsSearch) {
            NextLibrarySearchView(filter: filter, client: client, cache: cache, initialText: searchText)
        }
        .navigationDestination(item: $openShelf) { shelf in
            shelfPage(shelf)
        }
        .onAppear {
            haptic.prepare()
            stores.observeChanges()
            isVisible = true
            if store.needsRefresh(maxAge: 300), store.fetchedAt != nil { Task { await store.load() } }
        }
        .onDisappear { isVisible = false }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, isVisible, store.needsRefresh(maxAge: 300) { Task { await store.load() } }
        }
        .onChange(of: store.isStale) { _, stale in
            if stale, isVisible { Task { await store.load() } }
        }
        .task(id: filter) {
            if store.needsRefresh() { await store.load() }
        }
#if DEBUG
        .task { await debugDrive() }
#endif
    }

    private var motion: Animation? { reduceMotion ? nil : .smooth }

    private func select(_ next: NextContentFilter) {
        guard next != filter else { return }
        haptic.play()
        filter = next
    }

    @ViewBuilder
    private func shelfPage(_ shelf: NextLibraryShelf) -> some View {
        switch shelf {
        case .creators: NextLibraryCreatorsView(filter: filter, client: client)
        case .tags: NextLibraryTagsView(filter: filter, client: client, cache: cache)
        default:
            NextLibraryListView(title: shelf.title, source: .shelf(shelf), filter: filter, client: client, cache: cache)
        }
    }

    private var searchText: String {
#if DEBUG
        debugSearch
#else
        ""
#endif
    }

#if DEBUG
    /// Screenshot arguments: `-next-library-filter <filter>`, `-next-library-scroll <points>`,
    /// `-next-library-open <shelf>` (inProgress, saved, finished, archived, creators, tags) and
    /// `-next-library-search <text>`.
    private func debugDrive() async {
        let argument = ScreenshotNextLibraryShell.argument
        if let name = argument("-next-library-filter"), let chosen = NextContentFilter(rawValue: name) {
            filter = chosen
        }
        if let points = argument("-next-library-scroll").flatMap(Double.init) {
            try? await Task.sleep(for: .seconds(2))
            debugPosition.scrollTo(y: points)
        }
        if let name = argument("-next-library-open"), let shelf = NextLibraryShelf(rawValue: name) {
            try? await Task.sleep(for: .seconds(0.8))
            openShelf = shelf
        }
        if let text = argument("-next-library-search") {
            try? await Task.sleep(for: .seconds(0.8))
            debugSearch = text
            showsSearch = true
        }
    }
#endif
}

// MARK: Filters

/// Home's filter pills (All, Videos, Podcasts, Articles, Posts) as floating glass, scrolling
/// sideways when they do not fit, with the search circle pinned after them.
private struct NextLibraryFilterRow: View {
    let filter: NextContentFilter
    let layout: NextHomeLayout
    let motion: Animation?
    let select: (NextContentFilter) -> Void
    let search: () -> Void

    var body: some View {
        let searchWidth = NextHomeLayout.tabHeight + layout.margin
        HStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    NextHomeGlassGroup(spacing: layout.tabGap) {
                        HStack(spacing: layout.tabGap) {
                            ForEach(NextContentFilter.allCases, id: \.self) { item in
                                NextFilterPill(filter: item, selected: item == filter, layout: layout) { select(item) }
                                    .id(item)
                                    .accessibilityIdentifier("library-filter-\(item.rawValue)")
                            }
                        }
                    }
                    .padding(.leading, layout.margin)
                    .padding(.trailing, layout.tabGap)
                    .frame(minWidth: max(0, layout.pageWidth - searchWidth), alignment: .leading)
                }
                .scrollClipDisabled()
                .clipShape(NextHomeSidesOnly())
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onChange(of: filter) { _, filter in
                    withAnimation(motion) { reader.scrollTo(filter, anchor: .center) }
                }
            }
            NextGlassCircleButton(symbol: "magnifyingglass", label: "Search your library", action: search)
                .padding(.trailing, layout.margin)
                .accessibilityIdentifier("library-search-button")
        }
        .frame(height: NextHomeLayout.tabHeight)
    }
}

// MARK: The page

/// The page under the pills. Reads only its store, so a change in one section redraws this page.
private struct NextLibraryPageContent: View {
    let store: NextLibraryStore
    let columns: NextLibraryColumns
    let filter: NextContentFilter
    let client: NextAPIClient
    let cache: NextItemCache?
    let open: (NextLibraryShelf) -> Void

    private var sectionGap: CGFloat { columns.twoColumns ? 48 : 40 }

    var body: some View {
        VStack(alignment: .leading, spacing: sectionGap) {
            if columns.twoColumns {
                HStack(alignment: .top, spacing: columns.columnGap) {
                    VStack(alignment: .leading, spacing: sectionGap) {
                        VStack(alignment: .leading, spacing: 14) {
                            title
                            shelves
                        }
                        collectionsGrid(width: columns.leftWidth)
                    }
                    .frame(width: columns.leftWidth, alignment: .topLeading)
                    recent(metrics: NextLibraryMetrics(width: columns.width))
                        .padding(.top, 10)
                        .frame(width: columns.rightWidth, alignment: .topLeading)
                }
                .padding(.horizontal, columns.margin)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    title
                    shelves
                }
                .padding(.horizontal, columns.margin)
                recent(metrics: NextLibraryMetrics(width: columns.width))
                    .padding(.horizontal, columns.margin)
            }
            if let failure = failure {
                failureNote(failure).padding(.horizontal, columns.margin)
            }
            creatorsRail
            if columns.twoColumns {
                continueRail
            } else {
                collectionsRail
            }
            tagsSection.padding(.horizontal, columns.margin)
        }
        .animation(.easeOut(duration: 0.2), value: store.phase)
    }

    private var failure: String? {
        if case let .failed(message) = store.phase { return message }
        return nil
    }

    private var title: some View {
        Text("Library")
            .font(NextLibraryStyle.pageTitle)
            .foregroundStyle(Ember.ink)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Shelves

    private var shelves: some View {
        VStack(spacing: 0) {
            ForEach(NextLibraryShelf.allCases, id: \.self) { shelf in
                Button {
                    open(shelf)
                } label: {
                    NextLibraryShelfRow(shelf: shelf, count: store.countLabel(shelf), showsRule: shelf != .tags)
                }
                .buttonStyle(.nextBookmark)
                .accessibilityIdentifier("library-shelf-\(shelf.rawValue)")
            }
        }
    }

    // MARK: Recently saved

    @ViewBuilder
    private func recent(metrics: NextLibraryMetrics) -> some View {
        let groups = store.recentGroups
        VStack(alignment: .leading, spacing: 0) {
            NextLibrarySectionHeader(title: "Recently saved") { sortMenu }
            if groups.isEmpty {
                if store.phase == .loading || store.isLoadingOldest {
                    NextLibraryPlaceholderRows(metrics: metrics).padding(.top, 12)
                } else if store.phase == .loaded {
                    Text(filter == .all ? "Nothing saved yet. Saves land here." : "No \(filter.title.lowercased()) saved yet.")
                        .font(.system(size: 16))
                        .foregroundStyle(Ember.muted)
                        .padding(.top, 16)
                }
            }
            ForEach(groups) { group in
                NextLibraryGroupTitle(title: group.title)
                    .padding(.top, group.id == groups.first?.id ? 10 : 26)
                    .padding(.bottom, 2)
                ForEach(group.rows) { row in
                    NextLibraryItemRow(
                        row: row, metrics: metrics, client: client, cache: cache,
                        showsRule: row.id != group.rows.last?.id)
                }
            }
            if store.savedTotal > NextLibraryPage.recentCount {
                Button {
                    open(.saved)
                } label: {
                    Text(NextLibraryPage.showAll(store.savedTotal))
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Ember.ink)
                        .padding(.horizontal, 18)
                        .frame(height: 40)
                        .background(Ember.bubble, in: .capsule)
                        .frame(minHeight: 44)
                        .contentShape(.capsule)
                }
                .buttonStyle(.nextBookmark)
                .padding(.top, 14)
                .accessibilityIdentifier("library-show-all")
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Order", selection: Binding(get: { store.sort }, set: { store.sort = $0 })) {
                ForEach(NextLibrarySort.allCases, id: \.self) { sort in
                    Text(sort.title).tag(sort)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(store.sort.title).font(.system(size: 16))
                Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Ember.muted)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(ActionRowHapticButtonStyle())
        .onChange(of: store.sort) { _, _ in ActionRowHaptics.play(style: .heavy) }
        .accessibilityLabel("Order, \(store.sort.title)")
    }

    // MARK: Creators

    @ViewBuilder
    private var creatorsRail: some View {
        if !store.creators.isEmpty {
            let size: CGFloat = columns.twoColumns ? 80 : 76
            VStack(alignment: .leading, spacing: 14) {
                NextLibrarySectionHeader(title: "Creators") {
                    Button {
                        open(.creators)
                    } label: {
                        NextLibrarySeeAllLabel(text: NextLibraryCreatorText.seeAll(store.creatorTotal))
                    }
                    .buttonStyle(.nextBookmark)
                }
                .padding(.horizontal, columns.margin)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: columns.twoColumns ? 24 : 16) {
                        ForEach(store.creators.prefix(NextLibraryPage.railCount * 2)) { record in
                            NextLibraryCreatorCell(record: record, size: size, client: client)
                        }
                    }
                    .padding(.horizontal, columns.margin - 8)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    // MARK: Collections

    @ViewBuilder
    private func collectionsGrid(width: CGFloat) -> some View {
        if !store.collections.isEmpty {
            let gap: CGFloat = 28
            let side = ((width - gap) / 2).rounded(.down)
            VStack(alignment: .leading, spacing: 16) {
                NextLibrarySectionHeader(title: "Collections")
                LazyVGrid(columns: [GridItem(.fixed(side), spacing: gap), GridItem(.fixed(side))], alignment: .leading, spacing: 24) {
                    ForEach(store.collections) { tile in
                        NextLibraryCollectionCell(tile: tile, side: side, filter: filter, client: client, cache: cache)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var collectionsRail: some View {
        if !store.collections.isEmpty {
            // Two tiles and the edge of a third.
            let side = ((columns.width - columns.margin - 2 * 14) / 2.3).rounded(.down)
            VStack(alignment: .leading, spacing: 14) {
                NextLibrarySectionHeader(title: "Collections")
                    .padding(.horizontal, columns.margin)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(store.collections) { tile in
                            NextLibraryCollectionCell(tile: tile, side: side, filter: filter, client: client, cache: cache)
                        }
                    }
                    .padding(.horizontal, columns.margin)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    // MARK: Continue

    @ViewBuilder
    private var continueRail: some View {
        let items = store.continueItems
        if !items.isEmpty {
            let width: CGFloat = columns.content > 900 ? 230 : 180
            VStack(alignment: .leading, spacing: 14) {
                NextLibrarySectionHeader(title: "Continue")
                    .padding(.horizontal, columns.margin)
                ScrollView(.horizontal) {
                    // Not lazy: at most a dozen cards, and each card's height (one or two title
                    // lines) must count towards the rail's.
                    HStack(alignment: .top, spacing: 20) {
                        ForEach(items) { item in
                            NextLibraryContinueCard(item: item, width: width, client: client, cache: cache)
                        }
                    }
                    .padding(.horizontal, columns.margin)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    // MARK: Tags

    @ViewBuilder
    private var tagsSection: some View {
        if !store.tags.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                NextLibrarySectionHeader(title: "Tags")
                NextBookmarkFlow(spacing: 10) {
                    ForEach(store.tags.prefix(NextLibraryPage.tagCount)) { tag in
                        NavigationLink {
                            NextLibraryListView(
                                title: tag.name, source: .tag(tag.name), filter: filter, client: client, cache: cache)
                                .zineTabStackPage()
                        } label: {
                            NextLibraryChip(text: tag.name)
                        }
                        .buttonStyle(.nextBookmark)
                    }
                    Button {
                        open(.tags)
                    } label: {
                        NextLibraryChip(text: "All \(store.tagTotal)", outlined: true)
                    }
                    .buttonStyle(.nextBookmark)
                }
            }
        }
    }

    private func failureNote(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your library didn't load. \(message)")
                .font(.system(size: 15))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
            NextBookmarkOutlineButton(title: "Try again", palette: NextLibraryStyle.palette) {
                Task { await store.load() }
            }
        }
    }
}
