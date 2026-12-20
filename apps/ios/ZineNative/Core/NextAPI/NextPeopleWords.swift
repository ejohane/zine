import Foundation

// MARK: In their own words

/// A person's own post or piece of writing (`GET /v1/people/{id}/posts`): a Bluesky or Mastodon
/// post, or an entry of their blog's or newsletter's feed. Everything past `id` is optional so an
/// answer this build does not fully know still decodes.
struct NextPersonPost: Decodable, Hashable, Identifiable, Sendable {
    struct Link: Decodable, Hashable, Sendable {
        var url: String
        var title: String?
        var image: String?
        var domain: String?
    }

    var id: String
    /// `bluesky`, `mastodon` or `blog`.
    var platform: String?
    var handle: String?
    var url: String?
    var text: String?
    var createdAt: String?
    /// `post` or `writing`.
    var kind: String?
    /// The link or article it shares.
    var link: Link?

    var isWriting: Bool { kind == "writing" }
}

/// An account of theirs that Zine reads.
struct NextPersonPostSource: Decodable, Hashable, Sendable {
    var platform: String
    var handle: String
    var url: String?
}

struct NextPersonPosts: Decodable, Sendable {
    var posts: [NextPersonPost]
    /// Missing from older API builds.
    var sources: [NextPersonPostSource]?
    /// Platforms they are on that Zine cannot read (`x`, `threads`, …).
    var unsupported: [String]?
    var nextCursor: String?
}

/// The "In their own words" chips.
enum NextPersonWordsFilter: String, CaseIterable, Hashable, Sendable {
    case all, posts, writing

    var title: String {
        switch self {
        case .all: "All"
        case .posts: "Posts"
        case .writing: "Writing"
        }
    }

    /// The API's `kind`, nil for everything.
    var kind: String? {
        switch self {
        case .all: nil
        case .posts: "post"
        case .writing: "writing"
        }
    }
}

extension NextAPIClient {
    /// `GET /v1/people/{id}/posts`: their posts and writing, newest first, with where they come from.
    func personPosts(id: String, filter: NextPersonWordsFilter = .all, limit: Int = 20) async throws -> NextPersonPosts {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let kind = filter.kind { query.append(URLQueryItem(name: "kind", value: kind)) }
        return try await get("/v1/people/" + Self.pathSegment(id) + "/posts", query: query)
    }
}

enum NextPersonWordsText {
    /// "Bluesky", "Mastodon", "Blog", and the unreadable ones as people say them.
    static func platformName(_ platform: String?) -> String {
        switch platform {
        case "bluesky": "Bluesky"
        case "mastodon": "Mastodon"
        case "blog": "Blog"
        case "x": "X"
        case "threads": "Threads"
        case "instagram": "Instagram"
        case "linkedin": "LinkedIn"
        case "tiktok": "TikTok"
        case let other?: other.capitalized
        case nil: "Their site"
        }
    }

    /// What a card's header names: "@simonwillison.net" for a post, "Blog" for writing.
    static func source(_ post: NextPersonPost) -> String {
        if post.isWriting || post.platform == "blog" { return platformName(post.platform) }
        guard let handle = post.handle, !handle.isEmpty else { return platformName(post.platform) }
        return "@" + handle
    }

    /// "3 h", "yesterday", "2 d", "Dec 3".
    static func when(_ iso: String?, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let iso, let date = NextPeopleText.date(iso) else { return nil }
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 3_600 { return "\(max(1, Int(seconds / 60))) m" }
        if seconds < 86_400 && calendar.isDate(date, inSameDayAs: now) { return "\(Int(seconds / 3_600)) h" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "yesterday"
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 99
        if days < 7 { return "\(days) d" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMM d")
        return formatter.string(from: date)
    }

    /// "From Bluesky and their blog. X and Threads aren't included."
    static func footnote(sources: [NextPersonPostSource], unsupported: [String]) -> String {
        var names: [String] = []
        for source in sources {
            let name = source.platform == "blog" ? "their blog" : platformName(source.platform)
            if !names.contains(name) { names.append(name) }
        }
        var text = names.isEmpty ? "" : "From " + NextPeopleText.latelyNames(names) + "."
        let missing = unsupported.map { platformName($0) }
        if !missing.isEmpty {
            let list = NextPeopleText.latelyNames(missing)
            text += (text.isEmpty ? "" : " ") + list + (missing.count == 1 ? " isn\u{2019}t" : " aren\u{2019}t") + " included."
        }
        return text
    }
}
