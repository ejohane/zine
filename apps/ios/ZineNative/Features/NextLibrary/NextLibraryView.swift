import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// The Library tab on the new API, shown when the Next preference (`NextHomePreference`) is on.
/// It is the root of the Library tab's own `NavigationStack`; everything it opens is pushed there.
///
/// One list of everything you have saved (Erik, 31 Dec 2026: "I'd rather see everything by default
/// and then filter by unfinished or completed ... similar to home page. But more list view more
/// accessible more vast"), dressed as Home is (Erik, 1 Jan 2027, picking the calm list in its roomy
/// size): Home's glass pills for the types, which stay at the top while the list scrolls under them,
/// then one quiet line of words for the status, creator, tag and order. Two lists side by side where
/// there is room, either side of an opened Duo's fold. Collections are one button away; zines are in
/// Settings. Search turns the title into a field. On a Duo with its tab bar in the side strip, search
/// and + move into the strip, where Home keeps Settings.
struct NextLibraryView: View {
    let client: NextAPIClient
    let cache: NextItemCache?
    /// Counts taps on Library while it is the page showing: back to the top.
    var tabReselection = 0

    @State private var store: NextLibraryStore
    @State private var books: NextBooksStore
    @State private var text = ""
    /// The field stands where the title does.
    @State private var showsSearch = false
    @State private var filters = NextLibraryRequest()
    @State private var creator: NextCreatorRecord?
    /// The order is remembered; what narrows the list is not, so Library opens on everything.
    @AppStorage("zine.next.library.sort") private var storedSort = NextLibrarySort.standard.stored
    @State private var position = ScrollPosition(edge: .top)
    @State private var haptic = NextHomeSelectionHaptic()
    @State private var isVisible = false
    /// The tab bar's frame in the window, read only with a side strip (see `NextHomeTabBarReader`).
    @State private var tabBarFrame: CGRect?
    @State private var page: Page?
    @State private var choice: Choice?
    @State private var activityState = NextSearchActivity(mode: "library")
    @FocusState private var isSearching: Bool
    @Environment(\.nextActivity) private var activity
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the Library pushes besides items.
    private enum Page: Hashable {
        case collections(startsNew: Bool)
        case books
    }

    private enum Choice: String, Identifiable {
        case creators, tags
        var id: String { rawValue }
    }

    init(client: NextAPIClient, cache: NextItemCache? = nil, tabReselection: Int = 0) {
        self.client = client
        self.cache = cache
        self.tabReselection = tabReselection
        _store = State(initialValue: NextLibraryStore(client: client))
        _books = State(initialValue: NextBooksStore(client: client))
    }

    private var request: NextLibraryRequest {
        var request = filters
        request.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        request.creator = creator?.name
        request.sort = NextLibrarySort(stored: storedSort)
        return request
    }

    var body: some View {
        GeometryReader { proxy in
            let grid = NextLibraryGrid(
                width: proxy.size.width, fold: NextHomeLayout.verticalFold(division: proxy.zineDivision))
            // A side strip wide enough for a button (a Duo's): search and + move into it, over the
            // tab bar's capsule.
            let sideStrip = proxy.safeAreaInsets.trailing >= NextHomeLayout.tabHeight
            let strip = !sideStrip ? nil : NextHomeLayout.stripButtonCenters(
                home: proxy.frame(in: .global), trailingInset: proxy.safeAreaInsets.trailing,
                tabBar: Self.fixtureTabBar(proxy) ?? tabBarFrame, count: 2)
            let hasStatusBar = proxy.safeAreaInsets.top >= NextHomeLayout.statusBarMin
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    head(grid, showsButtons: strip == nil)
                        .padding(.top, hasStatusBar ? 8 : 24)
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                        Section {
                            if request.isSearch, !request.isPicked {
                                Text("Best matches first")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Ember.muted)
                                    .frame(height: 44)
                                    .padding(.horizontal, grid.margin)
                            } else {
                                filterLine(grid)
                            }
                            NextLibraryResults(
                                store: store, request: request, grid: grid, client: client, cache: cache,
                                creator: creator, openBooks: { page = .books }, widen: widen, opened: opened)
                        } header: {
                            NextLibraryTypePills(
                                filter: filters.type,
                                layout: NextHomeLayout(pageWidth: grid.width, fold: grid.fold),
                                top: hasStatusBar ? 8 : 18
                            ) { next in
                                guard next != filters.type else { return }
                                haptic.play()
                                filters.type = next
                            }
                        }
                    }
                }
                .padding(.bottom, 32)
            }
            .scrollPosition($position)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await refresh() }
            .modifier(NextHomeNoTopEdgeEffect())
            // Keeps the status bar legible over rows scrolled under it.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 0).background { NextHomeTopFade() }
            }
            .overlay {
                if let strip {
                    GeometryReader { overlay in
                        let origin = overlay.frame(in: .global).origin
                        searchButton.position(x: strip[0].x - origin.x, y: strip[0].y - origin.y)
                        newMenu.position(x: strip[1].x - origin.x, y: strip[1].y - origin.y)
                    }
                    .ignoresSafeArea()
                }
            }
            .background {
                if sideStrip { NextHomeTabBarReader(frame: $tabBarFrame, isShown: isVisible) }
            }
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationDestination(item: $page) { page in
            switch page {
            case let .collections(startsNew):
                NextLibraryCollectionsView(client: client, cache: cache, startsNew: startsNew)
            case .books:
                NextBooksView(store: books, client: client, cache: cache)
            }
        }
        .sheet(item: $choice) { choice in
            switch choice {
            case .creators:
                NextLibraryCreatorPicker(
                    client: client, types: filters.type.types,
                    saves: filters.status == .archived ? .archived : .open, selected: creator?.name
                ) { chosen in
                    haptic.play()
                    creator = chosen
                }
            case .tags:
                NextLibraryTagPicker(client: client, selected: filters.tag) { chosen in
                    haptic.play()
                    filters.tag = chosen
                }
            }
        }
        .onAppear {
            haptic.prepare()
            store.observeChanges()
            isVisible = true
            // The counts, too: something may have been finished on the page just left.
            Task {
                if store.needsRefresh() { await store.refresh() }
                await store.loadCounts()
            }
        }
        .onDisappear {
            isVisible = false
            send(activityState.finish())
        }
        .onChange(of: scenePhase) { _, phase in
            // Something may have been saved from the share sheet meanwhile.
            if phase == .active, isVisible, store.needsRefresh(maxAge: 20) { Task { await refresh() } }
        }
        .onChange(of: store.isStale) { _, stale in
            if stale, isVisible, !store.isLoading { Task { await refresh() } }
        }
        .onChange(of: tabReselection) {
            withAnimation(reduceMotion ? nil : .smooth) { position.scrollTo(edge: .top) }
        }
        // Another list starts at its top.
        .onChange(of: store.shown) { position.scrollTo(edge: .top) }
        .task(id: request) {
            let request = request
            await store.run(request)
            guard !Task.isCancelled, store.shown == request else { return }
            send(request.isSearch
                ? activityState.searched(results: store.count, filter: request.type == .all ? nil : request.type.rawValue)
                : activityState.finish())
        }
#if DEBUG
        .task { await debugDrive() }
#endif
    }

    // MARK: Over the list

    /// The title with Collections beside it, or the search field in their place.
    private func head(_ grid: NextLibraryGrid, showsButtons: Bool) -> some View {
        HStack(spacing: 12) {
            if showsSearch || !text.isEmpty {
                NextLibrarySearchField(text: $text, isFocused: $isSearching)
                Button("Cancel", action: endSearch)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .buttonStyle(.nextBookmark)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("library-search-cancel")
            } else {
                Text("Library")
                    .font(NextLibraryStyle.pageTitle)
                    .tracking(-1.2)
                    .foregroundStyle(Ember.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Button { page = .collections(startsNew: false) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Ember.accentText)
                        Text("Collections")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Ember.ink)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(NextHomePillStyle())
                .accessibilityIdentifier("library-collections")
                if showsButtons {
                    searchButton
                    newMenu
                }
            }
        }
        .frame(height: NextHomeLayout.tabHeight)
        .padding(.horizontal, grid.margin)
    }

    private var searchButton: some View {
        NextGlassCircleButton(symbol: "magnifyingglass", label: "Search your library") {
            ActionRowHaptics.play()
            position.scrollTo(edge: .top)
            showsSearch = true
            // The field is not on the page until the next pass.
            Task { isSearching = true }
        }
        .accessibilityIdentifier("library-search")
    }

    private func endSearch() {
        isSearching = false
        text = ""
        showsSearch = false
    }

    private var newMenu: some View {
        NextLibraryNewMenu(client: client, saved: store.markStale) { page = .collections(startsNew: true) }
    }

    private func refresh() async {
        await store.refresh()
        await store.loadCounts()
    }

    /// What narrows and orders the list, in words. What is chosen turns orange, with a cross to clear it.
    private func filterLine(_ grid: NextLibraryGrid) -> some View {
        let request = request
        return HStack(spacing: 12) {
            ScrollView(.horizontal) {
                HStack(spacing: 20) {
                    HStack(spacing: 0) {
                        statusMenu(request)
                        if request.status != .all {
                            clear("Show everything") { filters.status = .all }
                        }
                    }
                    choiceButton(
                        request.creator, placeholder: "Creators", face: creator?.imageUrl, id: "library-creator",
                        open: { choice = .creators }, clear: { creator = nil })
                    choiceButton(
                        request.tag, placeholder: "Tags", face: nil, id: "library-tag",
                        open: { choice = .tags }, clear: { filters.tag = nil })
                }
                .padding(.leading, grid.margin)
                .padding(.trailing, 24)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            // Words fade out before the order rather than stop midway.
            .mask {
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 24)
                }
            }
            sortMenu(request)
                .padding(.trailing, grid.margin)
        }
        .frame(height: 44)
    }

    private func statusMenu(_ request: NextLibraryRequest) -> some View {
        Menu {
            ForEach(NextLibraryStatus.allCases, id: \.self) { status in
                if status == .archived { Divider() }
                Toggle(isOn: Binding(
                    get: { request.status == status },
                    set: { _ in
                        guard filters.status != status else { return }
                        haptic.play()
                        filters.status = status
                    })
                ) {
                    Text(status.title)
                    if request.countsEverything, let count = store.counts[status] {
                        Text(NextLibraryRequest.count(count))
                    }
                    Image(systemName: status.symbol)
                }
            }
        } label: {
            NextLibraryWord(title: request.status.title, isOn: request.status != .all, isStrong: true)
        }
        .accessibilityLabel("Show: \(request.status.title)")
        .accessibilityIdentifier("library-status")
    }

    private func choiceButton(
        _ chosen: String?, placeholder: String, face: String?, id: String,
        open: @escaping () -> Void, clear wipe: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 6) {
                    if chosen != nil, let face = NextLibraryDeadPictures.shared.living(face) { NextLibraryFace(url: face, size: 18) }
                    NextLibraryWord(title: chosen ?? placeholder, isOn: chosen != nil)
                }
            }
            .buttonStyle(NextHomePillStyle())
            .accessibilityLabel(chosen.map { "\(placeholder): \($0)" } ?? placeholder)
            .accessibilityIdentifier(id)
            if chosen != nil { clear("Clear \(placeholder.lowercased())", action: wipe) }
        }
    }

    private func clear(_ label: String, action: @escaping () -> Void) -> some View {
        Button {
            haptic.play()
            action()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Ember.accentText)
                .padding(.leading, 6)
                .padding(.trailing, 8)
                .frame(height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(NextHomePillStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier("library-clear")
    }

    /// The field, then which way round. A search lists its best matches first, so it has no order.
    private func sortMenu(_ request: NextLibraryRequest) -> some View {
        let sort = request.sort
        return Menu {
            Picker("Sort by", selection: Binding(
                get: { sort.field },
                set: { field in
                    haptic.play()
                    storedSort = NextLibrarySort(field).stored
                })
            ) {
                ForEach(NextLibrarySort.Field.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Order", selection: Binding(
                get: { sort.ascending },
                set: { ascending in
                    haptic.play()
                    storedSort = NextLibrarySort(sort.field, ascending: ascending).stored
                })
            ) {
                let first = sort.field.startsAscending
                ForEach([first, !first], id: \.self) { ascending in
                    Text(NextLibrarySort.direction(sort.field, ascending: ascending)).tag(ascending)
                }
            }
            .pickerStyle(.inline)
        } label: {
            NextLibraryWord(
                title: request.isSearch ? "Best match" : sort.word, isOn: false, isStrong: true,
                opens: !request.isSearch)
        }
        .disabled(request.isSearch)
        .accessibilityLabel(request.isSearch ? "Sorted by best match" : "Sort: \(sort.summary)")
        .accessibilityIdentifier("library-sort")
    }

    /// Everything again, with the words and the order as they are.
    private func widen() {
        haptic.play()
        creator = nil
        filters = NextLibraryRequest()
    }

    /// A row was opened: a search that led to it is sent with its place.
    private func opened(_ index: Int) {
        isSearching = false
        if request.isSearch { send(activityState.opened(position: index)) }
    }

    private func send(_ event: NextActivityEvent?) {
        if let event { activity.record(event) }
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

#if DEBUG
    /// Screenshot arguments: `-next-library-filter <type>`, `-next-library-status <status>`,
    /// `-next-library-sort <field.direction>`, `-next-library-search <text>`,
    /// `-next-library-scroll <points>`, `-next-library-collections` and `-next-library-books`.
    private func debugDrive() async {
        let argument = ScreenshotNextLibraryShell.argument
        let arguments = ProcessInfo.processInfo.arguments
        if let type = argument("-next-library-filter").flatMap(NextContentFilter.init) { filters.type = type }
        if let status = argument("-next-library-status").flatMap(NextLibraryStatus.init) { filters.status = status }
        if let sort = argument("-next-library-sort") { storedSort = NextLibrarySort(stored: sort).stored }
        if let words = argument("-next-library-search") { text = words }
        if let points = argument("-next-library-scroll").flatMap(Double.init) {
            try? await Task.sleep(for: .seconds(2))
            position.scrollTo(y: points)
        }
        if arguments.contains("-next-library-collections") || arguments.contains("-next-library-books") {
            try? await Task.sleep(for: .seconds(0.8))
            page = arguments.contains("-next-library-books") ? .books : .collections(startsNew: false)
        }
    }
#endif
}

// MARK: The list

/// What is narrowed to, then the rows under their headings, one or two across. Reads the store
/// itself, so a new page of rows does not redraw what is over the list.
private struct NextLibraryResults: View {
    let store: NextLibraryStore
    let request: NextLibraryRequest
    let grid: NextLibraryGrid
    let client: NextAPIClient
    let cache: NextItemCache?
    let creator: NextCreatorRecord?
    let openBooks: () -> Void
    let widen: () -> Void
    let opened: (Int) -> Void

    /// Rows side by side, with the first one's place in the list.
    private struct Line: Identifiable {
        var index: Int
        var rows: ArraySlice<NextLibraryRow>
        var isLast: Bool
        var id: String { rows.first?.id ?? "" }
    }

    var body: some View {
        summary
        if store.shown == nil {
            NextLibraryListPlaceholder(picture: grid.picture)
                .padding(.horizontal, grid.margin)
        } else if let failure = store.failure {
            NextLibraryMessage(text: "Your library didn't load. \(failure)") { Task { await store.refresh() } }
                .padding(.horizontal, grid.margin)
        } else if store.isEmpty {
            VStack(spacing: 0) {
                NextLibraryMessage(text: (store.shown ?? request).emptyMessage)
                if request.isNarrowed {
                    NextBookmarkOutlineButton(title: "Show everything", palette: NextLibraryStyle.palette, action: widen)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, grid.margin)
        }
        ForEach(numbered(store.sections), id: \.section.id) { start, section in
            if let title = section.title {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .tracking(-0.7)
                    .foregroundStyle(Ember.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, start == 0 ? 10 : 20)
                    .padding(.bottom, 4)
                    .padding(.horizontal, grid.margin)
                    .modifier(NextLibraryBehind(store: store))
            }
            ForEach(lines(section, from: start)) { line in
                row(line)
                    .padding(.horizontal, grid.margin)
                    .modifier(NextLibraryBehind(store: store))
                    .onAppear {
                        if line.isLast, section.id == store.sections.last?.id { Task { await store.loadMore() } }
                    }
            }
        }
        if store.isLoadingMore {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
        }
    }

    /// Once narrowed: "545 saves", with the way on to the creator's page or the reading lists.
    @ViewBuilder private var summary: some View {
        if request.isNarrowed, !request.isSearch {
            HStack(spacing: 12) {
                Text(store.shown?.isSearch == false ? store.total.map { NextLibraryRequest.count($0) } ?? " " : " ")
                    .font(.system(size: 14))
                    .foregroundStyle(Ember.muted)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("library-count")
                Spacer(minLength: 8)
                if let creator {
                    NextCreatorLink(name: creator.name, seed: creator, imageURL: creator.imageUrl, client: client) {
                        more("Creator page")
                    }
                    .accessibilityIdentifier("library-creator-page")
                } else if request.type == .books {
                    Button(action: openBooks) { more("Reading lists") }
                        .buttonStyle(.nextBookmark)
                        .accessibilityIdentifier("library-books")
                }
            }
            // As tall with a link as without, so the list stays put from one filter to the next.
            .frame(minHeight: 44)
            .padding(.horizontal, grid.margin)
        }
    }

    private func more(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ember.ink)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ember.muted)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    private func row(_ line: Line) -> some View {
        HStack(alignment: .top, spacing: grid.gap) {
            ForEach(Array(grid.columns.enumerated()), id: \.offset) { column, width in
                if line.rows.indices.contains(line.rows.startIndex + column) {
                    let row = line.rows[line.rows.startIndex + column]
                    let index = line.index + column
                    NextLibraryListRow(
                        row: row, note: store.notes[row.id], query: store.shown?.text ?? "",
                        picture: grid.picture, client: client, cache: cache,
                        origin: NextOpenContext(
                            surface: "library", section: store.shown?.isSearch == true ? "Search" : "List", position: index))
                        .simultaneousGesture(TapGesture().onEnded { opened(index) })
                        .frame(width: width)
                } else {
                    Color.clear.frame(width: width, height: 1)
                }
            }
        }
    }

    private func numbered(_ sections: [NextLibrarySection]) -> [(start: Int, section: NextLibrarySection)] {
        var start = 0
        return sections.map { section in
            defer { start += section.rows.count }
            return (start, section)
        }
    }

    private func lines(_ section: NextLibrarySection, from start: Int) -> [Line] {
        let across = grid.columns.count
        return stride(from: 0, to: section.rows.count, by: across).map { offset in
            let end = min(offset + across, section.rows.count)
            return Line(index: start + offset, rows: section.rows[offset..<end], isLast: end == section.rows.count)
        }
    }
}

/// Dims what answers an earlier request. It reads the store itself: a lazy stack can keep a row it
/// has already placed without drawing it again, which left some rows dim after the answer came.
private struct NextLibraryBehind: ViewModifier {
    let store: NextLibraryStore

    func body(content: Content) -> some View {
        content.opacity(store.isBehind ? 0.4 : 1)
    }
}

/// A row of the Library's list: a picture, a bold title, the creator with their face, then how long
/// it is or what is left. A save without a picture is words alone: a post's own, or a larger title
/// over what it is about. Opens the bookmark page; holding it offers what its "•••" does elsewhere.
private struct NextLibraryListRow: View {
    let row: NextLibraryRow
    let note: String?
    let query: String
    let picture: CGSize
    let client: NextAPIClient
    let cache: NextItemCache?
    let origin: NextOpenContext

    private var hasPicture: Bool {
        row.shape == .cover || (row.shape != .avatarTile && NextLibraryDeadPictures.shared.living(row.picture) != nil)
    }
    private var face: String? { NextLibraryDeadPictures.shared.living(row.face) }

    var body: some View {
        NavigationLink {
            NextBookmarkView(itemID: row.id, item: row.item, client: client, cache: cache, origin: origin)
                .zineTabStackPage()
        } label: {
            Group {
                if row.shape == .avatarTile {
                    post
                } else if hasPicture {
                    HStack(alignment: .center, spacing: 14) {
                        NextLibraryPicture(row: row, size: picture)
                        VStack(alignment: .leading, spacing: 0) {
                            title(size: 15)
                            byline
                            detail
                            found
                        }
                        .frame(maxWidth: .infinity, minHeight: picture.height, alignment: .leading)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        title(size: 17)
                        if note == nil, let words = row.words {
                            Text(words)
                                .font(.system(size: 13))
                                .foregroundStyle(Ember.muted)
                                .lineSpacing(2)
                                .lineLimit(2)
                                .padding(.top, 4)
                        }
                        byline
                        detail
                        found
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, hasPicture ? 10 : 12)
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .contextMenu { NextLibraryRowActions(item: row.item, client: client, cache: cache) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library-row")
        .nextItemShown(row.id, origin: origin)
    }

    private func title(size: CGFloat) -> some View {
        Text(row.title)
            .font(.system(size: size, weight: .bold))
            .tracking(-0.025 * size)
            .foregroundStyle(Ember.ink)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var byline: some View {
        if let name = row.lineName {
            HStack(spacing: 7) {
                if let face { NextLibraryFace(url: face, size: 17) }
                Text(name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(1)
            }
            .padding(.top, 6)
        }
    }

    private var detail: some View {
        HStack(spacing: 5) {
            if row.isFinished { check }
            Text(row.lineDetail ?? NextLibraryText.kindWord(row.item))
                .font(.system(size: 12, weight: row.isUnderWay ? .semibold : .regular))
                .foregroundStyle(row.isUnderWay ? Ember.accentText : Ember.muted)
                .lineLimit(1)
        }
        .padding(.top, 6)
    }

    private var check: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 13))
            .foregroundStyle(Ember.done)
            .accessibilityLabel("Finished")
    }

    /// Who said it, then the words.
    private var post: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                if let face { NextLibraryFace(url: face, size: 22) }
                Text(row.lineName ?? "")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(1)
                if row.isFinished { check }
            }
            // Run together: a blank line in the post would take one of its three.
            Text(row.title.split(whereSeparator: \.isWhitespace).joined(separator: " "))
                .font(.system(size: 15))
                .foregroundStyle(Ember.ink)
                .lineSpacing(3)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            found
        }
    }

    /// Why a search found it.
    @ViewBuilder private var found: some View {
        if let note {
            Text(NextSearchView.highlighted(note, query: query))
                .font(.system(size: 13))
                .foregroundStyle(Ember.muted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
    }
}

/// Addresses found to hold no picture, until the next launch: their rows are words alone rather than
/// an empty box, and their creators' names stand without a blank circle.
@MainActor @Observable
private final class NextLibraryDeadPictures {
    static let shared = NextLibraryDeadPictures()
    private var addresses: Set<String> = []

    func add(_ address: String?) {
        if let address, !addresses.contains(address) { addresses.insert(address) }
    }

    func living(_ address: String?) -> String? {
        address.flatMap { addresses.contains($0) ? nil : $0 }
    }
}

/// A row's picture in one 16:9 shape: show art whole over a blurred copy of itself, a book's cover
/// standing on the bubble colour, anything else filling it.
private struct NextLibraryPicture: View {
    let row: NextLibraryRow
    let size: CGSize

    private func dead() { NextLibraryDeadPictures.shared.add(row.picture) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        ZStack {
            Ember.bubble
            switch row.shape {
            case .cover:
                NextBookCover(
                    title: row.title, author: row.creator, url: NextBookmarkView.https(row.picture),
                    width: (size.height * 0.86 / NextBookCover.aspect).rounded())
            case .square:
                if let url = NextBookmarkView.https(row.picture) {
                    let cover = CGSize(width: size.height, height: size.height)
                    CachedRemoteImage(url: url, targetSize: cover) { Color.clear }
                        .frame(width: size.width * 1.3, height: size.width * 1.3)
                        .blur(radius: 16)
                        .opacity(0.75)
                    CachedRemoteImage(url: url, targetSize: cover, onDead: dead) { Color.clear }
                        .frame(width: cover.width, height: cover.height)
                }
            case .wide, .avatarTile:
                if let url = NextBookmarkView.https(row.picture) {
                    CachedRemoteImage(url: url, targetSize: size, onDead: dead) { Color.clear }
                        .frame(width: size.width, height: size.height)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Ember.ink.opacity(0.14), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}

/// A creator's small round picture beside their name.
private struct NextLibraryFace: View {
    let url: String
    let size: CGFloat

    var body: some View {
        if let address = NextBookmarkView.https(url) {
            CachedRemoteImage(
                url: address, targetSize: CGSize(width: size, height: size),
                onDead: { NextLibraryDeadPictures.shared.add(url) }
            ) { Ember.bubble }
                .frame(width: size, height: size)
                .clipShape(.circle)
                .accessibilityHidden(true)
        }
    }
}

/// Grey rows of a real row's size, while the first read is on its way.
private struct NextLibraryListPlaceholder: View {
    let picture: CGSize

    var body: some View {
        VStack(spacing: 20) {
            ForEach(0..<7, id: \.self) { _ in
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 12).fill(Ember.bubble).frame(width: picture.width, height: picture.height)
                    VStack(alignment: .leading, spacing: 9) {
                        Capsule().fill(Ember.bubble).frame(height: 12)
                        Capsule().fill(Ember.bubble).frame(width: 110, height: 10)
                    }
                }
            }
        }
        .padding(.top, 20)
        .accessibilityHidden(true)
    }
}

// MARK: Pieces

/// One of the filter line's words: ink or muted, orange once it narrows the list. `opens` marks a
/// choice behind it; a word that is on has a cross beside it instead.
private struct NextLibraryWord: View {
    let title: String
    let isOn: Bool
    var isStrong = false
    var opens = true

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 14, weight: isOn || isStrong ? .semibold : .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 170)
                .fixedSize()
            if opens, !isOn {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .opacity(0.55)
            }
        }
        .foregroundStyle(isOn ? Ember.accentText : isStrong ? Ember.ink : Ember.muted)
        .frame(height: 44)
        .contentShape(.rect)
    }
}

/// Home's filter pills over the list. They stay at the top while it scrolls under them, each its own
/// piece of glass; the canvas fades in behind them so words passing under do not read through.
private struct NextLibraryTypePills: View {
    let filter: NextContentFilter
    let layout: NextHomeLayout
    /// Room over the pills, at rest and once they have reached the top.
    let top: CGFloat
    let select: (NextContentFilter) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                NextHomeGlassGroup(spacing: 10) {
                    HStack(spacing: 10) {
                        ForEach(NextContentFilter.allCases, id: \.self) { item in
                            NextFilterPill(filter: item, selected: item == filter, layout: layout) { select(item) }
                                .id(item)
                                .accessibilityIdentifier("library-filter-\(item.rawValue)")
                        }
                    }
                }
                .padding(.horizontal, layout.margin)
            }
            // Clipped at its sides only, as on Home: the glass keeps its shadow, and no pill shows
            // beside the clock in a Duo's side strip.
            .scrollClipDisabled()
            .clipShape(NextHomeSidesOnly())
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(height: NextHomeLayout.tabHeight)
            // Clearing the filters goes back to All, which may be scrolled out of view.
            .onChange(of: filter) { _, chosen in
                withAnimation(reduceMotion ? nil : .smooth) { reader.scrollTo(chosen, anchor: .center) }
            }
        }
        .padding(.top, top)
        .padding(.bottom, 8)
        .background {
            LinearGradient(
                stops: [.init(color: Ember.canvas, location: 0), .init(color: Ember.canvas, location: 0.5),
                        .init(color: Ember.canvas.opacity(0), location: 1)],
                startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
    }
}

private struct NextLibrarySearchField: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Ember.muted)
                .accessibilityHidden(true)
            TextField("", text: $text, prompt: Text("Search your library").foregroundStyle(Ember.muted))
                .font(.system(size: 17))
                .foregroundStyle(Ember.ink)
                .tint(Ember.accent)
                .focused(isFocused)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel("Search your library")
                .accessibilityIdentifier("library-search-field")
            if !text.isEmpty {
                Button {
                    text = ""
                    isFocused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Ember.muted)
                        .frame(width: 44, height: NextHomeLayout.tabHeight)
                        .contentShape(.rect)
                }
                .buttonStyle(.nextBookmark)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 2)
        .frame(height: NextHomeLayout.tabHeight)
        .contentShape(.capsule)
        .modifier(NextHomeGlass(shape: .capsule, selected: false))
        .onTapGesture { isFocused.wrappedValue = true }
    }
}

/// The Library's +: save a link, add a book, or start a collection.
private struct NextLibraryNewMenu: View {
    let client: NextAPIClient
    let saved: () -> Void
    let newCollection: () -> Void

    private enum Adding: String, Identifiable {
        case link, book
        var id: String { rawValue }
    }

    @State private var adding: Adding?

    var body: some View {
        Menu {
            // A link copied from anywhere, saved as the share sheet would.
            Button("Save a link", systemImage: "link") { adding = .link }
                .accessibilityIdentifier("library-save-link")
            Button("Add a book", systemImage: "book.closed") { adding = .book }
                .accessibilityIdentifier("library-add-book")
            Button("New collection", systemImage: "rectangle.stack", action: newCollection)
                .accessibilityIdentifier("library-new-collection")
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .frame(width: NextHomeLayout.tabHeight, height: NextHomeLayout.tabHeight)
                .contentShape(.circle)
                .modifier(NextHomeGlass(shape: .circle, selected: false))
        }
        .accessibilityLabel("New")
        .accessibilityIdentifier("library-new")
        .sheet(item: $adding) { kind in
            switch kind {
            case .link:
                AddBookmarkSheet(
                    client: BookmarkShareClient.live(
                        baseURL: client.baseURL, session: client.session,
                        tokenProvider: { try await client.tokenProvider() }),
                    onSaved: {
                        adding = nil
                        saved()
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    })
            case .book:
                NextBookAddSheet(client: client)
            }
        }
    }
}
