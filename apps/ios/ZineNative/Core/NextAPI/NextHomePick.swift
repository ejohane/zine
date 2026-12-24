import Foundation
import Observation

/// `GET /v1/home/pick`: one unfinished save, or none, and how many it was picked from.
struct NextHomePickAnswer: Decodable, Hashable, Sendable {
    var card: NextHomeCard?
    var total: Int
}

extension NextAPIClient {
    /// One open save at random from a filter's formats ("All": from everything), never a finished
    /// or archived one. `seen`: what was already shown, oldest first, which comes round again only
    /// once everything has been shown.
    func pickForMe(filter: NextContentFilter, seen: [String]) async throws -> NextHomePickAnswer {
        var query: [URLQueryItem] = []
        if !filter.types.isEmpty { query.append(URLQueryItem(name: "type", value: filter.types.joined(separator: ","))) }
        if !seen.isEmpty { query.append(URLQueryItem(name: "seen", value: seen.joined(separator: ","))) }
        return try await get("/v1/home/pick", query: query)
    }
}

/// "Pick for me" for one of Home's filters (Erik, 24 Dec 2026: one thing I haven't read, watched or
/// listened to, from the category I choose). Remembers what it showed while the app runs, so
/// picking again brings something new until everything has had its turn.
@MainActor
@Observable
final class NextHomePick: Identifiable {
    enum Phase: Equatable {
        case loading
        case picked(NextCardItem)
        /// Nothing unfinished in this category.
        case empty
        case failed(String)
    }

    /// The most ids the API takes in `seen`.
    nonisolated static let seenLimit = 100
    /// Saves this version cannot draw are passed over, at most this many in a row.
    nonisolated private static let tries = 3

    let filter: NextContentFilter
    private(set) var phase = Phase.loading
    /// How many unfinished saves the category holds.
    private(set) var total = 0
    /// A pick is on its way; the last one stays on screen meanwhile.
    private(set) var isPicking = false
    /// What was shown, oldest first.
    @ObservationIgnored private(set) var seen: [String] = []
    private let client: NextAPIClient

    init(client: NextAPIClient, filter: NextContentFilter) {
        self.client = client
        self.filter = filter
    }

    /// Whether picking again could bring something else.
    var canPickAgain: Bool { total > 1 }

    /// Picks one. Asked again while a pick is on its way, it does nothing.
    func pick() async {
        guard !isPicking else { return }
        isPicking = true
        defer { isPicking = false }
        do {
            for _ in 0..<Self.tries {
                let answer = try await client.pickForMe(filter: filter, seen: seen)
                total = answer.total
                guard let card = answer.card else { break }
                remember(card.id)
                if let item = NextCardItem(card) {
                    phase = .picked(item)
                    return
                }
            }
            phase = .empty
        } catch {
            phase = .failed(NextHomeStore.message(error))
        }
    }

    private func remember(_ id: String) {
        seen.removeAll { $0 == id }
        seen.append(id)
        if seen.count > Self.seenLimit { seen.removeFirst(seen.count - Self.seenLimit) }
    }

    // MARK: Words

    /// Under the title: what it was picked from.
    var summary: String {
        switch phase {
        case .loading, .empty, .failed: ""
        case .picked:
            total <= 1 ? "The only unfinished \(Self.noun(filter, count: 1))"
                : "From \(total) unfinished \(Self.noun(filter, count: total))"
        }
    }

    var emptyMessage: String { "No unfinished \(Self.noun(filter, count: 0)) to pick from." }

    static func noun(_ filter: NextContentFilter, count: Int) -> String {
        let one = switch filter {
        case .all: "save"
        case .videos: "video"
        case .podcasts: "podcast"
        case .articles: "article"
        case .posts: "post"
        case .books: "book"
        }
        return count == 1 ? one : one + "s"
    }

    /// The button that opens a pick: what you do with it, or go on doing.
    static func openTitle(_ item: NextCardItem) -> String {
        let started = (item.progress ?? 0) > 0
        return switch item.kind {
        case .video: started ? "Keep watching" : "Watch"
        case .podcast: started ? "Keep listening" : "Listen"
        case .article, .post: started ? "Keep reading" : "Read"
        }
    }
}

/// One `NextHomePick` per filter, made when first asked for and kept while Home lives.
@MainActor
final class NextHomePicks {
    private let client: NextAPIClient
    private var made: [NextContentFilter: NextHomePick] = [:]

    init(client: NextAPIClient) { self.client = client }

    subscript(filter: NextContentFilter) -> NextHomePick {
        if let pick = made[filter] { return pick }
        let pick = NextHomePick(client: client, filter: filter)
        made[filter] = pick
        return pick
    }
}
