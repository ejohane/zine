import Foundation
import Observation

/// One page of Home on the new API, for one filter: under "All" what you have started, your open
/// saves and the inbox; under a format filter only those saves. Read-only. Home keeps one store per
/// filter, so each page keeps its cards while you swipe between them.
///
/// Cache first: with a `NextHomeCache`, a store starts with the page as last seen (`phase` is then
/// `.loaded` at once, `fetchedAt` nil) and `load` refreshes it behind the cards. Each answer is
/// applied as it arrives, the page's `elements` are laid out once per change of what they are made
/// of, and an answer equal to what is shown publishes nothing.
@MainActor
@Observable
final class NextHomeStore {
    enum Phase: Equatable {
        case idle, loading, loaded
        case failed(String)
    }

    /// How long a page counts as fresh: Home reads it again when it appears, or the app returns
    /// to the foreground, only after this long.
    nonisolated static let freshness: TimeInterval = 60

    private(set) var phase = Phase.idle
    private(set) var home: NextHome?
    private(set) var saves: [NextItem] = []
    private(set) var inbox: [NextItem] = []
    private(set) var nextCursor: String?
    private(set) var isLoadingMore = false
    private(set) var loadMoreError: String?
    /// The page top to bottom, from what has loaded and nothing else: under "All" with an edition,
    /// Home's sections then the rest of the saves; otherwise the saves in blocks with the rails.
    /// Laid out when what it is made of changes, never when a view reads it.
    private(set) var elements: [NextHomeElement] = []
    /// Counts changes of `elements` after the first layout, for the view to animate them by.
    private(set) var layoutRevision = 0
    /// The inbox rail's cards (at most `NextHomeFeed.inboxRailLimit`).
    private(set) var inboxCards: [NextCardItem] = []
    /// Counts requests for this filter's page to scroll back to its top (a second tap on the Home
    /// tab while the page is shown). The page reads only this, so a request redraws nothing else.
    private(set) var scrollToTopRequests = 0
    /// When this process last had the server's answer; nil while the page shows only its cached
    /// copy, or nothing.
    @ObservationIgnored private(set) var fetchedAt: Date?
    let filter: NextContentFilter
    /// A format page's sort and whether it shows finished and archived saves (the filter button).
    /// Kept while the app runs; "All" always has the standard ones. Only the standard page is
    /// cached.
    private(set) var options = NextHomeListOptions.standard

    private let client: NextAPIClient
    private let cache: NextHomeCache?
    /// Bumped by each load so an older response never replaces a newer one.
    @ObservationIgnored private var generation = 0
    /// Bumped by each read of `/v1/home` (a load's or a quiet re-read's), so an older Home never
    /// replaces a newer one.
    @ObservationIgnored private var homeGeneration = 0
    /// Items dropped because they stopped being open saves (or stopped waiting), with the load
    /// generation at the time: a load that was already on its way must not bring them back.
    @ObservationIgnored private var departed: [String: Int] = [:]
    /// Whether the inbox's answer is known (loaded, cached or failed). Until it is, and when Home's
    /// counts say the rail will show, the page keeps the rail's place.
    @ObservationIgnored private var inboxKnown = false
    /// The load on its way: another load asked for meanwhile waits for it instead of sending the
    /// same requests again.
    @ObservationIgnored private var inFlight: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var observer: NSObjectProtocol?
    private let changes: NotificationCenter

    /// Listens for changes landed on the bookmark page (`NextItemChange`) from the start, so a
    /// card drops while you are still away from Home, not when Home appears again.
    init(
        client: NextAPIClient, filter: NextContentFilter = .all, changes: NotificationCenter = .default,
        cache: NextHomeCache? = nil
    ) {
        self.client = client
        self.filter = filter
        self.changes = changes
        self.cache = cache
        inboxKnown = filter != .all
        if let snapshot = cache?.snapshot(for: filter) {
            home = snapshot.home
            saves = snapshot.saves.items
            nextCursor = snapshot.saves.nextCursor
            inbox = snapshot.inbox?.items ?? []
            inboxKnown = inboxKnown || snapshot.inbox != nil
            inboxCards = NextHomeFeed.inboxRail(inbox)
            elements = snapshot.elements
            phase = .loaded
        }
        observer = NextItemChange.observe(changes) { [weak self] change in self?.apply(change) }
    }

    deinit {
        if let observer { changes.removeObserver(observer) }
    }

    var cards: [NextCardItem] { NextHomeFeed.items(home: home, saves: saves, filter: filter, options: options) }
    var spreads: [NextSpread] { NextHomeFeed.spreads(cards) }
    /// The inbox rail shows under "All" once at least three things are waiting.
    var showsInboxRail: Bool { filter == .all && inboxCards.count >= 3 }
    /// Old saves you never started, from Home's `missed` section. Only "All" loads Home.
    var missedCards: [NextCardItem] { filter == .all ? NextHomeFeed.missed(home: home) : [] }
    var missedTitle: String { NextHomeFeed.missedTitle(home: home) }
    /// The missed rail shows under "All" once at least three cards came back, as the inbox rail.
    var showsMissedRail: Bool { filter == .all && missedCards.count >= 3 }

    /// Whether the page should be read again: never read in this process, or read longer than
    /// `maxAge` ago. A load on its way counts as fresh.
    /// Asks the page to scroll back to its top (see `scrollToTopRequests`).
    func requestScrollToTop() {
        scrollToTopRequests += 1
    }

    func needsRefresh(maxAge: TimeInterval = freshness, now: Date = Date()) -> Bool {
        guard inFlight == nil else { return false }
        guard let fetchedAt else { return true }
        return now.timeIntervalSince(fetchedAt) > maxAge
    }

    /// Reads the page again if it is older than `maxAge`, quietly: what is shown stays until the
    /// answers arrive.
    func revalidate(maxAge: TimeInterval = freshness) async {
        if needsRefresh(maxAge: maxAge) {
            await load()
        } else if let inFlight {
            await inFlight.value
        }
    }

    /// Loads the page, keeping what is on screen until the new copy arrives. Home and the inbox are
    /// extras, as on the web, fetched only under "All", which shows them: only a failure of the
    /// saves themselves fails the page. Asked for while a load is on its way, it waits for that one.
    func load() async {
        if let inFlight {
            await inFlight.value
            return
        }
        let task = Task { await self.fetch() }
        inFlight = task
        await task.value
        if inFlight == task { inFlight = nil }
    }

    /// Lists a format page another way: the cards go, a spinner shows and the page is read again
    /// with the new options. A load or a next page on its way for the old ones is dropped.
    func setOptions(_ new: NextHomeListOptions) {
        guard filter != .all, new != options else { return }
        options = new
        generation += 1
        inFlight = nil
        fetchedAt = nil
        departed = [:]
        saves = []
        nextCursor = nil
        loadMoreError = nil
        phase = .loading
        rebuild()
        Task { await self.load() }
    }

    private enum Part: Sendable {
        case home(Result<NextResponse<NextHome>, Error>)
        case inbox(Result<NextResponse<NextItemPage>, Error>)
        case saves(Result<NextResponse<NextItemPage>, Error>)
    }

    /// The three requests in parallel, each applied as it arrives. "All" shows once Home has
    /// answered and either it has an edition (its sections lead the page; the saves fill the tail
    /// below when they come) or the saves have answered too, so the page is never laid out twice
    /// in different shapes. A format filter shows with its saves.
    private func fetch() async {
        generation += 1
        let ticket = generation
        if phase != .loaded { phase = .loading }
        NextAPIClient.log("load \(ticket) started (filter \(filter), task cancelled: \(Task.isCancelled))")
        let extras = filter == .all
        if extras { homeGeneration += 1 }
        let homeTicket = homeGeneration
        let client = client, filter = filter, options = options
        var homeAnswered = !extras, savesAnswered = false
        var savesFailure: Error?
        await withTaskGroup(of: Part.self) { group in
            group.addTask { .saves(await Self.attempt { try await client.openSavesResponse(filter: filter, options: options) }) }
            if extras {
                group.addTask { .home(await Self.attempt { try await client.homeResponse() }) }
                group.addTask { .inbox(await Self.attempt { try await client.inboxResponse() }) }
            }
            for await part in group {
                guard ticket == generation else { continue }
                // A load asked for after a card was dropped has the server's word on it; one asked
                // for before must not bring it back.
                let blocked = Set(departed.filter { $0.value >= ticket }.keys)
                switch part {
                case let .home(result):
                    homeAnswered = true
                    if case let .success(response) = result, homeTicket == homeGeneration {
                        let value = Self.without(blocked, response.value)
                        if home != value { home = value }
                        cache?.store(home: value, data: response.data, excluding: blocked)
                    }
                case let .inbox(result):
                    inboxKnown = true
                    if case let .success(response) = result {
                        let items = response.value.items.filter { !blocked.contains($0.id) }
                        if inbox != items { inbox = items }
                        cache?.store(.inbox, page: NextItemPage(items: items, nextCursor: response.value.nextCursor),
                                     data: response.data, excluding: blocked)
                    }
                case let .saves(result):
                    savesAnswered = true
                    switch result {
                    case let .success(response):
                        let items = response.value.items.filter { !blocked.contains($0.id) }
                        if saves != items { saves = items }
                        if nextCursor != response.value.nextCursor { nextCursor = response.value.nextCursor }
                        if loadMoreError != nil { loadMoreError = nil }
                        if options.isStandard {
                            cache?.store(.saves(filter), page: NextItemPage(items: items, nextCursor: response.value.nextCursor),
                                         data: response.data, excluding: blocked)
                        }
                    case let .failure(error):
                        savesFailure = error
                    }
                }
                rebuild()
                let hasEdition = home?.sections.contains { $0.kind == "collection" } ?? false
                if phase != .loaded, homeAnswered, savesAnswered || hasEdition,
                   savesFailure == nil || hasEdition || !saves.isEmpty {
                    phase = .loaded
                }
            }
        }
        NextAPIClient.log("load \(ticket) finished (filter \(filter)): saves \(savesFailure == nil)")
        guard ticket == generation else { return }
        departed = departed.filter { $0.value >= ticket }
        if phase != .loaded {
            phase = savesFailure.map { .failed(Self.message($0)) } ?? .loaded
        }
        if savesFailure == nil { fetchedAt = Date() }
        // Books are grouped by reading state but come in the order they were saved: one being read
        // may be on a later page, and belongs at the top.
        if filter == .books {
            var asked: String?
            while ticket == generation, let cursor = nextCursor, cursor != asked {
                asked = cursor
                await loadMore()
            }
        }
        // `-next-perf-log`: Home's launch interval waits for "All" and its neighbour.
        NextPerf.complete("launch.home.loaded", part: "store.\(filter)")
    }

    /// The next page of saves, when there is one.
    func loadMore() async {
        guard let cursor = nextCursor, !isLoadingMore, phase == .loaded else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let ticket = generation
        let result = await Self.attempt { try await self.client.openSaves(filter: self.filter, options: self.options, cursor: cursor) }
        guard ticket == generation else { return }
        switch result {
        case let .success(page):
            let known = Set(saves.map(\.id))
            saves += page.items.filter { !known.contains($0.id) && departed[$0.id] == nil }
            nextCursor = page.nextCursor
            loadMoreError = nil
            rebuild()
        case let .failure(error):
            loadMoreError = Self.message(error)
        }
    }

    /// A change landed on the bookmark page. An item that is no longer an open save leaves Home's
    /// sections and the saves; one no longer waiting leaves the inbox. Every other card keeps its
    /// place. Re-inserting (un-finishing) is left to the next load. Under "All", Home is then read
    /// again quietly so the edition's next card can take the empty place. (The cache takes the
    /// item out of its copies itself, on the same notification.)
    func apply(_ change: NextItemChange) {
        var removed = false
        // A book moved between want to read and reading stays on the page in another section:
        // read it again when Home is next shown.
        if filter == .books { fetchedAt = nil }
        // A format page showing finished or archived saves keeps one that was just finished or
        // archived (its card shows that on the next read).
        let stays = filter != .all && options.keeps(change)
        if !change.isOpenSave {
            if !stays, saves.contains(where: { $0.id == change.id }) {
                saves.removeAll { $0.id == change.id }
                removed = true
            }
            if var home, home.sections.contains(where: { $0.cards.contains { $0.id == change.id } }) {
                for index in home.sections.indices {
                    home.sections[index].cards.removeAll { $0.id == change.id }
                }
                self.home = home
                removed = true
            }
        }
        if !change.isWaitingInInbox, inbox.contains(where: { $0.id == change.id }) {
            inbox.removeAll { $0.id == change.id }
            removed = true
        }
        guard removed else { return }
        rebuild()
        guard !change.isOpenSave, !stays else { return }
        departed[change.id] = generation
        if filter == .all, home != nil {
            Task { await self.refreshHome() }
        }
    }

    /// Reads `/v1/home` again and nothing else: no loading state, the cards on screen stay until
    /// the answer arrives, and an answer older than another Home read is dropped. A failure keeps
    /// what is shown.
    func refreshHome() async {
        guard filter == .all else { return }
        homeGeneration += 1
        let ticket = homeGeneration
        let client = client
        guard case let .success(response) = await Self.attempt({ try await client.homeResponse() }),
              ticket == homeGeneration
        else { return }
        let blocked = Set(departed.keys)
        let value = Self.without(blocked, response.value)
        cache?.store(home: value, data: response.data, excluding: blocked)
        guard home != value else { return }
        home = value
        rebuild()
    }

    /// Lays the page out again from what has loaded; publishes only what changed.
    private func rebuild() {
        let start = NextPerf.isLogging ? NextPerf.now() : 0
        let rail = filter == .all ? NextHomeFeed.inboxRail(inbox) : []
        if rail != inboxCards { inboxCards = rail }
        let reserves = filter == .all && !inboxKnown && (home?.counts?.inbox ?? 0) >= NextHomeFeed.railMinimum
        let laidOut = NextHomeFeed.page(
            home: home, saves: saves, inbox: rail, filter: filter, reservesInbox: reserves, options: options)
        let changed = laidOut != elements
        if changed {
            elements = laidOut
            layoutRevision += 1
        }
        // `-next-perf-log`: how long each layout of the page takes, and how often it runs.
        if NextPerf.isLogging {
            NextPerf.event("home.elements", ms: NextPerf.now() - start,
                           detail: "filter=\(filter) saves=\(saves.count) changed=\(changed)")
        }
    }

    private static func without(_ departed: Set<String>, _ home: NextHome) -> NextHome {
        guard !departed.isEmpty else { return home }
        var home = home
        for index in home.sections.indices {
            home.sections[index].cards.removeAll { departed.contains($0.id) }
        }
        return home
    }

    private nonisolated static func attempt<T: Sendable>(
        _ work: @Sendable () async throws -> T
    ) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    static func message(_ error: Error) -> String {
        if let error = error as? NextAPIError { return error.errorDescription ?? "Home could not be loaded." }
        if (error as? URLError)?.code == .notConnectedToInternet { return "You're offline." }
        return "Home could not be loaded. \(error.localizedDescription)"
    }
}

/// Home's stores, one per filter, made once on first use. A view that is made again (every
/// time the app's shell redraws) gets a new holder that is thrown away unused, so no extra stores
/// are made and no extra listeners registered.
@MainActor
final class NextHomeStores {
    private let make: () -> [NextContentFilter: NextHomeStore]
    private var made: [NextContentFilter: NextHomeStore]?

    init(client: NextAPIClient, cache: NextHomeCache? = nil) {
        make = {
            Dictionary(uniqueKeysWithValues: NextContentFilter.home.map {
                ($0, NextHomeStore(client: client, filter: $0, cache: cache))
            })
        }
    }

    var byFilter: [NextContentFilter: NextHomeStore] {
        if let made { return made }
        let stores = make()
        made = stores
        return stores
    }

    subscript(filter: NextContentFilter) -> NextHomeStore? { byFilter[filter] }
}
