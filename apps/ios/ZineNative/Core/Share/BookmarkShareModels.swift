import Foundation

/// One of the owner's tags from `GET /v1/tags`. Tags have no id there: the name is the identity.
struct BookmarkShareTag: Decodable, Equatable, Identifiable, Sendable {
    let name: String
    var count: Int = 0

    var id: String { name }
}

/// The link preview from `POST /v1/saves/preview`. Only `url`, `platform` and `type` are always
/// set; every other field may be null, so the labels below fall back to the link itself.
struct BookmarkSharePreview: Decodable, Equatable, Sendable {
    let url: String
    let platform: String
    /// The `/v1/items` vocabulary: `article`, `video`, `podcast_episode`, `post`, `thread`, ….
    let type: String
    let rawTitle: String?
    let creator: String?
    let creatorImageUrl: String?
    let thumbnailUrl: String?
    let siteName: String?
    let description: String?
    let durationSeconds: Int?
    let readingTimeMinutes: Int?

    enum CodingKeys: String, CodingKey {
        case url, platform, type
        case rawTitle = "title"
        case creator, creatorImageUrl, thumbnailUrl, siteName, description, durationSeconds, readingTimeMinutes
    }

    init(
        url: String,
        platform: String,
        type: String,
        title: String? = nil,
        creator: String? = nil,
        creatorImageUrl: String? = nil,
        thumbnailUrl: String? = nil,
        siteName: String? = nil,
        description: String? = nil,
        durationSeconds: Int? = nil,
        readingTimeMinutes: Int? = nil
    ) {
        self.url = url
        self.platform = platform
        self.type = type
        rawTitle = title
        self.creator = creator
        self.creatorImageUrl = creatorImageUrl
        self.thumbnailUrl = thumbnailUrl
        self.siteName = siteName
        self.description = description
        self.durationSeconds = durationSeconds
        self.readingTimeMinutes = readingTimeMinutes
    }

    var isPodcast: Bool { type == "podcast_episode" }

    var thumbnailURL: URL? {
        thumbnailUrl.flatMap(URL.init(string:))
    }

    /// The page title, else the link's host, else the link itself.
    var title: String {
        Self.nonEmpty(rawTitle) ?? host ?? url
    }

    var sourceLabel: String {
        if let siteName = Self.nonEmpty(siteName) { return siteName }
        if let host { return host }
        return platform.replacingOccurrences(of: "_", with: " ").capitalized
    }

    var contentTypeLabel: String {
        switch type {
        case "podcast_episode": "Podcast"
        default: type.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// Nil when the page names no creator, except for podcasts, which say so plainly.
    var creatorLabel: String? {
        let normalized = Self.nonEmpty(creator)
        let isUnknown = normalized == nil || normalized?.caseInsensitiveCompare("Unknown") == .orderedSame
        if isPodcast, isUnknown { return "Unknown show" }
        return normalized
    }

    var lengthLabel: String? {
        if let durationSeconds, durationSeconds > 0 {
            let hours = durationSeconds / 3600
            let minutes = (durationSeconds % 3600) / 60
            if hours > 0 {
                return minutes > 0 ? "\(hours) hr \(minutes) min" : "\(hours) hr"
            }
            return "\(max(1, minutes)) min"
        }

        if let readingTimeMinutes, readingTimeMinutes > 0 {
            return "\(readingTimeMinutes) min read"
        }

        return isPodcast ? "Duration unavailable" : nil
    }

    private var host: String? {
        guard let host = URL(string: url)?.host(percentEncoded: false), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// `save.outcome` from `POST /v1/saves`.
enum BookmarkShareSaveStatus: String, Decodable, Equatable, Sendable {
    case created
    case alreadySaved = "already_saved"
    case reactivated

    var confirmationTitle: String {
        switch self {
        case .created:
            "Saved to Zine"
        case .alreadySaved:
            "Already in your library"
        case .reactivated:
            "Added back to your library"
        }
    }
}

/// The save response carries no metadata; the sheet keeps showing the preview it already has.
struct BookmarkShareSaveResult: Equatable, Sendable {
    let status: BookmarkShareSaveStatus
    let itemID: String
    let saveID: String
}

enum BookmarkShareError: LocalizedError, Equatable, Sendable {
    case invalidConfiguration
    case invalidResponse
    case noSharedURL
    case signedOut
    case unsupportedURL
    case server(status: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration:
            "Zine’s share extension isn’t configured correctly."
        case .invalidResponse:
            "Zine returned an unreadable response. Please try again."
        case .noSharedURL:
            "This item doesn’t contain a link Zine can save."
        case .signedOut:
            "Open Zine and sign in, then try sharing this link again."
        case .unsupportedURL:
            "Zine couldn’t create a preview for this link."
        case let .server(_, message):
            message
        }
    }
}

/// A token for a local `apps/api` copy, so a Debug build can call it without Clerk. Shared by the
/// app (`AppConfiguration`) and the share extension: honoured only in Debug builds, and only for
/// a plain-HTTP loopback base URL. Always nil otherwise.
enum NextAPILocalToken {
    static func resolve(_ value: String?, for url: URL) -> String? {
        #if DEBUG
        let token = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let loopback = ["localhost", "127.0.0.1", "::1"].contains(url.host() ?? "")
        return loopback && url.scheme == "http" && !token.isEmpty ? token : nil
        #else
        return nil
        #endif
    }
}

/// Start detection at an explicit web URL, even when a source app omits its preceding space.
enum SharedLinkText {
    static func url(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let start = text.range(of: #"https?://"#, options: [.regularExpression, .caseInsensitive])?.lowerBound
        let candidate = start.map { String(text[$0...]) } ?? text
        let range = NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)
        guard let url = detector?.matches(in: candidate, options: [], range: range)
            .compactMap(\.url).first(where: isWebURL) else { return nil }
        return url
    }

    static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else { return false }
        return scheme == "http" || scheme == "https"
    }
}
