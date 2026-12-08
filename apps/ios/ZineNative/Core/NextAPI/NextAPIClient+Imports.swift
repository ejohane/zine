import Foundation

/// A platform whose saves Zine imports into the library (`/v1/imports`, apps/api/docs/imports.md).
enum NextImportProvider: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case spotify, youtube, x

    var id: String { rawValue }

    /// The connection an import reads with: YouTube imports use the Google connection.
    var connection: String { self == .youtube ? "google" : rawValue }

    var title: String {
        switch self {
        case .spotify: "Spotify"
        case .youtube: "YouTube"
        case .x: "X"
        }
    }

    /// What is imported, in the words the connect screen uses.
    var source: String {
        switch self {
        case .spotify: "Episodes you save in Spotify"
        case .youtube: "Videos you add to your “Zine” playlist"
        case .x: "Posts you bookmark on X"
        }
    }

    var detail: String {
        switch self {
        case .spotify:
            "Everything you’ve already saved comes in too, dated when you saved it."
        case .youtube:
            "Watch Later can’t be read by other apps, so Zine makes a private “Zine” playlist. Save to it from YouTube’s Save menu. Videos already in it come in dated when you added them."
        case .x:
            "New bookmarks from now on. X doesn’t say when older posts were bookmarked, so they stay out."
        }
    }

    var systemImage: String {
        switch self {
        case .spotify: "waveform.circle.fill"
        case .youtube: "play.rectangle.fill"
        case .x: "bookmark.square.fill"
        }
    }

    /// Only platforms that date each save can bring in what was saved before connecting.
    var backfills: Bool { self != .x }
}

/// `GET /v1/imports` row (`ImportList`).
struct NextImport: Decodable, Equatable, Sendable {
    var id: String
    var provider: NextImportProvider
    var target: String
    var status: String
    var backfill: String
    var importedCount: Int
    var lastSuccessAt: String?
    var lastErrorCode: String?
    var nextPollAt: String?
}

/// `GET /v1/connections` row: provider status only, never credentials.
struct NextConnection: Decodable, Equatable, Sendable {
    var provider: String
    var status: String
}

/// What the connect screen shows for one platform, from its connection and import.
enum NextImportState: Equatable, Sendable {
    case notConnected
    case importing(count: Int, backfilling: Bool)
    case needsReconnect
    /// Stopped with a reason the person can act on (`lastErrorCode`).
    case paused(String?)

    init(provider: NextImportProvider, connections: [NextConnection], imports: [NextImport]) {
        let connection = connections.first { $0.provider == provider.connection }
        let row = imports.first { $0.provider == provider }
        if connection?.status == "reauthorization_required" || row?.status == "reauthorization_required" {
            self = .needsReconnect
        } else if connection == nil || row == nil {
            self = .notConnected
        } else if row?.status == "active" {
            self = .importing(count: row?.importedCount ?? 0, backfilling: row?.backfill == "pending")
        } else {
            self = .paused(row?.lastErrorCode)
        }
    }

    var summary: String {
        switch self {
        case .notConnected: "Not connected"
        case let .importing(count, backfilling):
            backfilling
                ? "Bringing in what you’ve saved…"
                : count == 1 ? "On · 1 save imported" : "On · \(count) saves imported"
        case .needsReconnect: "Sign in again to keep importing"
        case let .paused(code):
            switch code {
            case "youtube_playlist_missing": "Paused · the Zine playlist is gone"
            default: "Paused"
            }
        }
    }

    var isOn: Bool {
        if case .importing = self { return true }
        return false
    }
}

extension NextAPIClient {
    func connections() async throws -> [NextConnection] {
        struct List: Decodable { var connections: [NextConnection] }
        let list: List = try await get("/v1/connections")
        return list.connections
    }

    func imports() async throws -> [NextImport] {
        struct List: Decodable { var imports: NextLossyArray<NextImport> }
        let list: List = try await get("/v1/imports")
        return list.imports.values
    }

    /// `POST /v1/connections/{provider}/authorization-code`: hands the provider's PKCE code to
    /// the API, which exchanges it and keeps the grant for this account only.
    func connectProvider(
        _ provider: String, code: String, codeVerifier: String, redirectUri: String, clientId: String
    ) async throws {
        struct Body: Encodable, Sendable {
            var code: String
            var codeVerifier: String
            var redirectUri: String
            var clientId: String
        }
        try await change(
            "POST", "/v1/connections/\(provider)/authorization-code",
            body: Body(code: code, codeVerifier: codeVerifier, redirectUri: redirectUri, clientId: clientId))
    }

    /// `PUT /v1/imports/{provider}`: starts importing, with everything already saved where the
    /// platform dates it. YouTube finds or makes the "Zine" playlist.
    func startImport(_ provider: NextImportProvider) async throws {
        struct Body: Encodable, Sendable { var backfill: Bool }
        try await change("PUT", "/v1/imports/\(provider.rawValue)", body: Body(backfill: provider.backfills))
    }

    /// `POST /v1/imports/{provider}/sync`: look for new saves now.
    func syncImport(_ provider: NextImportProvider) async throws {
        struct Empty: Encodable, Sendable {}
        try await change("POST", "/v1/imports/\(provider.rawValue)/sync", body: Empty())
    }

    /// `DELETE /v1/imports/{provider}`: stops importing; what came in stays in the library.
    func stopImport(_ provider: NextImportProvider) async throws {
        try await change("DELETE", "/v1/imports/\(provider.rawValue)")
    }
}
