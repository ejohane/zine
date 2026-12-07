import Foundation
import Observation

/// One filter's Library page: shelf counts, "Recently saved", the Creators and Continue rails,
/// Collections and Tags, read together. Each section fails on its own: a failed call leaves its
/// section empty (or as last read) and the rest of the page shows.
///
/// "Recently saved" is the open saves (not archived, not finished), newest saved first, the same
/// list the Saved shelf and its "Show all" open, so the count beside it is the shelf's count.
@MainActor
@Observable
final class NextLibraryStore {
    enum Phase: Equatable {
        case idle, loading, loaded
        case failed(String)
    }

    let filter: NextContentFilter
    @ObservationIgnored let client: NextAPIClient

    private(set) var phase: Phase = .idle
    private(set) var summary: NextLibrarySummary?
    /// The first page of open saves, newest first.
    private(set) var openSaves: [NextItem] = []
    /// Every open save, read once "Oldest" is asked for.
    private(set) var everyOpenSave: [NextItem]?
    private(set) var isLoadingOldest = false
    private(set) var creators: [NextCreatorRecord] = []
    private(set) var collections: [NextLibraryCollectionTile] = []
    private(set) var tags: [NextTag] = []
    private(set) var fetchedAt: Date?
    /// A change landed somewhere else (the bookmark page, a row's menu): read again when shown.
    var isStale = false
    var sort: NextLibrarySort = .newest {
        didSet {
            guard sort != oldValue else { return }
            if sort == .oldest, everyOpenSave == nil { Task { await loadOldest() } }
        }
    }

    private var generation = 0

    init(filter: NextContentFilter, client: NextAPIClient) {
        self.filter = filter
        self.client = client
    }

    var types: [String] { filter.types }

    /// Shelf counts, once known.
    var counts: NextLibraryCounts? { summary?.counts }

    /// A shelf's count as the page shows it: "214", or "100+" when worked out from one page.
    func countLabel(_ shelf: NextLibraryShelf) -> String? {
        guard let summary else { return nil }
        return NextLibraryShelf.countLabel(shelf.count(summary.counts), exact: summary.isExact)
    }

    /// The rows of "Recently saved" in the chosen order.
    var recentGroups: [NextLibraryRowGroup] {
        if sort == .oldest, let everyOpenSave { return NextLibraryPage.recent(everyOpenSave, sort: .oldest) }
        if sort == .oldest { return [] }
        return NextLibraryPage.recent(openSaves, sort: .newest)
    }

    /// The count "Show all" names.
    var savedTotal: Int { summary?.counts.saved ?? openSaves.count }

    var continueItems: [NextItem] { NextLibraryPage.continueItems(openSaves) }

    var tagTotal: Int { max(summary?.counts.tags ?? 0, tags.count) }

    var creatorTotal: Int { max(summary?.counts.creators ?? 0, creators.count) }

    var isEmpty: Bool {
        openSaves.isEmpty && creators.isEmpty && collections.isEmpty && (summary?.counts.saved ?? 0) == 0
            && (summary?.counts.finished ?? 0) == 0 && (summary?.counts.archived ?? 0) == 0
    }

    func needsRefresh(maxAge: TimeInterval = .infinity) -> Bool {
        if phase == .loading { return false }
        guard let fetchedAt else { return true }
        return isStale || Date().timeIntervalSince(fetchedAt) > maxAge
    }

    /// Reads every section together.
    func load() async {
        generation += 1
        let ticket = generation
        if fetchedAt == nil { phase = .loading }
        isStale = false
        let client = client
        let types = types
        async let summary = Self.attempt { try await client.libraryOrDerived(types: types) }
        async let saves = Self.attempt {
            try await client.items(NextItemQuery(archived: false, completed: false, types: types, limit: NextAPIClient.maxPageSize))
        }
        async let creators = Self.attempt { try await client.creatorsOrDerived(sort: .recent, types: types, limit: 24) }
        async let collections = Self.attempt { try await Self.collectionTiles(client: client, types: types) }
        async let tags = Self.attempt { try await client.tags() }
        let results = await (summary, saves, creators, collections, tags)
        guard ticket == generation else { return }

        var failures: [Error] = []
        func take<T>(_ result: Result<T, Error>, _ apply: (T) -> Void) {
            switch result {
            case let .success(value): apply(value)
            case let .failure(error): failures.append(error)
            }
        }
        take(results.0) { self.summary = $0 }
        take(results.1) { self.openSaves = $0.items }
        take(results.2) { self.creators = $0.creators }
        take(results.3) { self.collections = $0 }
        take(results.4) { self.tags = $0.tags }
        // The full list for "Oldest" is read again only while it is the order shown.
        if sort == .oldest { await loadOldest() } else { everyOpenSave = nil }
        // Nothing to show at all: say why, with a way to try again. Otherwise show what came.
        if let failure = failures.first, fetchedAt == nil, self.summary == nil, openSaves.isEmpty {
            phase = .failed(NextAPIClient.describe(failure))
            return
        }
        phase = .loaded
        fetchedAt = Date()
    }

    /// Every open save, for "Oldest" first (the API lists newest first only).
    func loadOldest() async {
        guard !isLoadingOldest else { return }
        isLoadingOldest = true
        defer { isLoadingOldest = false }
        let query = NextItemQuery(archived: false, completed: false, types: types)
        if let all = try? await client.allItems(query) { everyOpenSave = all.items }
    }

    /// An item changed: drop it from the lists it no longer belongs in at once, and read again.
    func apply(_ change: NextItemChange) {
        if !change.isOpenSave {
            openSaves.removeAll { $0.id == change.id }
            everyOpenSave?.removeAll { $0.id == change.id }
        }
        isStale = true
    }

    private static func attempt<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    /// The first collections, each with its members read for the mosaic and count.
    private static func collectionTiles(client: NextAPIClient, types: [String]) async throws -> [NextLibraryCollectionTile] {
        let list = try await client.collections()
        let first = Array(list.collections.prefix(8))
        let tiles = await withTaskGroup(of: (Int, NextLibraryCollectionTile?).self) { group in
            for (index, collection) in first.enumerated() {
                group.addTask {
                    guard let members = try? await client.collectionItems(id: collection.id) else { return (index, nil) }
                    return (index, NextLibraryCollectionTile.make(
                        collection, members: members.items, more: members.nextCursor != nil, types: types))
                }
            }
            var tiles: [(Int, NextLibraryCollectionTile)] = []
            for await (index, tile) in group { if let tile { tiles.append((index, tile)) } }
            return tiles.sorted { $0.0 < $1.0 }.map(\.1)
        }
        // Under a filter, a collection with nothing of that kind is left out.
        return Array(tiles.filter { types.isEmpty || $0.count > 0 }.prefix(NextLibraryPage.collectionCount))
    }
}

/// One store per filter, made on first use and kept while the page lives, so switching back to a
/// filter shows it as last read.
@MainActor
final class NextLibraryStores {
    private let client: NextAPIClient
    private var stores: [NextContentFilter: NextLibraryStore] = [:]
    private var observer: NSObjectProtocol?

    init(client: NextAPIClient) {
        self.client = client
    }

    subscript(filter: NextContentFilter) -> NextLibraryStore {
        if let store = stores[filter] { return store }
        let store = NextLibraryStore(filter: filter, client: client)
        stores[filter] = store
        return store
    }

    /// Listens for item changes from anywhere in the app.
    func observeChanges() {
        guard observer == nil else { return }
        observer = NextItemChange.observe { [weak self] change in
            self?.stores.values.forEach { $0.apply(change) }
        }
    }

    /// Marks every store to be read again when next shown.
    func markStale() {
        stores.values.forEach { $0.isStale = true }
    }
}
