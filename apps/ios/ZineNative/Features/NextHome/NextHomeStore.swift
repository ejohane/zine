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

    init(client: NextAPIClient, filter: NextContentFilter = .all) {
        self.client = client
        self.filter = filter
    }

    var cards: [NextCardItem] { NextHomeFeed.items(home: home, saves: saves, filter: filter) }
    var spreads: [NextSpread] { NextHomeFeed.spreads(cards) }
    /// The page top to bottom, from what has loaded and nothing else: under "All" with an edition,
    /// Home's sections then the rest of the saves; otherwise the saves in blocks with the rails.
    var elements: [NextHomeElement] {
        NextHomeFeed.page(home: home, saves: saves, inbox: inboxCards, filter: filter)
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
        async let homeResult: Result<NextHome, Error>? = extras ? Self.attempt { try await self.client.home() } : nil
        async let inboxResult: Result<NextItemPage, Error>? = extras
            ? Self.attempt { try await self.client.inbox() } : nil
        let savesResult = await Self.attempt { try await self.client.openSaves(filter: filter) }
        let (home, inbox) = await (homeResult, inboxResult)
        NextAPIClient.log("load \(ticket) finished: saves \(savesResult.isSuccess), home \(home?.isSuccess ?? false), inbox \(inbox?.isSuccess ?? false)")
        guard ticket == generation else { return }
        if case let .success(value)? = home { self.home = value }
        if case let .success(value)? = inbox { self.inbox = value.items }
        switch savesResult {
        case let .success(page):
            saves = page.items
            nextCursor = page.nextCursor
            loadMoreError = nil
            phase = .loaded
        case let .failure(error):
            phase = saves.isEmpty ? .failed(Self.message(error)) : .loaded
        }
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
            saves += page.items.filter { !known.contains($0.id) }
            nextCursor = page.nextCursor
            loadMoreError = nil
        case let .failure(error):
            loadMoreError = Self.message(error)
        }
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
