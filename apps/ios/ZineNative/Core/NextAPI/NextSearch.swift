import Foundation
import Observation

// The Search page's calls, words and state. Two searches answer one query: `instant` (every word,
// as it is typed, names before text) fills the list at once; when it finds little, a search by
// meaning adds "Related" under it, never moving what is already there.

/// A save a search found, with why.
struct NextSearchHit: Decodable, Hashable, Identifiable, Sendable {
    /// Where the words were found, with a few words around them.
    struct Match: Decodable, Hashable, Sendable {
        var field: String
        var excerpt: String
    }

    var item: NextItem
    var matches: [Match]
    /// How close in meaning, on a semantic search.
    var score: Double?
    var id: String { item.id }

    private enum CodingKeys: String, CodingKey { case matches, score }

    init(item: NextItem, matches: [Match] = [], score: Double? = nil) {
        self.item = item
        self.matches = matches
        self.score = score
    }

    init(from decoder: Decoder) throws {
        item = try NextItem(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        matches = (try? c.decodeIfPresent(NextLossyArray<Match>.self, forKey: .matches))?.values ?? []
        score = (try? c.decodeIfPresent(Double.self, forKey: .score)) ?? nil
    }
}

struct NextSearchHits: Decodable, Sendable {
    var items: [NextSearchHit]
    var nextCursor: String?

    private enum CodingKeys: String, CodingKey { case items, nextCursor }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decode(NextLossyArray<NextSearchHit>.self, forKey: .items).values
        nextCursor = (try? c.decodeIfPresent(String.self, forKey: .nextCursor)) ?? nil
    }
}

/// Someone, or a show, channel or site, whose name a search starts.
enum NextSearchName: Hashable, Identifiable, Sendable {
    case person(NextPersonSummary)
    case creator(NextCreatorRecord)

    var id: String {
        switch self {
        case let .person(person): "person-\(person.id)"
        case let .creator(creator): "creator-\(creator.name)"
        }
    }

    var name: String {
        switch self {
        case let .person(person): person.name
        case let .creator(creator): creator.name
        }
    }
}

/// What narrows a search, as `POST /v1/items/search` reads it. The plain one is every save,
/// archived ones included.
struct NextSearchFilters: Encodable, Hashable, Sendable {
    var status = "saved"
    var archived: Bool?
    var types: [String]?
    var tags: [String]?
    var creator: String?
    var completed: Bool?
    var started: Bool?
}

extension NextAPIClient {
    enum SearchMode: String, Sendable { case instant, keyword, semantic }

    /// `POST /v1/items/search` over saves, archived ones included, with match evidence.
    func searchHits(
        _ text: String, mode: SearchMode, types: [String] = [], limit: Int = 30, cursor: String? = nil
    ) async throws -> NextSearchHits {
        try await searchHits(
            text, mode: mode, filters: NextSearchFilters(types: types.isEmpty ? nil : types), limit: limit, cursor: cursor)
    }

    func searchHits(
        _ text: String, mode: SearchMode, filters: NextSearchFilters, limit: Int = 30, cursor: String? = nil
    ) async throws -> NextSearchHits {
        struct Body: Encodable, Sendable {
            var query: String
            var match: String
            var filters: NextSearchFilters
            var limit: Int
            var cursor: String?
        }
        func ask(_ mode: SearchMode) async throws -> NextSearchHits {
            try await send("POST", "/v1/items/search", body: Body(
                query: text, match: mode.rawValue, filters: filters, limit: limit, cursor: cursor))
        }
        do {
            return try await ask(mode)
        } catch NextAPIError.service(let status, _, _, _) where mode == .instant && (status == 422 || status == 400) {
            // A server from before `instant`: whole words only.
            return try await ask(.keyword)
        }
    }

    /// The people and creators with names the search starts. Servers from before the lookup send
    /// something else or their usual first page, which the caller's own check leaves out.
    func searchNames(_ text: String) async -> [NextSearchName] {
        async let people: NextPeoplePage? = try? get("/v1/people", query: [
            URLQueryItem(name: "q", value: text), URLQueryItem(name: "limit", value: "10"),
        ])
        async let creators: NextCreatorList? = try? get("/v1/creators", query: [
            URLQueryItem(name: "q", value: text), URLQueryItem(name: "sort", value: "count"),
            URLQueryItem(name: "limit", value: "10"),
        ])
        return await NextSearchText.names(
            people: people?.people ?? [], creators: creators?.creators ?? [], query: text)
    }
}

enum NextSearchText {
    /// Words that say nothing on their own, as the server leaves them out.
    private static let filler: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "by", "for", "from", "in", "is", "it", "of", "on", "or", "that",
        "the", "this", "to", "with",
    ]

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func split(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The query's telling words, folded.
    static func words(_ query: String) -> [String] {
        let all = split(fold(query))
        let telling = all.filter { !filler.contains($0) }
        return telling.isEmpty ? all : telling
    }

    /// Whether every word asked starts a word of `name`.
    static func starts(_ name: String, _ query: String) -> Bool {
        let asked = split(fold(query)), words = split(fold(name))
        return !asked.isEmpty && asked.allSatisfy { part in words.contains { $0.hasPrefix(part) } }
    }

    /// People first, then creators no shown person already stands for ("Ben Thompson" the person
    /// covers the creators "Ben Thompson" and "Ben Thompson and John Gruber"). Names that begin
    /// with the search lead.
    static func names(
        people: [NextPersonSummary], creators: [NextCreatorRecord], query: String, limit: Int = 10
    ) -> [NextSearchName] {
        let people = people.filter { starts($0.name, query) }
        let creators = creators.filter { creator in
            starts(creator.name, query) && !people.contains { fold(creator.name).contains(fold($0.name)) }
        }
        let all = people.map(NextSearchName.person) + creators.map(NextSearchName.creator)
        let asked = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        let leading = all.filter { fold($0.name).hasPrefix(asked) }
        let rest = all.filter { !fold($0.name).hasPrefix(asked) }
        return Array((leading + rest).prefix(limit))
    }

    /// Why a save is in the results, when its title and creator do not already say: a few words of
    /// its text, or of your note. Nil when they do, or when there is only data to show.
    static func note(_ hit: NextSearchHit, query: String) -> String? {
        let row = NextLibraryRow(item: hit.item)
        let shown = split(fold([row.title, row.creator ?? ""].joined(separator: " ")))
        let missing = words(query).filter { word in !shown.contains { $0.hasPrefix(word) } }
        guard !missing.isEmpty else { return nil }
        let quotable = hit.matches.filter { place($0.field) != nil }
        guard let match = quotable.first(where: { match in
            let text = split(fold(match.excerpt))
            return missing.contains { word in text.contains { $0.hasPrefix(word) } }
        }) else { return nil }
        let all = match.excerpt.split(whereSeparator: \.isWhitespace).map(String.init)
        // Two short lines show it, so it starts just before the word.
        let hit = all.firstIndex { part in
            split(fold(part)).contains { word in missing.contains { word.hasPrefix($0) } }
        } ?? 0
        let start = max(0, hit - 3)
        let excerpt = (start > 0 ? "…" : "") + all[start...].joined(separator: " ")
        guard !excerpt.isEmpty, let place = place(match.field) else { return nil }
        return place.isEmpty ? excerpt : "\(place): \(excerpt)"
    }

    /// What an excerpt is from; empty when that needs no saying, nil for fields not to quote.
    private static func place(_ field: String) -> String? {
        switch field {
        case "summary", "description", "article": ""
        case "transcript": "Transcript"
        case "context", "annotation": "Your note"
        default: nil
        }
    }

    /// The parts of `text` where a word starts with a searched word.
    static func highlights(_ text: String, query: String) -> [Range<String.Index>] {
        let words = words(query)
        var ranges: [Range<String.Index>] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, range, _, _ in
            guard let word else { return }
            let folded = fold(word)
            if words.contains(where: { folded.hasPrefix($0) }) { ranges.append(range) }
        }
        return ranges
    }

    // MARK: Recent searches

    static let historyLimit = 6

    static func history(_ data: Data) -> [String] {
        (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    /// The history with `term` first, once.
    static func remember(_ term: String, in data: Data) -> Data {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return data }
        let kept = history(data).filter { $0.caseInsensitiveCompare(term) != .orderedSame }
        return (try? JSONEncoder().encode(Array(([term] + kept).prefix(historyLimit)))) ?? data
    }
}

/// The Search page's results for the words in its field.
@MainActor
@Observable
final class NextSearchStore {
    private(set) var hits: [NextSearchHit] = []
    private(set) var related: [NextSearchHit] = []
    private(set) var names: [NextSearchName] = []
    /// The words the lists above answer; nil before the first answer.
    private(set) var searched: String?
    private(set) var isSearching = false
    private(set) var isRelating = false
    private(set) var failure: String?
    private var cursor: String?
    /// The filter `searched` was asked with.
    private(set) var searchedFilter = NextContentFilter.all

    /// Below this many matches, a search by meaning looks for more.
    static let enough = 10
    static let relatedLimit = 8
    /// The most the server gives in one answer.
    static let mostRows = 50
    /// Meaning always finds something; less close than this is noise.
    static let closeEnough = 0.4

    private let client: NextAPIClient
    /// The waits for typing to settle: before the first search, and before the slower one.
    private let pause: Duration
    private let relatedPause: Duration

    init(client: NextAPIClient, pause: Duration = .milliseconds(150), relatedPause: Duration = .milliseconds(450)) {
        self.client = client
        self.pause = pause
        self.relatedPause = relatedPause
    }

    func clear() {
        hits = []
        related = []
        names = []
        searched = nil
        failure = nil
        cursor = nil
        isSearching = false
        isRelating = false
    }

    /// Answers `query`. Run in a task that a newer query cancels; what is shown stays until the
    /// new answer is here.
    func run(_ query: String, filter: NextContentFilter) async {
        guard !query.isEmpty else { return clear() }
        // The same search again, as something in it changed: keep as many rows, so the list stays put.
        let again = searched == query && searchedFilter == filter
        let count = again ? min(max(30, hits.count), Self.mostRows) : 30
        isSearching = true
        isRelating = false
        try? await Task.sleep(for: pause)
        guard !Task.isCancelled else { return }
        async let naming = filter == .all ? client.searchNames(query) : []
        do {
            let found = try await client.searchHits(query, mode: .instant, types: filter.types, limit: count)
            let named = await naming
            guard !Task.isCancelled else { return }
            if again, hits.count > Self.mostRows {
                // Longer than one answer: the rows after it stay as they are, and so does the way on.
                let fresh = Set(found.items.map(\.id))
                hits = found.items + hits.dropFirst(Self.mostRows).filter { !fresh.contains($0.id) }
            } else {
                hits = found.items
                cursor = found.nextCursor
            }
            names = named
            searchedFilter = filter
            if !again { related = [] }
            searched = query
            failure = nil
            isSearching = false
        } catch {
            guard !Task.isCancelled else { return }
            if again {
                isSearching = false
                return
            }
            clear()
            failure = NextAPIClient.describe(error)
            return
        }
        guard hits.count < Self.enough, query.count > 2 else { return related = [] }
        isRelating = true
        try? await Task.sleep(for: relatedPause)
        guard !Task.isCancelled else { return }
        // Only an extra: without it, the matches stand on their own.
        let close = (try? await client.searchHits(query, mode: .semantic, types: filter.types, limit: 20))?.items ?? []
        guard !Task.isCancelled else { return }
        let shown = Set(hits.map(\.id))
        related = Array(close.filter { !shown.contains($0.id) && ($0.score ?? 0) >= Self.closeEnough }.prefix(Self.relatedLimit))
        isRelating = false
    }

    func loadMore() async {
        guard let next = cursor, let query = searched else { return }
        cursor = nil
        guard let page = try? await client.searchHits(query, mode: .instant, types: searchedFilter.types, cursor: next) else {
            if searched == query, cursor == nil { cursor = next }
            return
        }
        guard searched == query else { return }
        let shown = Set(hits.map(\.id))
        hits += page.items.filter { !shown.contains($0.id) }
        cursor = page.nextCursor
    }
}
