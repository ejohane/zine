import Foundation

// Response types for the new API (`apps/api`, `/v1`). Independent of the previous app's
// `/api/v1` models: screens rebuilt on the new backend use only these. Decoding is lenient about
// fields the screens do not need, so additions on the server do not break older builds.

struct NextProgress: Decodable, Hashable, Sendable {
    var position: Double?
    var unit: String?
    var completedAt: String?
}

/// A creator arrives as a plain name or as `{ "name": ..., "url": ... }`.
struct NextCreator: Decodable, Hashable, Sendable {
    var name: String
    /// The creator's profile address, when the object form carries one.
    var url: String?

    init(name: String, url: String? = nil) {
        self.name = name
        self.url = url
    }

    init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            self.name = name
            url = nil
            return
        }
        struct Named: Decodable { var name: String; var url: String? }
        let named = try Named(from: decoder)
        name = named.name
        url = named.url
    }
}

/// Where an item came from: the show, channel, newsletter or account.
struct NextSource: Decodable, Hashable, Sendable {
    var name: String?
    var url: String?
    var kind: String?
}

struct NextChapter: Decodable, Hashable, Sendable {
    var startSeconds: Double
    var title: String
}

/// A person, company or thing the content mentions.
struct NextEntity: Decodable, Hashable, Sendable {
    var name: String
    var kind: String?
}

struct NextContent: Decodable, Hashable, Sendable {
    var url: String
    var platform: String?
    var type: String
    var title: String?
    var creator: NextCreator?
    var creatorImageUrl: String?
    var thumbnail: String?
    var description: String?
    var summary: String?
    var durationSeconds: Double?
    /// Home cards only: the opening text of the article or post.
    var preview: String?
    /// Home cards only: reading time for a fully retained article.
    var readMinutes: Int?
    /// Home cards only: how many of the author's posts the thread holds.
    var threadPosts: Int?
    // Read by the bookmark page. Enrichment fields are free-form on the server, so each of these is
    // decoded leniently: a malformed value or entry is dropped instead of failing the item.
    var id: String? = nil
    var source: NextSource? = nil
    var chapters: [NextChapter]? = nil
    var entities: [NextEntity]? = nil
    var topics: [String]? = nil
    var publishedAt: String? = nil
}

extension NextContent {
    private enum CodingKeys: String, CodingKey {
        case url, platform, type, title, creator, creatorImageUrl, thumbnail, description, summary
        case durationSeconds, preview, readMinutes, threadPosts
        case id, source, chapters, entities, topics, publishedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        platform = try c.decodeIfPresent(String.self, forKey: .platform)
        type = try c.decode(String.self, forKey: .type)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        creator = try c.decodeIfPresent(NextCreator.self, forKey: .creator)
        creatorImageUrl = try c.decodeIfPresent(String.self, forKey: .creatorImageUrl)
        thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        preview = try c.decodeIfPresent(String.self, forKey: .preview)
        readMinutes = try c.decodeIfPresent(Int.self, forKey: .readMinutes)
        threadPosts = try c.decodeIfPresent(Int.self, forKey: .threadPosts)
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        source = try? c.decodeIfPresent(NextSource.self, forKey: .source)
        chapters = (try? c.decodeIfPresent(NextLossyArray<NextChapter>.self, forKey: .chapters))?.values
        entities = (try? c.decodeIfPresent(NextLossyArray<NextEntity>.self, forKey: .entities))?.values
        topics = (try? c.decodeIfPresent(NextLossyArray<String>.self, forKey: .topics))?.values
        publishedAt = try? c.decodeIfPresent(String.self, forKey: .publishedAt)
    }
}

/// One card of `GET /v1/home`.
struct NextHomeCard: Decodable, Hashable, Identifiable, Sendable {
    var id: String
    var savedAt: String?
    var progress: NextProgress
    var content: NextContent
}

struct NextHomeSection: Decodable, Hashable, Identifiable, Sendable {
    var id: String
    /// `resume`, `recent`, `collection` or `missed` (old saves never started, always last).
    var kind: String
    var title: String
    var cards: [NextHomeCard]
}

struct NextHomeCounts: Decodable, Hashable, Sendable {
    var saved: Int
    var inbox: Int
    var savedByType: [String: Int]
}

struct NextHome: Decodable, Hashable, Sendable {
    var editionId: String?
    var generatedAt: String?
    var sections: [NextHomeSection]
    var counts: NextHomeCounts?
}

/// An item from `GET /v1/items` or `GET /v1/items/{id}`, reduced to what the rebuilt screens read.
struct NextItem: Decodable, Hashable, Identifiable, Sendable {
    var id: String
    /// `saved`, `received` or `dismissed`.
    var status: String
    var archived: Bool
    var savedAt: String?
    var progress: NextProgress
    var content: NextContent
    /// Notes and other context attached to the item, oldest first.
    var context: [NextContextEntry] = []
    /// How the item arrived: each save, subscription delivery or import.
    var occurrences: [NextOccurrence] = []
    var enrichment: NextEnrichment = .init()

    var asHomeCard: NextHomeCard {
        NextHomeCard(id: id, savedAt: savedAt, progress: progress, content: content)
    }

    var isOpenSave: Bool { status == "saved" && !archived && progress.completedAt == nil }
    var isWaitingInInbox: Bool { status == "received" && !archived }

    /// The creator's name as shown, trimmed; nil when there is none.
    var creatorName: String? {
        let name = content.creator?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }

    /// Whether the server keeps a conversation for this item (`GET /v1/items/{id}/thread`).
    var hasThread: Bool { enrichment.fields.contains("thread") }
}

extension NextItem {
    private enum CodingKeys: String, CodingKey {
        case id, status, archived, savedAt, progress, content, context, occurrences, enrichment
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        status = try c.decode(String.self, forKey: .status)
        archived = try c.decode(Bool.self, forKey: .archived)
        savedAt = try c.decodeIfPresent(String.self, forKey: .savedAt)
        progress = try c.decode(NextProgress.self, forKey: .progress)
        content = try c.decode(NextContent.self, forKey: .content)
        context = (try? c.decodeIfPresent(NextLossyArray<NextContextEntry>.self, forKey: .context))?.values ?? []
        occurrences = (try? c.decodeIfPresent(NextLossyArray<NextOccurrence>.self, forKey: .occurrences))?.values ?? []
        enrichment = (try? c.decodeIfPresent(NextEnrichment.self, forKey: .enrichment)) ?? .init()
    }
}

/// A note or other context on an item; `origin` is `explicit`, `experience` or `inferred`.
struct NextContextEntry: Decodable, Hashable, Identifiable, Sendable {
    var id: String
    var text: String
    var origin: String
    var contributor: String?
    var createdAt: String?
}

/// One arrival of an item. `route` says how it came (a save, a subscription, an import).
struct NextOccurrence: Decodable, Hashable, Sendable {
    var id: String?
    var route: String
    var subscriptionId: String?
    var createdAt: String?
}

/// What the server knows it has enriched. Only the field names are kept: enough to know whether
/// large material such as a `thread` exists before asking for it.
struct NextEnrichment: Decodable, Hashable, Sendable {
    struct Component: Decodable, Hashable, Sendable {
        var component: String
        var status: String
        var reasonCode: String?
    }

    var fields: Set<String>
    var components: [Component]

    init(fields: Set<String> = [], components: [Component] = []) {
        self.fields = fields
        self.components = components
    }

    private enum CodingKeys: String, CodingKey { case fields, components }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fields = try? c.decodeIfPresent([String: NextIgnored].self, forKey: .fields)
        self.fields = Set(fields?.keys.map { $0 } ?? [])
        components = (try? c.decodeIfPresent(NextLossyArray<Component>.self, forKey: .components))?.values ?? []
    }
}

struct NextItemPage: Decodable, Hashable, Sendable {
    var items: [NextItem]
    var nextCursor: String?
}

/// `{ field, value, provenance }` from `GET /v1/items/{id}/{transcript|article|thread}`.
struct NextMaterial<Value: Decodable>: Decodable {
    var field: String
    var value: Value
}

/// Any JSON value, read and thrown away.
struct NextIgnored: Decodable, Hashable, Sendable {
    init() {}
    init(from decoder: Decoder) throws {}
}

/// An array that keeps the entries it can read and drops the rest.
struct NextLossyArray<Element: Decodable>: Decodable {
    var values: [Element]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var values: [Element] = []
        while !container.isAtEnd {
            if let value = try? container.decode(Element.self) {
                values.append(value)
            } else {
                _ = try container.decode(NextIgnored.self)
            }
        }
        self.values = values
    }
}
