import Foundation
import Observation

/// `GET /v1/home/mood`: where the swipes so far have led.
struct NextHomeMood: Decodable, Hashable, Sendable {
    /// Every unfinished save of the type, and how many are still in the running.
    var total: Int
    var left: Int
    /// What the ones left share: "Videos", "Over an hour", a topic.
    var leaning: [String]
    /// The card to swipe now, and the one each answer would bring.
    var card: NextHomeCard?
    var onLike: NextHomeCard?
    var onPass: NextHomeCard?
    /// Once only a few are left, those, best match first, and what was liked on the way.
    var finalists: [NextHomeCard]
    var liked: [NextHomeCard]
}

/// One answer in the deck.
struct NextHomeSwipe: Equatable, Sendable {
    let id: String
    let liked: Bool
    /// The card as it was shown, to go back to; nil for one passed over unseen.
    let item: NextCardItem?

    var value: String { "\(id):\(liked ? "like" : "pass")" }
}

extension NextAPIClient {
    /// The API keeps nothing between swipes: each read sends them all, and leaving the last one
    /// out goes back a step. `seed` chooses the deck.
    func mood(filter: NextContentFilter, seed: Int, swipes: [NextHomeSwipe]) async throws -> NextHomeMood {
        var query = [URLQueryItem(name: "seed", value: String(seed))]
        if !filter.types.isEmpty { query.append(URLQueryItem(name: "type", value: filter.types.joined(separator: ","))) }
        if !swipes.isEmpty { query.append(URLQueryItem(name: "swipes", value: swipes.map(\.value).joined(separator: ","))) }
        return try await get("/v1/home/mood", query: query)
    }
}

/// "Pick for me" for one type: a deck of unfinished saves to swipe, right for "more like this" and
/// left for "not this", until a few that fit the mood are left (Erik, 26 Dec 2026).
@MainActor
@Observable
final class NextHomePick: Identifiable {
    enum Phase: Equatable {
        case loading
        /// A card to swipe.
        case asking(NextCardItem)
        /// Few enough left to choose from, best match first, and what was swiped right.
        case found([NextCardItem], liked: [NextCardItem])
        /// Nothing unfinished of this type.
        case empty
        case failed(String)
    }

    /// The most swipes the API takes.
    nonisolated static let swipeLimit = 60
    /// Saves this version cannot draw are passed over, at most this many in a row.
    nonisolated private static let tries = 5
    /// How long a deck left half way is still there to come back to (one may open a pick, find
    /// it is not the one, and return).
    nonisolated static let keeps: TimeInterval = 10 * 60

    let filter: NextContentFilter
    private(set) var phase = Phase.loading
    private(set) var swipes: [NextHomeSwipe] = []
    /// What the API last said, for the swipes it was asked about.
    private(set) var mood: NextHomeMood?
    /// The card under the top one, by how the top one is answered; nil until known.
    private(set) var nextIfLiked: NextCardItem?
    private(set) var nextIfPassed: NextCardItem?

    @ObservationIgnored private(set) var seed: Int
    @ObservationIgnored private var lastUsed: Date?
    /// The latest read; an earlier one's answer is dropped.
    @ObservationIgnored private var read = 0
    @ObservationIgnored private let newSeed: () -> Int
    private let client: NextAPIClient

    init(
        client: NextAPIClient, filter: NextContentFilter,
        newSeed: @escaping () -> Int = { Int.random(in: 0...999_999) }
    ) {
        self.client = client
        self.filter = filter
        self.newSeed = newSeed
        seed = newSeed()
    }

    var canUndo: Bool { swipes.contains { $0.item != nil } }

    /// The sheet opened: the deck goes on if it was left a moment ago, else a new one starts.
    func open(now: Date = Date()) async {
        if let lastUsed, now.timeIntervalSince(lastUsed) < Self.keeps, !swipes.isEmpty {
            // Read again: something in it may have been finished meanwhile.
            self.lastUsed = now
            await load()
        } else {
            await startOver(now: now)
        }
    }

    func startOver(now: Date = Date()) async {
        lastUsed = now
        seed = newSeed()
        swipes = []
        mood = nil
        clearNext()
        phase = .loading
        await load()
    }

    /// Answers the card on top and reads what that leads to.
    func swipe(_ item: NextCardItem, liked: Bool, now: Date = Date()) async {
        guard take(item, liked: liked, now: now) else { return }
        await load()
    }

    /// The part of a swipe that needs no answer: the next card is on top at once when it is
    /// already known. `load` must follow. False, and nothing done, for a card no longer on top.
    @discardableResult
    func take(_ item: NextCardItem, liked: Bool, now: Date = Date()) -> Bool {
        guard case let .asking(top) = phase, top.id == item.id else { return false }
        lastUsed = now
        swipes.append(NextHomeSwipe(id: item.id, liked: liked, item: item))
        phase = (liked ? nextIfLiked : nextIfPassed).map(Phase.asking) ?? .loading
        clearNext()
        return true
    }

    /// Takes the last answer back and shows its card again.
    func undo(now: Date = Date()) async {
        guard canUndo else { return }
        lastUsed = now
        while let last = swipes.popLast() {
            guard let item = last.item else { continue }
            phase = .asking(item)
            break
        }
        clearNext()
        await load()
    }

    /// Reads where the swipes have led. What is on screen stays meanwhile.
    func load() async {
        read += 1
        let reading = read
        do {
            for _ in 0..<Self.tries {
                let answer = try await client.mood(filter: filter, seed: seed, swipes: swipes)
                guard reading == read else { return }
                guard let card = answer.card, swipes.count < Self.swipeLimit else {
                    settle(answer)
                    return
                }
                guard let item = NextCardItem(card) else {
                    swipes.append(NextHomeSwipe(id: card.id, liked: false, item: nil))
                    continue
                }
                mood = answer
                nextIfLiked = answer.onLike.flatMap(NextCardItem.init)
                nextIfPassed = answer.onPass.flatMap(NextCardItem.init)
                // The same card keeps its view: a finger may already be on it.
                if case let .asking(top) = phase, top.id == item.id { return }
                phase = .asking(item)
                return
            }
            phase = .empty
        } catch {
            guard reading == read else { return }
            phase = .failed(NextHomeStore.message(error))
        }
    }

    private func settle(_ answer: NextHomeMood) {
        mood = answer
        clearNext()
        let found = answer.finalists.compactMap(NextCardItem.init)
        let liked = answer.liked.compactMap(NextCardItem.init)
        phase = found.isEmpty && liked.isEmpty ? .empty : .found(found, liked: liked)
    }

    private func clearNext() {
        nextIfLiked = nil
        nextIfPassed = nil
    }

    // MARK: Words

    /// Under the title: how to answer, then how far the deck has narrowed and to what.
    var summary: String { summaries[0] }

    /// The same line, then shorter ones for where it does not fit, each a trait less.
    var summaries: [String] {
        guard let mood else { return [""] }
        let narrowed = { (start: String) in
            (0...mood.leaning.count).reversed().map { count in
                ([start] + mood.leaning.prefix(count)).joined(separator: " · ")
            }
        }
        switch phase {
        case .empty, .failed: return [""]
        case .found: return swipes.isEmpty ? ["All that's unfinished"] : narrowed("Your best matches")
        case .loading, .asking:
            guard !swipes.isEmpty else { return ["\(mood.total) unfinished. In the mood for this one?"] }
            return narrowed("\(mood.left) left")
        }
    }

    var emptyMessage: String { "No unfinished \(Self.noun(filter)) to pick from." }

    private static func noun(_ filter: NextContentFilter) -> String {
        switch filter {
        case .all: "saves"
        case .videos: "videos"
        case .podcasts: "podcasts"
        case .articles: "articles"
        case .posts: "posts"
        case .books: "books"
        }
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
