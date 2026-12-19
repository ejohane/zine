import Foundation

/// Where a podcast episode opens for someone who picked a podcast app in Settings ("Default podcast
/// app"). Only episodes that arrived without a podcast app's own link (a followed show's feed hands
/// over the publisher's page) are sent elsewhere; a link saved from Overcast, Castro, Pocket Casts,
/// Apple Podcasts or Spotify keeps opening where it came from.
///
/// The show is found in Apple's public podcast directory by the episode's title (its show id is
/// the key every app's links share), then:
/// - Apple Podcasts: the episode itself;
/// - Castro: the episode on the show's Castro page when it is still listed there, else the show
///   (`castro.fm/itunes/{id}` redirects to `castro.fm/podcast/{uuid}`, which opens the app);
/// - Overcast and Pocket Casts: the show.
/// Anything that fails opens the item's own link, as before.
enum NextPodcastApp {
    /// The app the person picked, only when they picked one; with none set, nothing changes.
    static func chosen(_ defaults: UserDefaults = .standard) -> PodcastPlayer? {
        defaults.string(forKey: PodcastPlayer.preferenceKey).flatMap(PodcastPlayer.init(rawValue:))
    }

    /// Whether an item's own link should be swapped for the chosen app's.
    static func shouldRedirect(url: URL, type: String, platform: String?) -> Bool {
        guard type == "podcast_episode" else { return false }
        if PodcastPlayer.originalPlayer(for: url) != nil { return false }
        let host = url.host?.lowercased() ?? ""
        if platform == "spotify" || host == "open.spotify.com" || host == "spotify.link" { return false }
        return true
    }

    /// One episode in Apple's directory (`itunes.apple.com/search?entity=podcastEpisode`).
    struct DirectoryEpisode: Decodable, Equatable {
        var trackName: String?
        var collectionId: Int?
        var collectionName: String?
        var trackViewUrl: String?
        var trackTimeMillis: Double?
    }

    struct DirectoryResults: Decodable {
        var results: [DirectoryEpisode]
    }

    static func directorySearchURL(title: String, country: String?) -> URL? {
        var parts = URLComponents(string: "https://itunes.apple.com/search")
        parts?.queryItems = [
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcastEpisode"),
            URLQueryItem(name: "limit", value: "25"),
            URLQueryItem(name: "term", value: String(title.prefix(200))),
        ] + (country.map { [URLQueryItem(name: "country", value: $0)] } ?? [])
        return parts?.url
    }

    /// Lowercased letters and digits only, so punctuation and spacing differences still match.
    static func normalized(_ value: String) -> String {
        String(value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// The directory's episode with the same title, preferring the one whose show is the item's
    /// creator, then the one whose length is closest.
    static func match(
        _ results: [DirectoryEpisode], title: String, show: String?, durationSeconds: Double?
    ) -> DirectoryEpisode? {
        let wanted = normalized(title)
        guard !wanted.isEmpty else { return nil }
        let same = results.filter { $0.collectionId != nil && normalized($0.trackName ?? "") == wanted }
        let showKey = show.map(normalized)
        let byShow = same.filter { showKey != nil && normalized($0.collectionName ?? "") == showKey }
        let pool = byShow.isEmpty ? same : byShow
        guard let duration = durationSeconds, pool.count > 1 else { return pool.first }
        return pool.min { lhs, rhs in
            abs((lhs.trackTimeMillis ?? .infinity) / 1000 - duration)
                < abs((rhs.trackTimeMillis ?? .infinity) / 1000 - duration)
        }
    }

    /// The show-level link for the apps that cannot open one episode from a directory id.
    static func showURL(_ player: PodcastPlayer, collectionId: Int) -> URL? {
        switch player {
        case .overcast: URL(string: "https://overcast.fm/itunes\(collectionId)")
        case .pocketCasts: URL(string: "https://pca.st/itunes/\(collectionId)")
        case .applePodcasts: URL(string: "https://podcasts.apple.com/podcast/id\(collectionId)")
        case .castro: URL(string: "https://castro.fm/itunes/\(collectionId)")
        }
    }

    /// An Apple Podcasts episode link from the directory, only when it really is one.
    static func appleEpisodeURL(_ value: String?) -> URL? {
        guard let value, var parts = URLComponents(string: value), parts.scheme == "https",
              parts.host?.lowercased() == "podcasts.apple.com", parts.user == nil
        else { return nil }
        parts.queryItems = parts.queryItems?.filter { $0.name == "i" }
        return parts.url
    }

    /// The episode's link on a Castro show page (`castro.fm/podcast/{uuid}`), matched by title.
    static func castroEpisodeURL(showPage html: String, title: String) -> URL? {
        let wanted = normalized(title)
        guard !wanted.isEmpty,
              let pattern = try? NSRegularExpression(
                pattern: #"<a[^>]*href="(https://castro\.fm/episode/[A-Za-z0-9_-]+)"[^>]*>(.*?)</a>"#,
                options: [.dotMatchesLineSeparators, .caseInsensitive])
        else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        for found in pattern.matches(in: html, range: range) {
            guard let link = Range(found.range(at: 1), in: html),
                  let text = Range(found.range(at: 2), in: html)
            else { continue }
            let name = decodeEntities(html[text].replacingOccurrences(
                of: "<[^>]+>", with: "", options: .regularExpression))
            if normalized(name) == wanted { return URL(string: String(html[link])) }
        }
        return nil
    }

    private static func decodeEntities(_ value: String) -> String {
        var text = value
        for (entity, character) in [
            ("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"),
            ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&rsquo;", "’"), ("&lsquo;", "‘"),
            ("&ldquo;", "“"), ("&rdquo;", "”"), ("&ndash;", "–"), ("&mdash;", "—"),
        ] { text = text.replacingOccurrences(of: entity, with: character) }
        return text
    }

    /// Where the episode opens in `player`, or nil to open the item's own link.
    static func destination(
        for player: PodcastPlayer, title: String, show: String?, durationSeconds: Double?,
        session: URLSession = .shared
    ) async -> URL? {
        guard let search = directorySearchURL(title: title, country: Locale.current.region?.identifier)
        else { return nil }
        var request = URLRequest(url: search, timeoutInterval: 4)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let reply = try? await session.data(for: request),
              (reply.1 as? HTTPURLResponse)?.statusCode == 200,
              let results = try? JSONDecoder().decode(DirectoryResults.self, from: reply.0).results,
              let episode = match(results, title: title, show: show, durationSeconds: durationSeconds),
              let collectionId = episode.collectionId
        else { return nil }
        switch player {
        case .applePodcasts:
            return appleEpisodeURL(episode.trackViewUrl) ?? showURL(player, collectionId: collectionId)
        case .overcast, .pocketCasts:
            return showURL(player, collectionId: collectionId)
        case .castro:
            // Follows Castro's redirect to the show page, whose path the Castro app claims.
            guard let lookup = showURL(.castro, collectionId: collectionId),
                  let show = try? await session.data(for: URLRequest(url: lookup, timeoutInterval: 4)),
                  let final = show.1.url, (show.1 as? HTTPURLResponse)?.statusCode == 200,
                  final.host?.lowercased() == "castro.fm", final.path.hasPrefix("/podcast/")
            else { return nil }
            return castroEpisodeURL(showPage: String(decoding: show.0, as: UTF8.self), title: title) ?? final
        }
    }
}
