import SwiftUI

private typealias Ember = ZineNextTokens.Colors

// The full lists the Library page opens: a shelf's, a tag's or a collection's items, every
// creator, every tag, and search. Pushed on the Library tab's own stack, with the system bar.

/// A pushed page's frame: neutral canvas, the system bar with a large title, rows inside the
/// page's margins and no wider than a comfortable reading column.
private struct NextLibraryPushedPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: (NextLibraryMetrics) -> Content

    var body: some View {
        GeometryReader { proxy in
            let margin = NextHomeLayout(pageWidth: proxy.size.width).margin
            // A wide page reads in one centred column; a phone's rows take its own margins.
            let inner = proxy.size.width - 2 * margin
            let column = inner >= 588 ? min(720, inner) : proxy.size.width
            ScrollView {
                content(NextLibraryMetrics(width: column))
                    .frame(width: column)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .zineTabStackPage()
        .toolbarVisibility(.visible, for: .navigationBar)
        .zinePushedDestinationChrome()
    }
}

/// "Saved · Videos" under a filter, "Saved" under All.
func nextLibraryTitle(_ title: String, filter: NextContentFilter) -> String {
    filter == .all ? title : "\(title) · \(filter.title)"
}

/// A centred line for an empty or failed list, with Try again when it failed.
private struct NextLibraryMessage: View {
    let text: String
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Text(text)
                .font(.system(size: 16))
                .foregroundStyle(Ember.muted)
                .multilineTextAlignment(.center)
            if let retry {
                NextBookmarkOutlineButton(title: "Try again", palette: NextLibraryStyle.palette, action: retry)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

// MARK: Items

/// A list of items: a shelf (with its query, and for In progress a filter over open saves), a
/// tag, or a collection. Pages on with each `nextCursor` as the end comes into view.
struct NextLibraryListView: View {
    enum Source: Hashable {
        case shelf(NextLibraryShelf)
        case tag(String)
        case collection(String)
    }

    let title: String
    let source: Source
    let filter: NextContentFilter
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var items: [NextItem] = []
    @State private var cursor: String?
    @State private var isLoading = false
    @State private var loaded = false
    @State private var failure: String?
    @State private var generation = 0
    @State private var stale = false

    var body: some View {
        NextLibraryPushedPage(title: nextLibraryTitle(title, filter: filter)) { metrics in
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    NextLibraryItemRow(
                        row: NextLibraryRow(item: item), metrics: metrics, client: client, cache: cache,
                        origin: NextOpenContext(surface: "library", section: title, position: index))
                        .onAppear { if item.id == items.last?.id { Task { await loadMore() } } }
                }
                if isLoading && items.isEmpty {
                    NextLibraryPlaceholderRows(metrics: metrics)
                } else if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                }
                if let failure, items.isEmpty {
                    NextLibraryMessage(text: failure) { Task { await reload() } }
                } else if loaded, items.isEmpty, !isLoading {
                    NextLibraryMessage(text: "Nothing here yet.")
                }
            }
            .padding(.horizontal, metrics.twoColumns ? 0 : NextHomeLayout(pageWidth: metrics.width).margin)
        }
        .refreshable { await reload() }
        .task { if !loaded { await reload() } }
        .onAppear { if stale { Task { await reload() } } }
        .onReceive(NotificationCenter.default.publisher(for: NextItemChange.notification)) { _ in stale = true }
    }

    private var keeps: ((NextItem) -> Bool)? {
        if case .shelf(.inProgress) = source { return NextLibraryShelf.inProgress.keeps }
        return nil
    }

    private func reload() async {
        generation += 1
        stale = false
        cursor = nil
        failure = nil
        let ticket = generation
        do {
            let (page, next) = try await fetch(cursor: nil)
            guard ticket == generation else { return }
            items = page
            cursor = next
            loaded = true
            await fill(ticket)
        } catch {
            guard ticket == generation, !(error is CancellationError) else { return }
            failure = NextAPIClient.describe(error)
            loaded = true
        }
    }

    /// In progress filters pages of open saves: keep reading until a screenful has come.
    private func fill(_ ticket: Int) async {
        guard keeps != nil else { return }
        var reads = 0
        while items.count < 12, cursor != nil, reads < 10, ticket == generation {
            reads += 1
            await loadMore()
        }
    }

    private func loadMore() async {
        guard let next = cursor, !isLoading else { return }
        let ticket = generation
        isLoading = true
        defer { isLoading = false }
        guard let (page, after) = try? await fetch(cursor: next), ticket == generation else { return }
        var seen = Set(items.map(\.id))
        items += page.filter { seen.insert($0.id).inserted }
        cursor = after
    }

    private func fetch(cursor: String?) async throws -> ([NextItem], String?) {
        isLoading = true
        defer { isLoading = false }
        let types = filter.types
        switch source {
        case let .shelf(shelf):
            guard var query = shelf.query(types: types) else { return ([], nil) }
            if keeps != nil { query.limit = NextAPIClient.maxPageSize }
            let page = try await client.items(query.next(cursor))
            return (keeps.map { page.items.filter($0) } ?? page.items, page.nextCursor)
        case let .tag(tag):
            let page = try await client.items(NextItemQuery(types: types, tag: tag).next(cursor))
            return (page.items, page.nextCursor)
        case let .collection(id):
            let page = try await client.collectionItems(id: id, cursor: cursor)
            let kept = types.isEmpty ? page.items : page.items.filter { types.contains($0.content.type) }
            return (kept, page.nextCursor)
        }
    }
}

// MARK: Creators

/// Every creator your saves come from, as a grid of avatars; sorted by recent, most saved or name.
struct NextLibraryCreatorsView: View {
    let filter: NextContentFilter
    let client: NextAPIClient

    @State private var creators: [NextCreatorRecord] = []
    @State private var sort: NextCreatorSort = .recent
    @State private var loaded = false
    @State private var failure: String?

    var body: some View {
        NextLibraryPushedPage(title: nextLibraryTitle("Creators", filter: filter)) { metrics in
            let size: CGFloat = metrics.twoColumns ? 84 : 76
            LazyVGrid(columns: [GridItem(.adaptive(minimum: size + 16, maximum: size + 40), spacing: 12)], spacing: 24) {
                ForEach(creators) { record in
                    NextLibraryCreatorCell(record: record, size: size, client: client)
                }
            }
            .padding(.horizontal, metrics.twoColumns ? 0 : 16)
            .padding(.top, 8)
            if !loaded {
                ProgressView().padding(.vertical, 40)
            } else if let failure, creators.isEmpty {
                NextLibraryMessage(text: failure) { Task { await load() } }
            } else if creators.isEmpty {
                NextLibraryMessage(text: "No creators yet.")
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort", selection: $sort) {
                        Text("Recent").tag(NextCreatorSort.recent)
                        Text("Most saved").tag(NextCreatorSort.count)
                        Text("Name").tag(NextCreatorSort.name)
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("Sort creators")
            }
        }
        .task(id: sort) { await load() }
        .onChange(of: sort) { _, _ in ActionRowHaptics.play(style: .heavy) }
    }

    private func load() async {
        do {
            creators = try await client.creatorsOrDerived(sort: sort, types: filter.types, limit: 100).creators
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            failure = NextAPIClient.describe(error)
        }
        loaded = true
    }
}

// MARK: Tags

/// Every tag with how many items carry it; each opens its items.
struct NextLibraryTagsView: View {
    let filter: NextContentFilter
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var tags: [NextTag] = []
    @State private var loaded = false
    @State private var failure: String?

    var body: some View {
        NextLibraryPushedPage(title: "Tags") { metrics in
            LazyVStack(spacing: 0) {
                ForEach(tags) { tag in
                    NavigationLink {
                        NextLibraryListView(
                            title: tag.name, source: .tag(tag.name), filter: filter, client: client, cache: cache)
                            .zineTabStackPage()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "number")
                                .font(.system(size: 17))
                                .foregroundStyle(Ember.accent)
                                .frame(width: 30)
                                .padding(.trailing, 6)
                            HStack {
                                Text(tag.name).font(.system(size: 17)).foregroundStyle(Ember.ink)
                                Spacer(minLength: 8)
                                Text("\(tag.count)").font(.system(size: 16)).monospacedDigit().foregroundStyle(Ember.muted)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Ember.muted)
                            }
                            .frame(maxHeight: .infinity)
                            .overlay(alignment: .bottom) { NextBookmarkRule(palette: NextLibraryStyle.palette) }
                        }
                        .frame(height: 52)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.nextBookmark)
                    .accessibilityLabel("\(tag.name), \(tag.count) items")
                }
                if !loaded {
                    ProgressView().padding(.vertical, 40)
                } else if let failure, tags.isEmpty {
                    NextLibraryMessage(text: failure) { Task { await load() } }
                } else if tags.isEmpty {
                    NextLibraryMessage(text: "No tags yet.")
                }
            }
            .padding(.horizontal, metrics.twoColumns ? 0 : NextHomeLayout(pageWidth: metrics.width).margin)
        }
        .refreshable { await load() }
        .task { if !loaded { await load() } }
    }

    private func load() async {
        do {
            tags = try await client.tags().tags
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            failure = NextAPIClient.describe(error)
        }
        loaded = true
    }
}

// MARK: Search

/// Search over your saves (hybrid, `POST /v1/items/search`) of the page's filter, as you type.
struct NextLibrarySearchView: View {
    let filter: NextContentFilter
    let client: NextAPIClient
    let cache: NextItemCache?
    var initialText = ""

    @State private var text = ""
    @State private var results: [NextItem] = []
    @State private var searched: String?
    @State private var isSearching = false
    @State private var failure: String?
    @State private var presented = true
    /// The search's `search_run`, sent once (see `NextSearchActivity`); never its words.
    @State private var activityState = NextSearchActivity(mode: "library")
    @Environment(\.nextActivity) private var activity

    var body: some View {
        NextLibraryPushedPage(title: "Search") { metrics in
            LazyVStack(alignment: .leading, spacing: 0) {
                if filter != .all {
                    Text("In \(filter.title.lowercased())")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Ember.muted)
                        .padding(.top, 4)
                }
                ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                    NextLibraryItemRow(
                        row: NextLibraryRow(item: item), metrics: metrics, client: client, cache: cache,
                        origin: NextOpenContext(surface: "search", section: "Library search", position: index))
                        .simultaneousGesture(TapGesture().onEnded {
                            if let event = activityState.opened(position: index) { activity.record(event) }
                        })
                }
                if isSearching && results.isEmpty {
                    NextLibraryPlaceholderRows(metrics: metrics, count: 3)
                } else if let failure {
                    NextLibraryMessage(text: failure) { Task { await search(text) } }
                } else if let searched, results.isEmpty, !searched.isEmpty {
                    NextLibraryMessage(text: "Nothing in your library matches “\(searched)”.")
                } else if query.isEmpty {
                    NextLibraryMessage(text: "Search titles, creators and what they're about.")
                }
            }
            .padding(.horizontal, metrics.twoColumns ? 0 : NextHomeLayout(pageWidth: metrics.width).margin)
        }
        .searchable(text: $text, isPresented: $presented, placement: .navigationBarDrawer(displayMode: .always), prompt: "Your library")
        .onAppear { if text.isEmpty && !initialText.isEmpty { text = initialText } }
        .nextScreen("search")
        .onDisappear { if let event = activityState.finish() { activity.record(event) } }
        .task(id: query) {
            guard !query.isEmpty else {
                if let event = activityState.finish() { activity.record(event) }
                results = []
                searched = nil
                failure = nil
                return
            }
            // A short pause, so a search runs once typing settles.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await search(query)
        }
    }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func search(_ query: String) async {
        isSearching = true
        defer { isSearching = false }
        do {
            let found = try await client.search(query, types: filter.types)
            guard query == self.query else { return }
            results = found.items
            if let event = activityState.searched(results: found.items.count, filter: filter == .all ? nil : filter.rawValue) {
                activity.record(event)
            }
            searched = query
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            guard query == self.query else { return }
            failure = NextAPIClient.describe(error)
        }
    }
}
