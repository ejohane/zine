import Foundation
import Observation

/// Home on the new API: what you have started, your open saves and the inbox, read-only.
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
    private(set) var filter = NextContentFilter.all

    private let client: NextAPIClient
    /// Bumped by each load so an older response never replaces a newer one.
    private var generation = 0

    init(client: NextAPIClient) {
        self.client = client
    }

    var cards: [NextCardItem] { NextHomeFeed.items(home: home, saves: saves, filter: filter) }
    var spreads: [NextSpread] { NextHomeFeed.spreads(cards) }
    var inboxCards: [NextCardItem] { Array(NextHomeFeed.inbox(inbox).prefix(16)) }
    /// The inbox rail shows under "All" once at least three things are waiting.
    var showsInboxRail: Bool { filter == .all && inboxCards.count >= 3 }

    /// Loads everything, keeping what is on screen until the new copy arrives. Home and the inbox
    /// are extras, as on the web: only a failure of the saves themselves fails the page.
    func load() async {
        generation += 1
        let ticket = generation
        let filter = filter
        if saves.isEmpty { phase = .loading }
        NextAPIClient.log("load \(ticket) started (filter \(filter), task cancelled: \(Task.isCancelled))")
        async let homeResult = Self.attempt { try await self.client.home() }
        async let inboxResult = Self.attempt { try await self.client.inbox() }
        let savesResult = await Self.attempt { try await self.client.openSaves(filter: filter) }
        let (home, inbox) = await (homeResult, inboxResult)
        NextAPIClient.log("load \(ticket) finished: saves \(savesResult.isSuccess), home \(home.isSuccess), inbox \(inbox.isSuccess)")
        guard ticket == generation else { return }
        if case let .success(value) = home { self.home = value }
        if case let .success(value) = inbox { self.inbox = value.items }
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

    func select(_ filter: NextContentFilter) async {
        guard filter != self.filter else { return }
        self.filter = filter
        saves = []
        nextCursor = nil
        generation += 1
        let ticket = generation
        phase = .loading
        let result = await Self.attempt { try await self.client.openSaves(filter: filter) }
        guard ticket == generation else { return }
        switch result {
        case let .success(page):
            saves = page.items
            nextCursor = page.nextCursor
            phase = .loaded
        case let .failure(error):
            phase = .failed(Self.message(error))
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
