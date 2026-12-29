import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// The Library tab on the new API, shown when the Next preference (`NextHomePreference`) is on.
/// It is the root of the Library tab's own `NavigationStack`; everything it opens is pushed there.
///
/// "Shelves and artwork" (Erik, 8 Dec 2026, from `library-layout-mockups/round5`): one column on
/// Home's plain canvas, whatever the screen. "Library" with Search and New collection beside it,
/// the places (In progress, Saved, Finished, Archived, Creators, Tags) as rounded pill rows in a
/// grid, your books as a row of covers, "Recently saved" as artwork with the type filter beside it, then Collections. On a Duo
/// with its tab bar in the side strip, Search and New collection move into the strip, where Home
/// keeps Settings. The type filter applies to the whole page, counts included.
struct NextLibraryView: View {
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var stores: NextLibraryStores
    @State private var books: NextBooksStore
    @State private var showsBooks = false
    @State private var filter: NextContentFilter = .all
    @State private var haptic = NextHomeSelectionHaptic()
    @State private var isVisible = false
    @State private var showsSearch = false
    @State private var openShelf: NextLibraryShelf?
    /// The tab bar's frame in the window, read only with a side strip (see `NextHomeTabBarReader`).
    @State private var tabBarFrame: CGRect?
    @State private var showsNewCollection = false
    @State private var newCollectionName = ""
    @State private var newCollectionFailed = false
    @State private var zines: [NextZineSummary] = []
    /// Zines friends sent, after your own in the same shelf.
    @State private var receivedZines: [NextReceivedZine] = []
    @State private var showsNewZine = false
    @State private var newZineName = ""
    @State private var newZineFailed = false
    @State private var openZine: NextZineRoute?
    @Environment(\.scenePhase) private var scenePhase
#if DEBUG
    /// `-next-library-scroll <points>`: where the page scrolls to once loaded, for screenshots.
    @State private var debugPosition = ScrollPosition()
    @State private var debugSearch = ""
#endif

    init(client: NextAPIClient, cache: NextItemCache? = nil) {
        self.client = client
        self.cache = cache
        _stores = State(initialValue: NextLibraryStores(client: client))
        _books = State(initialValue: NextBooksStore(client: client))
    }

    private var store: NextLibraryStore { stores[filter] }

    var body: some View {
        GeometryReader { proxy in
            let grid = NextLibraryGrid(width: proxy.size.width)
            // A side strip wide enough for a button (the opened Duo's): Search and New collection
            // move into it, stacked over the tab bar's capsule, when they fit.
            let sideStrip = proxy.safeAreaInsets.trailing >= NextHomeLayout.tabHeight
            let strip = !sideStrip ? nil : NextHomeLayout.stripButtonCenters(
                home: proxy.frame(in: .global), trailingInset: proxy.safeAreaInsets.trailing,
                tabBar: Self.fixtureTabBar(proxy) ?? tabBarFrame, count: 2)
            ScrollView {
                NextLibraryPageContent(
                    store: store, grid: grid, filter: filter, client: client, cache: cache,
                    showsActions: strip == nil,
                    zines: zines, receivedZines: receivedZines, books: books, openBooks: { showsBooks = true },
                    open: { openShelf = $0 }, select: select,
                    search: { showsSearch = true }, newCollection: askForCollection,
                    newZine: askForZine, zinesChanged: { Task { await loadZines() } })
                    .padding(.top, proxy.safeAreaInsets.top >= NextHomeLayout.statusBarMin ? 8 : 24)
                    .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .refreshable {
                async let shelf: Void = books.load()
                async let zineShelf: Void = loadZines()
                await store.load()
                _ = await (shelf, zineShelf)
            }
#if DEBUG
            .scrollPosition($debugPosition)
#endif
            .modifier(NextHomeNoTopEdgeEffect())
            // Keeps the status bar legible over artwork scrolled under it.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 0).background { NextHomeTopFade() }
            }
            .overlay {
                if let strip {
                    NextLibraryStripButtons(
                        centers: strip, search: { showsSearch = true }, newCollection: askForCollection,
                        newZine: askForZine)
                }
            }
            .background {
                if sideStrip { NextHomeTabBarReader(frame: $tabBarFrame, isShown: isVisible) }
            }
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationDestination(isPresented: $showsSearch) {
            NextSearchView(client: client, cache: cache, isPushed: true, filter: filter, initialText: searchText)
                .navigationTitle("Search")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarVisibility(.visible, for: .navigationBar)
                .zinePushedDestinationChrome()
        }
        .navigationDestination(isPresented: $showsBooks) {
            NextBooksView(store: books, client: client, cache: cache)
        }
        .navigationDestination(item: $openShelf) { shelf in
            shelfPage(shelf)
        }
        .alert("New collection", isPresented: $showsNewCollection) {
            TextField("Name", text: $newCollectionName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { createCollection() }
                .disabled(newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("Couldn't create the collection", isPresented: $newCollectionFailed) {
            Button("OK", role: .cancel) {}
        }
        .alert("New zine", isPresented: $showsNewZine) {
            TextField("Name", text: $newZineName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { createZine() }
                .disabled(newZineName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("Pick saves to lay out like Home, then text it to someone.")
        }
        .alert("Couldn't create the zine", isPresented: $newZineFailed) {
            Button("OK", role: .cancel) {}
        }
        .navigationDestination(item: $openZine) { route in
            NextZineEditorView(id: route.id, title: route.title, client: client, cache: cache) {
                Task { await loadZines() }
            }
            .zineTabStackPage()
        }
        .task { await loadZines() }
        .onAppear {
            haptic.prepare()
            stores.observeChanges()
            books.observeChanges()
            isVisible = true
            Task { await books.loadIfNeeded() }
            if store.needsRefresh(maxAge: 300), store.fetchedAt != nil { Task { await store.load() } }
        }
        .onDisappear { isVisible = false }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, isVisible, store.needsRefresh(maxAge: 300) { Task { await store.load() } }
        }
        .onChange(of: books.isStale) { _, stale in
            if stale, isVisible { Task { await books.load() } }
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

    private func select(_ next: NextContentFilter) {
        guard next != filter else { return }
        haptic.play()
        filter = next
    }

    private func askForZine() {
        newZineName = ""
        showsNewZine = true
    }

    private func loadZines() async {
        async let received = try? client.receivedZines()
        if let list = try? await client.zines() { zines = list.zines }
        if let list = await received { receivedZines = list }
    }

    /// Creates the draft and opens it in the editor.
    private func createZine() {
        let name = newZineName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let client = client
        Task {
            do {
                let zine = try await client.createZine(title: name)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await loadZines()
                openZine = NextZineRoute(id: zine.id, title: zine.title)
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                newZineFailed = true
            }
        }
    }

    private func askForCollection() {
        newCollectionName = ""
        showsNewCollection = true
    }

    /// Creates the collection, then reads every filter's page again so its tile shows.
    private func createCollection() {
        let name = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let client = client
        Task {
            let feedback = UINotificationFeedbackGenerator()
            do {
                _ = try await client.createCollection(name: name)
                feedback.notificationOccurred(.success)
                stores.markStale()
                await store.load()
            } catch {
                feedback.notificationOccurred(.warning)
                newCollectionFailed = true
            }
        }
    }

    /// `-shell-side-strip-fixture` (a phone on its side): a stand-in for a Duo's tab bar capsule at
    /// the bottom of the trailing safe area, as on Home. Nil in Release and without the argument.
    private static func fixtureTabBar(_ proxy: GeometryProxy) -> CGRect? {
#if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-shell-side-strip-fixture") else { return nil }
        let frame = proxy.frame(in: .global)
        let width: CGFloat = 56
        return CGRect(x: frame.maxX + (proxy.safeAreaInsets.trailing - width) / 2,
                      y: frame.maxY - 130, width: width, height: 120)
#else
        return nil
#endif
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
        if ProcessInfo.processInfo.arguments.contains("-next-library-books") {
            try? await Task.sleep(for: .seconds(0.8))
            showsBooks = true
        }
        if let text = argument("-next-library-search") {
            try? await Task.sleep(for: .seconds(0.8))
            debugSearch = text
            showsSearch = true
        }
    }
#endif
}


// MARK: The page

/// The page: the title row, the places, "Recently saved" and Collections. Reads only its store,
/// so a change in one section redraws this page.
private struct NextLibraryPageContent: View {
    let store: NextLibraryStore
    let grid: NextLibraryGrid
    let filter: NextContentFilter
    let client: NextAPIClient
    let cache: NextItemCache?
    /// Search and New collection beside the title (false when they are in a Duo's side strip).
    let showsActions: Bool
    let zines: [NextZineSummary]
    let receivedZines: [NextReceivedZine]
    let books: NextBooksStore
    let openBooks: () -> Void
    let open: (NextLibraryShelf) -> Void
    let select: (NextContentFilter) -> Void
    let search: () -> Void
    let newCollection: () -> Void
    let newZine: () -> Void
    let zinesChanged: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleRow
            places.padding(.top, 18)
            if let failure {
                failureNote(failure).padding(.top, 24)
            }
            NextZineShelf(
                zines: zines, received: receivedZines, columns: artColumns, side: grid.artWidth, client: client, cache: cache,
                newZine: newZine, changed: zinesChanged)
                .padding(.top, 34)
            if filter == .all || filter == .books {
                NextBookShelf(store: books, width: grid.width, client: client, cache: cache, open: openBooks)
                    .padding(.top, 34)
            }
            recent.padding(.top, 36)
            collections.padding(.top, 36)
        }
        .padding(.horizontal, grid.margin)
        .animation(.easeOut(duration: 0.2), value: store.phase)
    }

    private var failure: String? {
        if case let .failed(message) = store.phase { return message }
        return nil
    }

    private var titleRow: some View {
        HStack(spacing: 10) {
            Text("Library")
                .font(NextLibraryStyle.pageTitle)
                .foregroundStyle(Ember.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            if showsActions {
                NextLibraryCircleButton(symbol: "magnifyingglass", label: "Search your library", action: search)
                    .accessibilityIdentifier("library-search-button")
                NextLibraryNewMenu(newZine: newZine, newCollection: newCollection)
            }
        }
        .frame(minHeight: NextHomeLayout.tabHeight)
    }

    // MARK: Places

    private var places: some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: grid.pillGap), count: grid.pillColumns)
        return LazyVGrid(columns: columns, spacing: grid.pillGap) {
            ForEach(NextLibraryShelf.allCases, id: \.self) { shelf in
                Button {
                    open(shelf)
                } label: {
                    NextLibraryPlacePill(
                        shelf: shelf, count: store.countLabel(shelf), wide: grid.isWide, height: grid.pillHeight)
                }
                .buttonStyle(.nextBookmark)
                .accessibilityIdentifier("library-shelf-\(shelf.rawValue)")
            }
        }
    }

    // MARK: Recently saved

    @ViewBuilder
    private var recent: some View {
        let cards = recentCards
        VStack(alignment: .leading, spacing: 14) {
            if grid.isWide {
                HStack(alignment: .center, spacing: 16) {
                    Text("Recently saved")
                        .font(NextLibraryStyle.sectionTitle)
                        .foregroundStyle(Ember.ink)
                        .accessibilityAddTraits(.isHeader)
                        .fixedSize()
                    Spacer(minLength: 0)
                    NextLibraryTypeChips(filter: filter, select: select)
                        .fixedSize(horizontal: true, vertical: false)
                    if store.savedTotal > cards.count, !cards.isEmpty { seeAll }
                }
            } else {
                NextLibrarySectionHeader(title: "Recently saved") { seeAll }
                NextLibraryTypeChips(filter: filter, select: select)
                    .padding(.horizontal, -grid.margin)
            }
            if cards.isEmpty {
                if store.phase == .loading || store.phase == .idle {
                    placeholders
                } else if store.phase == .loaded {
                    Text(filter == .all ? "Nothing saved yet. Saves land here." : "No \(filter.title.lowercased()) saved yet.")
                        .font(.system(size: 16))
                        .foregroundStyle(Ember.muted)
                }
            } else {
                LazyVGrid(columns: artColumns, alignment: .leading, spacing: 22) {
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                        let origin = NextOpenContext(surface: "library", section: "Recent", position: index)
                        NextLibraryArtCard(
                            row: card.row, when: card.when, width: grid.artWidth, client: client, cache: cache, origin: origin)
                            .nextItemShown(card.row.id, origin: origin)
                    }
                }
            }
        }
    }

    private var artColumns: [GridItem] {
        Array(repeating: GridItem(.fixed(grid.artWidth), spacing: grid.artGap, alignment: .top), count: grid.artColumns)
    }

    /// The newest open saves, each with the day it was saved ("Today", "Yesterday").
    private var recentCards: [NextLibraryRecentCard] {
        let cards = store.recentGroups.flatMap { group in
            group.rows.map { NextLibraryRecentCard(row: $0, when: group.title) }
        }
        return Array(cards.prefix(grid.recentCount))
    }

    private var seeAll: some View {
        Button {
            open(.saved)
        } label: {
            NextLibrarySeeAllLabel(text: "See all")
        }
        .buttonStyle(.nextBookmark)
        .accessibilityIdentifier("library-show-all")
    }

    private var placeholders: some View {
        LazyVGrid(columns: artColumns, alignment: .leading, spacing: 22) {
            ForEach(0..<grid.recentCount, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: ZineNextTokens.Radius.media)
                        .fill(Ember.bubble)
                        .frame(width: grid.artWidth, height: NextLibraryArtCard.pictureHeight(grid.artWidth))
                    Capsule().fill(Ember.bubble).frame(width: grid.artWidth * 0.8, height: 11)
                    Capsule().fill(Ember.bubble).frame(width: grid.artWidth * 0.5, height: 9)
                }
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Collections

    @ViewBuilder
    private var collections: some View {
        if !store.collections.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                NextLibrarySectionHeader(title: "Collections")
                LazyVGrid(columns: artColumns, alignment: .leading, spacing: 22) {
                    ForEach(store.collections) { tile in
                        NextLibraryCollectionCell(
                            tile: tile, side: grid.artWidth, filter: filter, client: client, cache: cache)
                    }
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

// MARK: Pieces

private struct NextLibraryRecentCard: Identifiable {
    let row: NextLibraryRow
    let when: String
    var id: String { row.id }
}

/// A place as a rounded pill: accent glyph, title and count on the bubble colour. Wide pages put
/// the count and a chevron at the end of the row; on a phone the count goes under the title, so
/// two pills side by side keep their whole titles.
private struct NextLibraryPlacePill: View {
    let shelf: NextLibraryShelf
    let count: String?
    let wide: Bool
    let height: CGFloat

    var body: some View {
        HStack(spacing: wide ? 12 : 10) {
            Image(systemName: shelf.symbol)
                .font(.system(size: wide ? 19 : 18, weight: .regular))
                .foregroundStyle(Ember.accent)
                .frame(width: 24)
            if wide {
                title
                Spacer(minLength: 4)
                countText
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Ember.muted)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    title
                    countText
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, wide ? 18 : 16)
        .padding(.trailing, wide ? 16 : 12)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
        .background(Ember.bubble, in: .capsule)
        .contentShape(.capsule)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(count.map { "\(shelf.title), \($0)" } ?? shelf.title)
    }

    private var title: some View {
        Text(shelf.title)
            .font(.system(size: wide ? 17 : 16))
            .foregroundStyle(Ember.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    @ViewBuilder
    private var countText: some View {
        if let count {
            Text(count)
                .font(.system(size: wide ? 15 : 13.5))
                .monospacedDigit()
                .foregroundStyle(Ember.muted)
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.numericText())
        } else if !wide {
            // Keeps the pill's two lines while the count is on its way.
            Text(" ").font(.system(size: 13.5))
        }
    }
}

/// The type filter as small chips: the chosen one ink, the rest on the bubble colour.
struct NextLibraryTypeChips: View {
    let filter: NextContentFilter
    let select: (NextContentFilter) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(NextContentFilter.allCases, id: \.self) { item in
                    let selected = item == filter
                    Button {
                        select(item)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(selected ? Ember.accent : Ember.accentText)
                            Text(item.title)
                                .font(.system(size: 14, weight: .medium))
                        }
                        .padding(.horizontal, 13)
                        .frame(height: 34)
                        .foregroundStyle(selected ? Ember.canvas : Ember.ink)
                        .background(selected ? Ember.ink : Ember.bubble, in: .capsule)
                        .frame(minHeight: 44)
                        .contentShape(.capsule)
                    }
                    .buttonStyle(NextHomePillStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("library-filter-\(item.rawValue)")
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A saved item as artwork: the picture (shaped by type, with progress), its title on one line,
/// then the creator and the day it was saved. Opens the bookmark page; long press for its menu.
private struct NextLibraryArtCard: View {
    let row: NextLibraryRow
    let when: String
    let width: CGFloat
    let client: NextAPIClient
    let cache: NextItemCache?
    var origin: NextOpenContext? = nil

    static func pictureHeight(_ width: CGFloat) -> CGFloat { (width * 10 / 16).rounded() }

    var body: some View {
        let height = Self.pictureHeight(width)
        NavigationLink {
            NextBookmarkView(itemID: row.id, item: row.item, client: client, cache: cache, origin: origin)
                .zineTabStackPage()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                picture(height: height)
                Text(row.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(1)
                    .padding(.top, 9)
                Text([row.creator, when].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13))
                    .foregroundStyle(Ember.muted)
                    .lineLimit(1)
                    .padding(.top, 3)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .accessibilityElement(children: .combine)
    }

    /// Video and articles fill the frame; show art is a square in its middle; a post is the
    /// author's avatar on the bubble colour.
    private func picture(height: CGFloat) -> some View {
        let url = NextBookmarkView.https(row.picture)
        return ZStack {
            Ember.bubble
            switch row.shape {
            case .wide:
                if let url {
                    CachedRemoteImage(url: url, targetSize: CGSize(width: width, height: height)) { Ember.bubble }
                        .frame(width: width, height: height)
                        .clipped()
                }
            case .square:
                if let url {
                    CachedRemoteImage(url: url, targetSize: CGSize(width: height, height: height)) { Ember.bubble }
                        .frame(width: height, height: height)
                        .clipped()
                }
            case .cover:
                // A book stands on the bubble colour with room around it, as on its shelf.
                NextBookCover(
                    title: row.title, author: row.creator, url: url,
                    width: ((height - 28) / NextBookCover.aspect).rounded())
            case .avatarTile:
                NextLibraryCreatorAvatar(
                    name: row.item.creatorName ?? row.title, imageURL: row.picture, round: true,
                    size: (height * 0.42).rounded())
            }
        }
        .frame(width: width, height: height)
        .clipShape(.rect(cornerRadius: ZineNextTokens.Radius.media))
        .overlay(alignment: .bottom) {
            if let fraction = row.progress {
                NextLibraryProgressBar(fraction: fraction).padding(.horizontal, 10).padding(.bottom, 9)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A plain round button on the bubble colour (Search, New collection).
private struct NextLibraryCircleButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .frame(width: 44, height: 44)
                .background(Ember.bubble, in: .circle)
                .frame(width: NextHomeLayout.tabHeight, height: NextHomeLayout.tabHeight)
                .contentShape(.circle)
        }
        .buttonStyle(.nextBookmark)
        .accessibilityLabel(label)
    }
}

/// Search and New collection in a Duo's side strip, stacked over the tab bar's capsule.
/// `centers` are in window coordinates, past the page's own trailing edge.
private struct NextLibraryStripButtons: View {
    let centers: [CGPoint]
    let search: () -> Void
    let newCollection: () -> Void
    let newZine: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            if centers.count >= 2 {
                NextLibraryCircleButton(symbol: "magnifyingglass", label: "Search your library", action: search)
                    .accessibilityIdentifier("library-search-button")
                    .position(x: centers[0].x - origin.x, y: centers[0].y - origin.y)
                NextLibraryNewMenu(newZine: newZine, newCollection: newCollection)
                    .position(x: centers[1].x - origin.x, y: centers[1].y - origin.y)
            }
        }
        .ignoresSafeArea()
    }
}

/// A zine the Library just made, opened in the editor.
struct NextZineRoute: Hashable {
    let id: String
    let title: String
}

/// The Library's +: a new zine or a new collection.
private struct NextLibraryNewMenu: View {
    let newZine: () -> Void
    let newCollection: () -> Void

    @Environment(\.nextAPIClient) private var client
    @State private var showsSaveLink = false

    var body: some View {
        Menu {
            if client != nil {
                // A link copied from anywhere, saved as the share sheet would.
                Button("Save a link", systemImage: "link", action: { showsSaveLink = true })
                    .accessibilityIdentifier("library-save-link")
            }
            Button("New zine", systemImage: "newspaper", action: newZine)
                .accessibilityIdentifier("library-new-zine")
            Button("New collection", systemImage: "rectangle.stack", action: newCollection)
                .accessibilityIdentifier("library-new-collection")
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .frame(width: 44, height: 44)
                .background(Ember.bubble, in: .circle)
                .frame(width: NextHomeLayout.tabHeight, height: NextHomeLayout.tabHeight)
                .contentShape(.circle)
        }
        .accessibilityLabel("New")
        .accessibilityIdentifier("library-new")
        .sheet(isPresented: $showsSaveLink) {
            if let client {
                AddBookmarkSheet(
                    client: BookmarkShareClient.live(
                        baseURL: client.baseURL, session: client.session,
                        tokenProvider: { try await client.tokenProvider() }),
                    onSaved: {
                        showsSaveLink = false
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    })
            }
        }
    }
}
