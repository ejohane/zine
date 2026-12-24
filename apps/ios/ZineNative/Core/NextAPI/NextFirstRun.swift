import Foundation

// What the first run (sign-in and the welcome steps) shows of a zine a friend sent: who it is from,
// its title, what is in it and a few of its pictures. Built from whichever answer is at hand: the
// link's public preview before sign-in, the opened zine after it, or a zine already received.

struct NextFirstRunZine: Hashable, Sendable {
    /// The first item, shown as a row under the cover once the zine has opened.
    struct Lead: Hashable, Sendable {
        var title: String
        var note: String?
        var picture: URL?
    }

    var title: String?
    var author: String?
    /// How many items it holds, when the answer says.
    var picks: Int?
    /// "4 videos, 3 podcasts, 2 reads", when the items are known.
    var mix: String?
    /// Up to three pictures, in the zine's order.
    var pictures: [URL]
    var lead: Lead?

    /// "Erik sent you a zine", or "A friend…" when the link does not say.
    var sentLine: String { "\(authorName ?? "A friend") sent you a zine" }

    /// "Erik's zine", or "Your zine".
    var possessive: String { authorName.map { "\($0)'s zine" } ?? "Your zine" }

    /// "9 picks · 4 videos, 3 podcasts, 2 reads", or nil when nothing is known.
    var metaLine: String? {
        let count = picks.map { $0 == 1 ? "1 pick" : "\($0) picks" }
        let parts = [count, mix].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var authorName: String? {
        let name = author?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }
}

extension NextFirstRunZine {
    /// From a zine link's answer: the preview before sign-in, or the opened copy after it. A personal
    /// link's preview has only the title and who it is from.
    init(shared zine: NextSharedZine) {
        let cards = (zine.sections ?? []).flatMap(\.cards)
        title = zine.title
        author = zine.author.name
        picks = cards.isEmpty ? nil : cards.count
        mix = Self.mix(types: cards.map(\.card.content.type))
        pictures = cards.compactMap { $0.card.content.thumbnail.flatMap(URL.init(string:)) }.prefix(3).map { $0 }
        lead = cards.first.map {
            Lead(
                title: $0.card.content.title ?? $0.card.content.url,
                note: $0.note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                picture: $0.card.content.thumbnail.flatMap(URL.init(string:)))
        }
    }

    /// From the Library's list of zines sent to you, when the zine opened in an earlier launch.
    init(received zine: NextReceivedZine, cover: URL?) {
        title = zine.title
        author = zine.author.name
        picks = zine.items
        mix = nil
        pictures = cover.map { [$0] } ?? []
        lead = nil
    }

    /// "4 videos, 3 podcasts, 2 reads", most first; nil for no items.
    static func mix(types: [String]) -> String? {
        let kinds: [(key: String, one: String, many: String)] = [
            ("video", "video", "videos"), ("podcast", "podcast", "podcasts"),
            ("read", "read", "reads"), ("post", "post", "posts"),
        ]
        var counts: [String: Int] = [:]
        for type in types {
            let key = switch type {
            case "video": "video"
            case "podcast_episode", "podcast": "podcast"
            case "post", "thread": "post"
            default: "read"
            }
            counts[key, default: 0] += 1
        }
        let parts = kinds.compactMap { kind -> (Int, Int, String)? in
            guard let count = counts[kind.key], count > 0 else { return nil }
            let order = kinds.firstIndex { $0.key == kind.key } ?? 0
            return (count, order, "\(count) \(count == 1 ? kind.one : kind.many)")
        }
        .sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }
        return parts.isEmpty ? nil : parts.map(\.2).joined(separator: ", ")
    }
}

/// What step 2 of the welcome shows under its rows: how many shows and channels you now follow.
enum NextFirstRunFollowing {
    static func podcasts(_ sources: [NextFollowedSource]) -> [NextFollowedSource] {
        sources.filter { $0.platform == "rss" || $0.platform == "spotify" }
    }

    static func channels(_ sources: [NextFollowedSource]) -> [NextFollowedSource] {
        sources.filter { $0.platform == "youtube" }
    }

    /// "38 shows", "1 channel".
    static func count(_ count: Int, one: String, many: String) -> String {
        "\(count) \(count == 1 ? one : many)"
    }

    /// "Following Hard Fork, Dithering, The Rest Is History and 35 more".
    static func summary(_ sources: [NextFollowedSource]) -> String? {
        guard !sources.isEmpty else { return nil }
        let names = sources.prefix(3).map(\.title)
        let rest = sources.count - names.count
        return "Following " + names.joined(separator: ", ") + (rest > 0 ? " and \(rest) more" : "")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
