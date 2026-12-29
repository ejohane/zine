import Foundation

// Following many sources at once and zines sent to you (friends alpha, stage 2):
// `/v1/sources/follow`, `/v1/sources/opml`, `/v1/youtube/subscriptions`, `/v1/following`,
// `/v1/zines-received` and `/v1/zine-links/{code}/follow`. apps/api/docs/following.md.

/// How a bulk follow went: new follows, ones already followed, and ones Zine couldn't follow.
struct NextFollowResult: Decodable, Hashable, Sendable {
    var followed: Int
    var already: Int
    var failed: Int
    /// The OPML file's feed count (`/v1/sources/opml` only).
    var total: Int?
    /// Where the OPML file's next batch starts, or nil at its end (`/v1/sources/opml` only).
    var next: Int?
    /// The zine's creators (`/v1/zine-links/{code}/follow` only).
    var creators: Int?
    /// What became of each address, in the order asked.
    var results: [Outcome]?

    struct Outcome: Decodable, Hashable, Sendable {
        var subscriptionId: String?
        var sourceId: String?
    }

    /// One plain sentence for a caption under the button that ran it.
    var summary: String {
        var parts: [String] = []
        if followed > 0 { parts.append(followed == 1 ? "Following 1 new source" : "Following \(followed) new sources") }
        if already > 0 { parts.append("\(already) already followed") }
        if failed > 0 { parts.append(failed == 1 ? "1 couldn’t be followed" : "\(failed) couldn’t be followed") }
        if parts.isEmpty { return "Nothing new to follow" }
        return parts.joined(separator: " · ")
    }
}

/// A zine someone sent you, still published.
struct NextReceivedZine: Decodable, Hashable, Sendable, Identifiable {
    struct Author: Decodable, Hashable, Sendable { var name: String? }
    var code: String
    var title: String
    var intro: String?
    var author: Author
    var publishedAt: String
    var receivedAt: String
    var openedAt: String
    var items: Int
    var coverItemId: String?
    /// The first four pictures, for the Library's cover. Missing from an older server.
    var coverItemIds: [String]?

    var id: String { code }

    var coverPictures: [String] { coverItemIds ?? coverItemId.map { [$0] } ?? [] }

    /// "From Erik · 24 items", or "Sent to you · 1 item" when the zine is not signed.
    var sender: String {
        let name = author.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (name.isEmpty ? "Sent to you" : "From \(name)") + " · " + (items == 1 ? "1 item" : "\(items) items")
    }
}

/// A channel the reader subscribes to on YouTube.
struct NextYouTubeChannel: Decodable, Hashable, Sendable, Identifiable {
    var channelId: String
    var title: String
    var url: String
    var imageUrl: String?
    var following: Bool

    var id: String { channelId }
}

/// One source the reader follows.
struct NextFollowedSource: Decodable, Hashable, Sendable, Identifiable {
    var subscriptionId: String
    var sourceId: String
    var name: String?
    var url: String
    var platform: String
    var createdAt: String
    var lastSuccessAt: String?
    var lastErrorCode: String?
    var waiting: Int
    /// Something that arrived from it was an audio episode: a podcast feed, not a blog's.
    var podcast: Bool?

    /// A feed followed by its site's address; sources from the older app say `web`.
    private var isFeed: Bool { platform == "rss" || platform == "web" }
    /// What a feed reader follows: a blog or a newsletter, not a podcast.
    var isBlogFeed: Bool { (isFeed || platform == "substack") && podcast != true }

    /// The blog and newsletter feeds among what you follow, by name.
    static func blogFeeds(_ sources: [NextFollowedSource]) -> [NextFollowedSource] {
        sources.filter(\.isBlogFeed)
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var id: String { subscriptionId }

    var title: String { name?.isEmpty == false ? name! : URL(string: url)?.host() ?? url }

    var platformLabel: String {
        switch platform {
        case "youtube": "YouTube"
        case "spotify": "Spotify"
        case "substack": "Substack"
        case "rss", "web": podcast == true ? "Podcast" : "RSS"
        default: platform.capitalized
        }
    }

    var symbol: String {
        switch platform {
        case "youtube": "play.rectangle.fill"
        case "spotify": "waveform.circle.fill"
        case "substack": "envelope.fill"
        case "rss" where podcast != true, "web" where podcast != true: "dot.radiowaves.up.forward"
        default: "dot.radiowaves.left.and.right"
        }
    }
}

/// Posted after a follow that added sources (`count` in userInfo), so the app can offer tomorrow's
/// edition as a notification (`ZineEditionReminder`, in the app target) without Core knowing it.
enum NextSourcesFollowed {
    static let name = Notification.Name("zine.next.sourcesFollowed")

    static func post(_ count: Int) {
        guard count > 0 else { return }
        NotificationCenter.default.post(name: name, object: nil, userInfo: ["count": count])
    }

    static func count(_ notification: Notification) -> Int {
        notification.userInfo?["count"] as? Int ?? 0
    }
}

extension NextAPIClient {
    /// `GET /v1/zines-received`: zines others sent you, last received first.
    func receivedZines() async throws -> [NextReceivedZine] {
        struct List: Decodable { var zines: NextLossyArray<NextReceivedZine> }
        let list: List = try await get("/v1/zines-received")
        return list.zines.values
    }

    /// `POST /v1/zine-links/{code}/follow`: follows the shows, channels and publications behind
    /// the zine's cards. Only after the link was opened.
    func followZineSources(code: String) async throws -> NextFollowResult {
        struct Empty: Encodable, Sendable {}
        let result: NextFollowResult = try await send("POST", "/v1/zine-links/" + Self.pathSegment(code) + "/follow", body: Empty())
        NextSourcesFollowed.post(result.followed)
        return result
    }

    /// `POST /v1/sources/follow`: follows each address (a channel, a creator page, a feed).
    func followSources(urls: [String]) async throws -> NextFollowResult {
        struct Body: Encodable, Sendable { var urls: [String] }
        let result: NextFollowResult = try await send("POST", "/v1/sources/follow", body: Body(urls: urls))
        NextSourcesFollowed.post(result.followed)
        return result
    }

    /// `GET /v1/following/site`: the follow that brings what `url` (a post, a site) comes from.
    func siteFollow(url: String) async throws -> NextCreatorSubscription? {
        struct Answer: Decodable { var subscription: NextCreatorSubscription? }
        let answer: Answer = try await get("/v1/following/site", query: [URLQueryItem(name: "url", value: url)])
        return answer.subscription
    }

    /// `POST /v1/sources/opml`: follows every feed in an OPML export (Overcast's Export OPML,
    /// NetNewsWire's Export Subscriptions). The API follows 150 a request, so a bigger file is sent
    /// again from each answer's `next` until the end; `progress` gets (feeds done, total) after each.
    func importOPML(
        _ opml: String, progress: (@MainActor @Sendable (Int, Int) -> Void)? = nil
    ) async throws -> NextFollowResult {
        struct Body: Encodable, Sendable { var opml: String; var offset: Int }
        var combined = NextFollowResult(followed: 0, already: 0, failed: 0)
        var offset = 0
        // A bound on round trips: 100 batches is 15,000 feeds, far past any real export.
        for _ in 0..<100 {
            let batch: NextFollowResult = try await send(
                "POST", "/v1/sources/opml", body: Body(opml: opml, offset: offset))
            combined.followed += batch.followed
            combined.already += batch.already
            combined.failed += batch.failed
            combined.total = batch.total
            guard let next = batch.next, next > offset else { break }
            offset = next
            await progress?(next, batch.total ?? next)
        }
        NextSourcesFollowed.post(combined.followed)
        return combined
    }

    /// `GET /v1/youtube/subscriptions`: the channels you subscribe to on YouTube.
    func youtubeSubscriptions() async throws -> [NextYouTubeChannel] {
        struct List: Decodable { var channels: NextLossyArray<NextYouTubeChannel> }
        let list: List = try await get("/v1/youtube/subscriptions")
        return list.channels.values
    }

    /// `GET /v1/following`: what you follow, newest first.
    func followedSources() async throws -> [NextFollowedSource] {
        struct List: Decodable { var sources: NextLossyArray<NextFollowedSource> }
        let list: List = try await get("/v1/following")
        return list.sources.values
    }
}
