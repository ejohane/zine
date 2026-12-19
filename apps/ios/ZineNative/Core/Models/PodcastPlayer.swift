import Foundation

enum PodcastPlayer: String, Codable, CaseIterable, Identifiable {
    case overcast = "OVERCAST"
    case pocketCasts = "POCKET_CASTS"
    case applePodcasts = "APPLE_PODCASTS"
    case castro = "CASTRO"

    static let preferenceKey = "defaultPodcastPlayer"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overcast: "Overcast"
        case .pocketCasts: "Pocket Casts"
        case .applePodcasts: "Apple Podcasts"
        case .castro: "Castro"
        }
    }

    var brandingURL: URL {
        switch self {
        case .overcast: URL(string: "https://overcast.fm")!
        case .pocketCasts: URL(string: "https://pocketcasts.com")!
        case .applePodcasts: URL(string: "https://podcasts.apple.com")!
        case .castro: URL(string: "https://castro.fm")!
        }
    }

    static func originalPlayer(for url: URL) -> PodcastPlayer? {
        switch url.host?.lowercased() {
        case "overcast.fm", "www.overcast.fm": .overcast
        case "podcasts.apple.com": .applePodcasts
        case "pocketcasts.com", "www.pocketcasts.com", "pca.st": .pocketCasts
        case "castro.fm", "www.castro.fm": .castro
        default: nil
        }
    }
}

struct PodcastDestinationResponse: Decodable {
    let destination: PodcastDestination?
    let originalUrl: URL?
    let publisherUrl: URL
    let temporarilyUnavailable: Bool
}

struct PodcastDestination: Codable, Hashable {
    enum Kind: String, Codable { case episode, show, subscribe }
    let url: URL
    let kind: Kind

    func label(for player: PodcastPlayer) -> String {
        switch kind {
        case .episode: "Open episode in \(player.title)"
        case .show: "Open show in \(player.title)"
        case .subscribe: "Add show to \(player.title)"
        }
    }

    func isValid(for player: PodcastPlayer) -> Bool {
        guard url.user == nil, url.password == nil else { return false }
        if kind == .subscribe {
            return player == .overcast && url.scheme == "overcast" && url.host == "x-callback-url"
                && url.path == "/add"
        }
        return url.scheme == "https" && PodcastPlayer.originalPlayer(for: url) == player
    }
}

// Select entirely from the bookmark payload; missing or unsafe links use the original URL.
struct PodcastOpenTarget: Equatable {
    let url: URL
    let destination: PodcastDestination?

    init(player: PodcastPlayer, destinations: [String: PodcastDestination]?, originalURL: URL) {
        let candidate = destinations?[player.rawValue]
        destination = candidate.flatMap { $0.isValid(for: player) && $0.kind != .subscribe ? $0 : nil }
        url = destination?.url ?? originalURL
    }
}
