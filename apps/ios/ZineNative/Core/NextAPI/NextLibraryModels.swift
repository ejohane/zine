import Foundation

// Response types for the Library and creator pages (`GET /v1/creators`, `GET /v1/library`,
// `GET /v1/tags`, `GET /v1/collections`, `POST /v1/items/search`, sources and subscriptions).
// Every field a screen can do without is decoded leniently: an older or newer server never costs
// a page its creator, counts or rows.

/// What a creator's items add up to (`counts` on a `GET /v1/creators` creator).
struct NextCreatorCounts: Codable, Hashable, Sendable {
    /// Every item of theirs that is not dismissed.
    var total: Int = 0
    /// Open saves: not archived, not finished.
    var saved: Int = 0
    /// Open saves with a position.
    var inProgress: Int = 0
    /// Saves with a completion, archived or not.
    var finished: Int = 0
    /// Waiting in the inbox.
    var inbox: Int = 0
    var archived: Int = 0

    init(total: Int = 0, saved: Int = 0, inProgress: Int = 0, finished: Int = 0, inbox: Int = 0, archived: Int = 0) {
        self.total = total
        self.saved = saved
        self.inProgress = inProgress
        self.finished = finished
        self.inbox = inbox
        self.archived = archived
    }

    private enum CodingKeys: String, CodingKey { case total, saved, inProgress, finished, inbox, archived }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func count(_ key: CodingKeys) -> Int { ((try? c.decodeIfPresent(Int.self, forKey: key)) ?? nil) ?? 0 }
        total = count(.total)
        saved = count(.saved)
        inProgress = count(.inProgress)
        finished = count(.finished)
        inbox = count(.inbox)
        archived = count(.archived)
    }
}

/// The active subscription behind a creator: it delivered their items, or its source is their site.
struct NextCreatorSubscription: Codable, Hashable, Sendable {
    var id: String
    var sourceId: String?
    var createdAt: String?
}

/// One creator of `GET /v1/creators`: the people, channels, shows and sites your saves come from,
/// grouped by the name you are shown for them (the name `GET /v1/items?creator=` matches).
struct NextCreatorRecord: Codable, Hashable, Identifiable, Sendable {
    var name: String
    /// The platform most of their items come from (`youtube`, `spotify`, `x`, `substack`, `web`...).
    var platform: String?
    /// `channel`, `show`, `publication` or `account`.
    var kind: String?
    /// Their profile address.
    var url: String?
    var imageUrl: String?
    /// Items per content type.
    var types: [String: Int] = [:]
    var counts = NextCreatorCounts()
    /// Their newest save or arrival.
    var latestAt: String?
    /// Whether Zine can follow them (YouTube, Spotify, Substack, a blog or feed). Never X.
    var followable = false
    /// The address a follow resolves: a post of theirs when `url` names no site. Missing from an
    /// older server.
    var followUrl: String?
    var subscription: NextCreatorSubscription?

    var id: String { name }

    init(
        name: String, platform: String? = nil, kind: String? = nil, url: String? = nil, imageUrl: String? = nil,
        types: [String: Int] = [:], counts: NextCreatorCounts = .init(), latestAt: String? = nil,
        followable: Bool = false, subscription: NextCreatorSubscription? = nil
    ) {
        self.name = name
        self.platform = platform
        self.kind = kind
        self.url = url
        self.imageUrl = imageUrl
        self.types = types
        self.counts = counts
        self.latestAt = latestAt
        self.followable = followable
        self.subscription = subscription
    }

    private enum CodingKeys: String, CodingKey {
        case name, platform, kind, url, imageUrl, types, counts, latestAt, followable, followUrl, subscription
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        platform = (try? c.decodeIfPresent(String.self, forKey: .platform)) ?? nil
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? nil
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? nil
        imageUrl = (try? c.decodeIfPresent(String.self, forKey: .imageUrl)) ?? nil
        types = ((try? c.decodeIfPresent([String: Int].self, forKey: .types)) ?? nil) ?? [:]
        counts = ((try? c.decodeIfPresent(NextCreatorCounts.self, forKey: .counts)) ?? nil) ?? .init()
        latestAt = (try? c.decodeIfPresent(String.self, forKey: .latestAt)) ?? nil
        followable = ((try? c.decodeIfPresent(Bool.self, forKey: .followable)) ?? nil) ?? false
        followUrl = (try? c.decodeIfPresent(String.self, forKey: .followUrl)) ?? nil
        subscription = (try? c.decodeIfPresent(NextCreatorSubscription.self, forKey: .subscription)) ?? nil
    }
}

struct NextCreatorList: Codable, Hashable, Sendable {
    var creators: [NextCreatorRecord]
    var nextCursor: String?

    private enum CodingKeys: String, CodingKey { case creators, nextCursor }

    init(creators: [NextCreatorRecord], nextCursor: String? = nil) {
        self.creators = creators
        self.nextCursor = nextCursor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        creators = (try c.decode(NextLossyArray<NextCreatorRecord>.self, forKey: .creators)).values
        nextCursor = (try? c.decodeIfPresent(String.self, forKey: .nextCursor)) ?? nil
    }
}

/// `GET /v1/creators?sort=`.
enum NextCreatorSort: String, Sendable {
    case recent, count, name
}

/// `GET /v1/library`: the shelf counts, narrowed by `type`.
struct NextLibraryCounts: Codable, Hashable, Sendable {
    var saved = 0
    var inProgress = 0
    var finished = 0
    var archived = 0
    var inbox = 0
    var creators = 0
    var tags = 0
    var collections = 0

    init(
        saved: Int = 0, inProgress: Int = 0, finished: Int = 0, archived: Int = 0, inbox: Int = 0, creators: Int = 0,
        tags: Int = 0, collections: Int = 0
    ) {
        self.saved = saved
        self.inProgress = inProgress
        self.finished = finished
        self.archived = archived
        self.inbox = inbox
        self.creators = creators
        self.tags = tags
        self.collections = collections
    }

    private enum CodingKeys: String, CodingKey {
        case saved, inProgress, finished, archived, inbox, creators, tags, collections
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func count(_ key: CodingKeys) -> Int { ((try? c.decodeIfPresent(Int.self, forKey: key)) ?? nil) ?? 0 }
        saved = count(.saved)
        inProgress = count(.inProgress)
        finished = count(.finished)
        archived = count(.archived)
        inbox = count(.inbox)
        creators = count(.creators)
        tags = count(.tags)
        collections = count(.collections)
    }
}

struct NextLibrarySummary: Codable, Hashable, Sendable {
    var counts: NextLibraryCounts
    /// Saved items (open, finished or archived) per content type; not narrowed by `type`.
    var byType: [String: Int] = [:]
    /// False when the counts were worked out on the phone from item pages (a server without
    /// `GET /v1/library`): they may then be "at least" figures.
    var isExact = true

    init(counts: NextLibraryCounts, byType: [String: Int] = [:], isExact: Bool = true) {
        self.counts = counts
        self.byType = byType
        self.isExact = isExact
    }

    private enum CodingKeys: String, CodingKey { case counts, byType }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        counts = ((try? c.decodeIfPresent(NextLibraryCounts.self, forKey: .counts)) ?? nil) ?? .init()
        byType = ((try? c.decodeIfPresent([String: Int].self, forKey: .byType)) ?? nil) ?? [:]
        isExact = true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(counts, forKey: .counts)
        try c.encode(byType, forKey: .byType)
    }
}

/// A tag and how many items carry it (`GET /v1/tags`).
struct NextTag: Codable, Hashable, Identifiable, Sendable {
    var name: String
    var count: Int
    var id: String { name }

    init(name: String, count: Int) {
        self.name = name
        self.count = count
    }

    private enum CodingKeys: String, CodingKey { case name, count }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        count = ((try? c.decodeIfPresent(Int.self, forKey: .count)) ?? nil) ?? 0
    }
}

struct NextTagList: Decodable, Hashable, Sendable {
    var tags: [NextTag]

    private enum CodingKeys: String, CodingKey { case tags }

    init(tags: [NextTag]) { self.tags = tags }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tags = ((try? c.decodeIfPresent(NextLossyArray<NextTag>.self, forKey: .tags))?.values) ?? []
    }
}

/// A personal collection (`GET /v1/collections`). The list carries no members; a mosaic reads
/// them with `GET /v1/collections/{id}/items`.
struct NextCollection: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var description: String?
    var createdAt: String?
    var updatedAt: String?

    init(id: String, name: String, description: String? = nil, createdAt: String? = nil, updatedAt: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey { case id, name, description, createdAt, updatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = (try? c.decodeIfPresent(String.self, forKey: .description)) ?? nil
        createdAt = (try? c.decodeIfPresent(String.self, forKey: .createdAt)) ?? nil
        updatedAt = (try? c.decodeIfPresent(String.self, forKey: .updatedAt)) ?? nil
    }
}

struct NextCollectionList: Decodable, Hashable, Sendable {
    var collections: [NextCollection]
    var nextCursor: String?

    private enum CodingKeys: String, CodingKey { case collections, nextCursor }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        collections = ((try? c.decodeIfPresent(NextLossyArray<NextCollection>.self, forKey: .collections))?.values) ?? []
        nextCursor = (try? c.decodeIfPresent(String.self, forKey: .nextCursor)) ?? nil
    }
}

/// `GET /v1/collections/{id}/items`: members in their order, as `{ position, item }`.
struct NextOrderedItems: Decodable, Hashable, Sendable {
    var items: [NextItem]
    var nextCursor: String?

    private struct Member: Decodable { var item: NextItem }
    private enum CodingKeys: String, CodingKey { case items, nextCursor }

    init(items: [NextItem], nextCursor: String? = nil) {
        self.items = items
        self.nextCursor = nextCursor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = ((try? c.decodeIfPresent(NextLossyArray<Member>.self, forKey: .items))?.values.map(\.item)) ?? []
        nextCursor = (try? c.decodeIfPresent(String.self, forKey: .nextCursor)) ?? nil
    }
}

/// A source `POST /v1/sources/resolve` found for a profile address, with the routes Zine can
/// follow it by.
struct NextResolvedSource: Decodable, Hashable, Sendable {
    struct Route: Decodable, Hashable, Sendable {
        var id: String
        var url: String?
        var kind: String?
        var name: String?
    }

    var id: String
    var name: String?
    var url: String?
    var routes: [Route]

    private enum CodingKeys: String, CodingKey { case id, name, url, routes }

    init(id: String, name: String? = nil, url: String? = nil, routes: [Route]) {
        self.id = id
        self.name = name
        self.url = url
        self.routes = routes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? nil
        routes = ((try? c.decodeIfPresent(NextLossyArray<Route>.self, forKey: .routes))?.values) ?? []
    }

    /// The route a Follow uses: a feed first (new posts and episodes), else the first offered.
    var followRoute: Route? {
        routes.first { $0.kind == "feed" } ?? routes.first
    }
}

/// `POST /v1/subscriptions`' answer, as far as the creator page reads it.
struct NextSubscriptionCreated: Decodable, Hashable, Sendable {
    var id: String
    var sourceId: String?
    var createdAt: String?
}

/// `POST /v1/items/search`: the items found, each with its own match evidence (not kept here).
struct NextSearchResult: Decodable, Hashable, Sendable {
    var items: [NextItem]
    var nextCursor: String?

    private enum CodingKeys: String, CodingKey { case items, nextCursor }

    init(items: [NextItem], nextCursor: String? = nil) {
        self.items = items
        self.nextCursor = nextCursor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = ((try? c.decodeIfPresent(NextLossyArray<NextItem>.self, forKey: .items))?.values) ?? []
        nextCursor = (try? c.decodeIfPresent(String.self, forKey: .nextCursor)) ?? nil
    }
}

/// A `GET /v1/items` query, with the filter names the API reads.
struct NextItemQuery: Hashable, Sendable {
    /// `saved` (the API's default), `received` or `dismissed`.
    var status: String?
    var archived: Bool?
    var completed: Bool?
    var types: [String] = []
    var tag: String?
    var creator: String?
    var platform: String?
    var limit = NextAPIClient.pageSize
    var cursor: String?

    init(
        status: String? = nil, archived: Bool? = nil, completed: Bool? = nil, types: [String] = [],
        tag: String? = nil, creator: String? = nil, platform: String? = nil, limit: Int = NextAPIClient.pageSize,
        cursor: String? = nil
    ) {
        self.status = status
        self.archived = archived
        self.completed = completed
        self.types = types
        self.tag = tag
        self.creator = creator
        self.platform = platform
        self.limit = limit
        self.cursor = cursor
    }

    var queryItems: [URLQueryItem] {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let status { query.append(URLQueryItem(name: "status", value: status)) }
        if let archived { query.append(URLQueryItem(name: "archived", value: archived ? "true" : "false")) }
        if let completed { query.append(URLQueryItem(name: "completed", value: completed ? "true" : "false")) }
        if !types.isEmpty { query.append(URLQueryItem(name: "type", value: types.joined(separator: ","))) }
        if let tag { query.append(URLQueryItem(name: "tag", value: tag)) }
        if let creator { query.append(URLQueryItem(name: "creator", value: creator)) }
        if let platform { query.append(URLQueryItem(name: "platform", value: platform)) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return query
    }

    func next(_ cursor: String?) -> NextItemQuery {
        var copy = self
        copy.cursor = cursor
        return copy
    }
}
