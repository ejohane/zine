import Foundation

// Who they talk to (`apps/api/docs/people.md`, "Who they talk to"): who a person keeps having
// conversations with (guest spots, co-hosted shows, titles naming them together), the hosts who
// keep having them on, and people to follow explained through people you already follow.
// Every field is optional or defaulted, so an older server never breaks decoding.

/// Someone on the other end of a person's conversations. `personId` is set when they are in
/// your People, so their page can open.
struct NextPersonConnection: Decodable, Hashable, Identifiable, Sendable {
    var personId: String?
    var name: String
    var imageUrl: String?
    var count: Int?
    /// `hosted`, `cohost`, `together`.
    var kinds: [String]?
    var shows: [String]?
    var following: Bool?
    /// The first conversation, ISO 8601.
    var since: String?

    var id: String { personId ?? "name:" + name }
    var isFollowed: Bool { following ?? false }
}

/// Someone to follow, through people you follow, with why in plain words.
struct NextPersonSuggestion: Decodable, Hashable, Identifiable, Sendable {
    var personId: String?
    var name: String
    var imageUrl: String?
    var reason: String?
    /// The people you follow it comes through.
    var ties: [String]?

    var id: String { personId ?? "name:" + name }
}

/// `GET /v1/people/{personId}/connections`.
struct NextPersonConnections: Decodable, Sendable {
    var conversations: Int?
    var people: [NextPersonConnection]?
    var hosts: [NextPersonConnection]?
    var suggestions: [NextPersonSuggestion]?

    var isEmpty: Bool {
        (people ?? []).isEmpty && (hosts ?? []).isEmpty && (suggestions ?? []).isEmpty
    }
}

/// `GET /v1/people/suggestions`.
struct NextPeopleSuggestions: Decodable, Sendable {
    var suggestions: [NextPersonSuggestion]?
}

extension NextAPIClient {
    func personConnections(id: String) async throws -> NextPersonConnections {
        try await get("/v1/people/" + Self.pathSegment(id) + "/connections")
    }

    /// At most ten, across everyone you follow.
    func peopleSuggestions() async throws -> [NextPersonSuggestion] {
        let answer: NextPeopleSuggestions = try await fetchKeeping(.suggestions, "/v1/people/suggestions")
        return answer.suggestions ?? []
    }
}

extension NextPeopleText {
    /// "4 conversations since 2023 · host", "Co-host of No Priors".
    static func connectionLine(_ connection: NextPersonConnection, host: Bool = false) -> String {
        let count = connection.count ?? 0
        var parts: [String] = []
        if (connection.kinds ?? []) == ["cohost"], let show = connection.shows?.first {
            parts.append("Co-host of " + show)
        } else {
            var line = count == 1 ? "1 conversation" : "\(count) conversations"
            if let since = connection.since, let date = date(since) {
                line += " since " + String(Calendar.current.component(.year, from: date))
            }
            parts.append(line)
        }
        if host { parts.append("host") }
        return parts.joined(separator: " · ")
    }
}
