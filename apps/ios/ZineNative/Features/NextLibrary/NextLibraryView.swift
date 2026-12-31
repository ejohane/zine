import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// The Library tab on the new API, shown when the Next preference (`NextHomePreference`) is on.
/// It is the root of the Library tab's own `NavigationStack`; everything it opens is pushed there.
///
/// One list of everything you have saved (Erik, 31 Dec 2026: "I'd rather see everything by default
/// and then filter by unfinished or completed ... similar to home page. But more list view more
/// accessible more vast"): search over it, the types as chips, then a bar that stays at the top with
/// the status, creator, tag and order. Two lists side by side where there is room, either side of an
/// opened Duo's fold. Collections are one button away; zines are in Settings. On a Duo with its tab
/// bar in the side strip, + moves into the strip, where Home keeps Settings.
struct NextLibraryView: View {
    let client: NextAPIClient
    let cache: NextItemCache?
    /// Counts taps on Library while it is the page showing: back to the top.
    var tabReselection = 0

    @State private var store: NextLibraryStore
    @State private var books: NextBooksStore
    @State private var text = ""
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
            // A side strip wide enough for a button (the opened Duo's): + moves into it, over the
            // tab bar's capsule.
            let sideStrip = proxy.safeAreaInsets.trailing >= NextHomeLayout.tabHeight
            let strip = !sideStrip ? nil : NextHomeLayout.stripButtonCenters(
                home: proxy.frame(in: .global), trailingInset: proxy.safeAreaInsets.trailing,
                tabBar: Self.fixtureTabBar(proxy) ?? tabBarFrame, count: 1)?.first
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    head(grid, showsNew: strip == nil)
                        .padding(.top, proxy.safeAreaInsets.top >= NextHomeLayout.statusBarMin ? 8 : 24)
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                        Section {
                            NextLibraryResults(
                                store: store, request: request, grid: grid, client: client, cache: cache,
                                creator: creator, openBooks: { page = .books }, widen: widen, opened: opened)
                        } header: {
                            bar(grid)
                        }
                    }
                }
                .padding(.bottom, 32)
            }
            .scrollPosition($position)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await store.refresh() }
            .modifier(NextHomeNoTopEdgeEffect())
            // Keeps the status bar legible over rows scrolled under it.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 0).background { NextHomeTopFade() }
            }
            .overlay {
                if let strip {
                    GeometryReader { overlay in
                        let origin = overlay.frame(in: .global).origin
                        newMenu.position(x: strip.x - origin.x, y: strip.y - origin.y)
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
            if store.needsRefresh() { Task { await store.refresh() } }
        }
        .onDisappear {
            isVisible = false
            send(activityState.finish())
        }
        .onChange(of: scenePhase) { _, phase in
            // Something may have been saved from the share sheet meanwhile.
            if phase == .active, isVisible, store.needsRefresh(maxAge: 20) { Task { await store.refresh() } }
        }
        .onChange(of: store.isStale) { _, stale in
            if stale, isVisible, !store.isLoading { Task { await store.refresh() } }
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

    private func head(_ grid: NextLibraryGrid, showsNew: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Library")
                    .font(NextLibraryStyle.pageTitle)
                    .foregroundStyle(Ember.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Button { page = .collections(startsNew: false) } label: {
                    NextLibraryPill(symbol: "rectangle.stack", title: "Collections")
                }
                .buttonStyle(NextHomePillStyle())
                .accessibilityIdentifier("library-collections")
                if showsNew { newMenu }
            }
            .frame(minHeight: NextHomeLayout.tabHeight)
            NextLibrarySearchField(text: $text, isFocused: $isSearching)
            NextLibraryTypeChips(filter: filters.type) { next in
                guard next != filters.type else { return }
                haptic.play()
                filters.type = next
            }
            .padding(.horizontal, -grid.margin)
            .contentMargins(.horizontal, grid.margin, for: .scrollContent)
        }
        .padding(.horizontal, grid.margin)
    }

    private var newMenu: some View {
        NextLibraryNewMenu(client: client, saved: store.markStale) { page = .collections(startsNew: true) }
    }

    /// What narrows and orders the list. It stays at the top while the list scrolls under it.
    private func bar(_ grid: NextLibraryGrid) -> some View {
        let request = request
        return HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if request.isNarrowed {
                        Button(action: widen) {
                            NextLibraryPill(symbol: "xmark", title: nil)
                        }
                        .buttonStyle(NextHomePillStyle())
                        .accessibilityLabel("Clear filters")
                        .accessibilityIdentifier("library-clear")
                    }
                    Menu {
                        Picker("Show", selection: selection(\.status)) {
                            ForEach(NextLibraryStatus.allCases, id: \.self) { status in
                                Label(status.title, systemImage: status.symbol).tag(status)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        NextLibraryPill(
                            symbol: request.status.symbol, title: request.status.title,
                            isOn: request.status != .all, opens: true)
                    }
                    .accessibilityLabel("Show: \(request.status.title)")
                    .accessibilityIdentifier("library-status")
                    Button { choice = .creators } label: {
                        NextLibraryPill(
                            symbol: "person.2", title: request.creator ?? "Creator", isOn: request.creator != nil, opens: true)
                    }
                    .buttonStyle(NextHomePillStyle())
                    .accessibilityIdentifier("library-creator")
                    Button { choice = .tags } label: {
                        NextLibraryPill(symbol: "tag", title: request.tag ?? "Tag", isOn: request.tag != nil, opens: true)
                    }
                    .buttonStyle(NextHomePillStyle())
                    .accessibilityIdentifier("library-tag")
                }
                .padding(.leading, grid.margin)
                .padding(.trailing, 24)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            // Pills fade out under the order's button rather than stop mid-word.
            .mask {
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 24)
                }
            }
            sortMenu(request, showsTitle: grid.twoColumns)
                .padding(.trailing, grid.margin)
        }
        .padding(.vertical, 4)
        .background(Ember.canvas)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: request.isNarrowed)
    }

    /// The field, then which way round. A search lists its best matches first, so it has no order.
    /// One column has no room for its words beside the filters: the symbol alone, ink once changed.
    private func sortMenu(_ request: NextLibraryRequest, showsTitle: Bool) -> some View {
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
            NextLibraryPill(
                symbol: "arrow.up.arrow.down",
                title: !showsTitle ? nil : request.isSearch ? "Best match" : sort.label,
                isOn: !request.isSearch && sort != .standard)
        }
        .disabled(request.isSearch)
        .accessibilityLabel(request.isSearch ? "Sorted by best match" : "Sort: \(sort.summary)")
        .accessibilityIdentifier("library-sort")
    }

    private func selection<Value: Equatable>(_ key: WritableKeyPath<NextLibraryRequest, Value>) -> Binding<Value> {
        Binding(
            get: { filters[keyPath: key] },
            set: { value in
                guard filters[keyPath: key] != value else { return }
                haptic.play()
                filters[keyPath: key] = value
            })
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

/// The count, then the rows under their headings, one or two across. Reads the store itself, so a
/// new page of rows does not redraw what is over the list.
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
            NextLibraryPlaceholderRows(metrics: NextLibraryMetrics(width: grid.columns[0], isDense: true), count: 8)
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
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Ember.muted)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, start == 0 ? 6 : 24)
                    .padding(.bottom, 2)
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

    /// "1,616 saves", with the way on to the creator's page or the reading lists beside it.
    private var summary: some View {
        HStack(spacing: 12) {
            if let total = store.total, store.shown?.isSearch == false {
                Text(NextLibraryRequest.count(total))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("library-count")
            } else if store.shown?.isSearch == true, !store.isEmpty {
                Text("Best matches first")
            } else {
                Text(" ")
            }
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
        .font(.system(size: 14))
        .foregroundStyle(Ember.muted)
        .frame(minHeight: 36)
        .padding(.horizontal, grid.margin)
    }

    private func more(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Ember.ink)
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
                        metrics: NextLibraryMetrics(width: width, isDense: true), client: client, cache: cache,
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

/// A row of the Library's list: a small picture, up to two lines of title, then who made it and how
/// long it is or what is left, after a check once it is finished. Opens the bookmark page.
private struct NextLibraryListRow: View {
    let row: NextLibraryRow
    let note: String?
    let query: String
    let metrics: NextLibraryMetrics
    let client: NextAPIClient
    let cache: NextItemCache?
    let origin: NextOpenContext

    var body: some View {
        let slot = metrics.thumbnail(.wide)
        HStack(alignment: .center, spacing: 0) {
            NavigationLink {
                NextBookmarkView(itemID: row.id, item: row.item, client: client, cache: cache, origin: origin)
                    .zineTabStackPage()
            } label: {
                HStack(alignment: .center, spacing: 14) {
                    NextLibraryThumbnail(row: row, slot: slot)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.title)
                            .font(.system(size: 16))
                            .foregroundStyle(Ember.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 5) {
                            if row.isFinished {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Ember.done)
                                    .accessibilityLabel("Finished")
                            }
                            HStack(spacing: 0) {
                                if let name = row.lineName { Text(name) }
                                if let detail = row.lineDetail {
                                    Text(row.lineName == nil ? detail : " · \(detail)").layoutPriority(1)
                                }
                            }
                            .font(.system(size: 14))
                            .foregroundStyle(Ember.muted)
                            .lineLimit(1)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(row.line)
                        }
                        if let note {
                            Text(NextSearchView.highlighted(note, query: query))
                                .font(.system(size: 14))
                                .foregroundStyle(Ember.muted)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: slot.height, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.nextBookmark)
            NextLibraryRowMenu(item: row.item, client: client, cache: cache)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            NextBookmarkRule(palette: NextLibraryStyle.palette).padding(.leading, slot.width + 14)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-row")
        .nextItemShown(row.id, origin: origin)
    }
}

// MARK: Pieces

/// A small pill of the Library's bar: ink once it narrows or orders the list, else on the bubble
/// colour. `opens` adds the mark of a choice behind it.
private struct NextLibraryPill: View {
    let symbol: String
    let title: String?
    var isOn = false
    var opens = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isOn ? Ember.accent : Ember.accentText)
            if let title {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                    .frame(maxWidth: 180)
                    .fixedSize()
            }
            if opens {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(isOn ? Ember.canvas : Ember.muted)
            }
        }
        .padding(.horizontal, 13)
        .frame(height: 34)
        .foregroundStyle(isOn ? Ember.canvas : Ember.ink)
        .background(isOn ? Ember.ink : Ember.bubble, in: .capsule)
        .frame(minHeight: 44)
        .contentShape(.capsule)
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
            if !text.isEmpty || isFocused.wrappedValue {
                Button {
                    text = ""
                    isFocused.wrappedValue = false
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
        .background(Ember.bubble, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { isFocused.wrappedValue = true }
    }
}

/// The type filter as small chips: the chosen one ink, the rest on the bubble colour.
struct NextLibraryTypeChips: View {
    let filter: NextContentFilter
    let select: (NextContentFilter) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { reader in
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
                        .id(item)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("library-filter-\(item.rawValue)")
                    }
                }
                .padding(.horizontal, 2)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .fixedSize(horizontal: false, vertical: true)
            // Clearing the filters goes back to All, which may be scrolled out of view.
            .onChange(of: filter) { _, chosen in
                withAnimation(reduceMotion ? nil : .smooth) { reader.scrollTo(chosen) }
            }
        }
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
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .frame(width: 44, height: 44)
                .background(Ember.bubble, in: .circle)
                .frame(width: NextHomeLayout.tabHeight, height: NextHomeLayout.tabHeight)
                .contentShape(.circle)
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
