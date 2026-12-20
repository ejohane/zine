import Foundation

// MARK: Making the rounds

/// Someone making the rounds (`rounds` in `GET /v1/people/lately`, docs/people.md "Making the
/// rounds"): a guest on three or more shows within ten days, shown as one card with why, the two
/// most different episodes (each with a line on what sets it apart) and the rest folded.
struct NextLatelyRound: Decodable, Hashable, Identifiable, Sendable {
    /// One of the two episodes to start with: a Lately entry and Claude's line on it.
    struct Pick: Decodable, Hashable, Identifiable, Sendable {
        var entry: NextLatelyEntry
        /// What is different about it; nil before it is worked out, or without Claude.
        var why: String?

        var id: String { entry.id }

        private enum CodingKeys: String, CodingKey { case why }

        /// The server sends the entry's own fields with `why` beside them.
        init(from decoder: Decoder) throws {
            entry = try NextLatelyEntry(from: decoder)
            why = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .why)
        }
    }

    var personId: String
    var name: String
    var imageUrl: String?
    var showCount: Int
    var days: Int
    /// "around his new book", or nil.
    var reason: String?
    var picks: [Pick]
    var rest: [NextLatelyEntry]
    /// The stories the rest repeat, or nil.
    var sameGround: String?

    var id: String { personId }

    /// Every episode, picks first: for the strip of show pictures.
    var episodes: [NextLatelyEntry] { picks.map(\.entry) + rest }
}

/// A Home pick for someone on the rounds: how many shows.
struct NextLatelyPickRounds: Decodable, Hashable, Sendable {
    var showCount: Int
}

extension NextPeopleText {
    /// "5 shows in 9 days, around his new book".
    static func roundsLine(_ round: NextLatelyRound) -> String {
        let span = round.days <= 1 ? "a day" : "\(round.days) days"
        let line = "\(round.showCount) shows in \(span)"
        guard let reason = round.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty else {
            return line
        }
        return "\(line), \(reason)"
    }

    /// "Modern Wisdom · 1 h 52 m".
    static func roundsMeta(_ entry: NextLatelyEntry) -> String {
        var parts: [String] = []
        if let creator = entry.creator { parts.append(creator) }
        if let seconds = entry.durationSeconds, seconds >= 60 { parts.append(duration(seconds)) }
        return parts.joined(separator: " · ")
    }

    /// "3 more cover the same stories." with what they repeat, or, before that is known,
    /// "2 more: Impact Theory and Huberman Lab."
    static func roundsRest(_ round: NextLatelyRound) -> (lead: String, detail: String?) {
        let count = round.rest.count
        if let same = round.sameGround?.trimmingCharacters(in: .whitespacesAndNewlines), !same.isEmpty {
            return (count == 1 ? "1 more covers the same stories." : "\(count) more cover the same stories.", same)
        }
        let shows = round.rest.compactMap(\.creator)
        return ("\(count) more", shows.isEmpty ? nil : "On " + latelyNames(shows) + ".")
    }
}
