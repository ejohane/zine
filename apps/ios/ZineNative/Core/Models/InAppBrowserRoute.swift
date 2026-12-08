import Foundation

/// Where a tapped link opens. Web pages open in Zine's in-app browser so reading never leaves the
/// app; links an installed app claims as its own (YouTube, Spotify, X, podcast and Apple apps) and
/// non-web schemes (mailto:, tel:, app schemes) keep going to the system, which hands them to that app.
enum InAppBrowserRoute: Equatable {
    case inApp
    case system

    /// Hosts whose links belong to their own apps. Matches the host itself and any subdomain.
    static let appHosts: [String] = [
        "youtube.com", "youtu.be", "youtube-nocookie.com",
        "spotify.com", "spotify.link",
        "x.com", "twitter.com", "t.co",
        "apple.com", "apple.co",
        "overcast.fm", "pca.st", "pocketcasts.com", "castro.fm",
    ]

    /// Apple hosts that are ordinary web pages rather than app links.
    private static let appleWebHosts: Set<String> = ["apple.com", "www.apple.com", "support.apple.com", "developer.apple.com"]

    init(url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty
        else {
            self = .system
            return
        }
        if Self.appleWebHosts.contains(host) {
            self = .inApp
            return
        }
        let claimed = Self.appHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        self = claimed ? .system : .inApp
    }
}
