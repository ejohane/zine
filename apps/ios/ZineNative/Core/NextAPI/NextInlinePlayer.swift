import Foundation

// Prototype: what a bookmark page can play in place, in the service's own embedded player.

enum NextInlinePlayer: Hashable, Sendable {
    /// A YouTube video, by its id: YouTube's player takes the cover's place.
    case youtube(String)
    /// A Spotify episode or track, by its URI: Spotify's compact player sits under the buttons.
    case spotify(String)

    /// The player for this item, or nil when it opens elsewhere as before.
    static func of(_ item: NextItem) -> NextInlinePlayer? {
        if let id = NextYouTubeEmbed.videoID(for: item) { return .youtube(id) }
        if let uri = NextSpotifyEmbed.uri(for: item) { return .spotify(uri) }
        return nil
    }

    /// The player page, starting at `start` seconds.
    func html(start: Int) -> String {
        switch self {
        case let .youtube(id): NextYouTubeEmbed.html(videoID: id, start: start)
        case let .spotify(uri): NextSpotifyEmbed.html(uri: uri, start: start)
        }
    }

    /// What the page says when the player refuses, before offering the service's app.
    func message(forError code: Int) -> String {
        switch self {
        case .youtube: NextYouTubeEmbed.message(forError: code) + " Open takes you to YouTube."
        case .spotify: NextSpotifyEmbed.failureMessage + " Open takes you to Spotify."
        }
    }

    /// Where to start: the saved position in whole seconds, when one was recorded in seconds and
    /// the item is not finished.
    static func startSeconds(for item: NextItem) -> Int {
        guard item.progress.completedAt == nil, item.progress.unit == "seconds",
              let position = item.progress.position, position >= 1
        else { return 0 }
        if let duration = item.content.durationSeconds, duration > 0, position >= duration - 5 { return 0 }
        return Int(position)
    }
}
