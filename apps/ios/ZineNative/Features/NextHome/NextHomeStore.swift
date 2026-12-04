import Foundation
import Observation

/// One page of Home on the new API, for one filter: under "All" what you have started, your open
/// saves and the inbox; under a format filter only those saves. Read-only. Home keeps one store per
/// filter, so each page keeps its cards while you swipe between them.
@MainActor
@Observable
final class NextHomeStore {
    enum Phase: Equatable {
        case idle, loading, loaded
        case failed(String)
    }

    private(set) var phase = Phase.idle
    private(set) var home: NextHome?
    private(set) var saves: [NextItem] = []
    private(set) var inbox: [NextItem] = []
    private(set) var nextCursor: String?
    private(set) var isLoadingMore = false
    private(set) var loadMoreError: String?
    let filter: NextContentFilter

    private let client: NextAPIClient
    /// Bumped by each load so an older response never replaces a newer one.
    private var generation = 0
    /// Bumped by each read of `/v1/home` (a load's or a quiet re-read's), so an older Home never
    /// replaces a newer one.
    private var homeGeneration = 0
    /// Items dropped because they stopped being open saves (or stopped waiting), with the load
    /// generation at the time: a load that was already on its way must not bring them back.
    private var departed: [String: Int] = [:]
    @ObservationIgnored nonisolated(unsafe) private var observer: NSObjectProtocol?
    private let changes: NotificationCenter

    /// Listens for changes landed on the bookmark page (`NextItemChange`) from the start, so a
    /// card drops while you are still away from Home, not when Home appears again.
    init(client: NextAPIClient, filter: NextContentFilter = .all, changes: NotificationCenter = .default) {
        self.client = client
        self.filter = filter
        self.changes = changes
        observer = NextItemChange.observe(changes) { [weak self] change in self?.apply(change) }
    }

    deinit {
        if let observer { changes.removeObserver(observer) }
    }

    var cards: [NextCardItem] { NextHomeFeed.items(home: home, saves: saves, filter: filter) }
    var spreads: [NextSpread] { NextHomeFeed.spreads(cards) }
    /// The page top to bottom, from what has loaded and nothing else: under "All" with an edition,
    /// Home's sections then the rest of the saves; otherwise the saves in blocks with the rails.
    var elements: [NextHomeElement] {
        let start = NextPerf.isLogging ? NextPerf.now() : 0
        let elements = NextHomeFeed.page(home: home, saves: saves, inbox: inboxCards, filter: filter)
        // `-next-perf-log`: how long each (re)computation of the page takes, and how often it runs.
        if NextPerf.isLogging {
            NextPerf.event("home.elements", ms: NextPerf.now() - start, detail: "filter=\(filter) saves=\(saves.count)")
        }
        return elements
    }
    var inboxCards: [NextCardItem] { Array(NextHomeFeed.inbox(inbox).prefix(16)) }
    /// The inbox rail shows under "All" once at least three things are waiting.
    var showsInboxRail: Bool { filter == .all && inboxCards.count >= 3 }
    /// Old saves you never started, from Home's `missed` section. Only "All" loads Home.
    var missedCards: [NextCardItem] { filter == .all ? NextHomeFeed.missed(home: home) : [] }
    var missedTitle: String { NextHomeFeed.missedTitle(home: home) }
    /// The missed rail shows under "All" once at least three cards came back, as the inbox rail.
    var showsMissedRail: Bool { filter == .all && missedCards.count >= 3 }

    /// Loads the page, keeping what is on screen until the new copy arrives. Home and the inbox are
    /// extras, as on the web, fetched only under "All", which shows them: only a failure of the
    /// saves themselves fails the page.
    func load() async {
        generation += 1
        let ticket = generation
        if saves.isEmpty { phase = .loading }
        NextAPIClient.log("load \(ticket) started (filter \(filter), task cancelled: \(Task.isCancelled))")
        let extras = filter == .all
        if extras { homeGeneration += 1 }
        let homeTicket = homeGeneration
        async let homeResult: Result<NextHome, Error>? = extras ? Self.attempt { try await self.client.home() } : nil
        async let inboxResult: Result<NextItemPage, Error>? = extras
            ? Self.attempt { try await self.client.inbox() } : nil
        let savesResult = await Self.attempt { try await self.client.openSaves(filter: filter) }
        let (home, inbox) = await (homeResult, inboxResult)
        NextAPIClient.log("load \(ticket) finished: saves \(savesResult.isSuccess), home \(home?.isSuccess ?? false), inbox \(inbox?.isSuccess ?? false)")
        guard ticket == generation else { return }
        // A load asked for after a card was dropped has the server's word on it; one asked for
        // before must not bring it back.
        departed = departed.filter { $0.value >= ticket }
        if case let .success(value)? = home, homeTicket == homeGeneration { self.home = Self.without(departed, value) }
        if case let .success(value)? = inbox { self.inbox = value.items.filter { departed[$0.id] == nil } }
        switch savesResult {
        case let .success(page):
            saves = page.items.filter { departed[$0.id] == nil }
            nextCursor = page.nextCursor
            loadMoreError = nil
            phase = .loaded
        case let .failure(error):
            phase = saves.isEmpty ? .failed(Self.message(error)) : .loaded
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
        let result = await Self.attempt { try await self.client.openSaves(filter: self.filter, cursor: cursor) }
        guard ticket == generation else { return }
        switch result {
        case let .success(page):
            let known = Set(saves.map(\.id))
            saves += page.items.filter { !known.contains($0.id) && departed[$0.id] == nil }
            nextCursor = page.nextCursor
            loadMoreError = nil
        case let .failure(error):
            loadMoreError = Self.message(error)
        }
    }

    /// A change landed on the bookmark page. An item that is no longer an open save leaves Home's
    /// sections and the saves; one no longer waiting leaves the inbox. Every other card keeps its
    /// place. Re-inserting (un-finishing) is left to the next load. Under "All", Home is then read
    /// again quietly so the edition's next card can take the empty place.
    func apply(_ change: NextItemChange) {
        var removed = false
        if !change.isOpenSave {
            if saves.contains(where: { $0.id == change.id }) {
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
        guard removed, !change.isOpenSave else { return }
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
        guard case let .success(value) = await Self.attempt({ try await self.client.home() }),
              ticket == homeGeneration
        else { return }
        home = Self.without(departed, value)
    }

    private static func without(_ departed: [String: Int], _ home: NextHome) -> NextHome {
        guard !departed.isEmpty else { return home }
        var home = home
        for index in home.sections.indices {
            home.sections[index].cards.removeAll { departed[$0.id] != nil }
        }
        return home
    }

    private static func attempt<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    static func message(_ error: Error) -> String {
        if let error = error as? NextAPIError { return error.errorDescription ?? "Home could not be loaded." }
        if (error as? URLError)?.code == .notConnectedToInternet { return "You're offline." }
        return "Home could not be loaded. \(error.localizedDescription)"
    }
}

private extension Result {
    var isSuccess: Bool { if case .success = self { true } else { false } }
}
