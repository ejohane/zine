import Foundation

// Response types for the new API (`apps/api`, `/v1`). Independent of the previous app's
// `/api/v1` models: screens rebuilt on the new backend use only these. Decoding is lenient about
// fields the screens do not need, so additions on the server do not break older builds.

struct NextProgress: Codable, Hashable, Sendable {
    var position: Double?
    var unit: String?
    var completedAt: String?
    /// When it was said to be under way, for what has no position to show it: a book being read.
    var startedAt: String?

    var isStarted: Bool { startedAt != nil || (position ?? 0) > 0 }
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

extension NextCreator: Encodable {
    /// Always the object form, which the decoder above reads back.
    func encode(to encoder: Encoder) throws {
        struct Named: Encodable { var name: String; var url: String? }
        try Named(name: name, url: url).encode(to: encoder)
    }
}

/// Where an item came from: the show, channel, newsletter or account.
struct NextSource: Codable, Hashable, Sendable {
    var name: String?
    var url: String?
    var kind: String?
}

struct NextChapter: Codable, Hashable, Sendable {
    var startSeconds: Double
    var title: String
}

/// A person, company or thing the content mentions.
struct NextEntity: Codable, Hashable, Sendable {
    var name: String
    var kind: String?
}

/// Who a written save is shown as being by, under its title (docs/people.md, "Under the title"):
/// the person on their own site, the site when they wrote it for someone else's.
struct NextByline: Codable, Hashable, Sendable {
    /// `person` or `site`.
    var kind: String
    var name: String
    var imageUrl: String?
    /// The person's page; nil for a site.
    var personId: String?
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
    /// Home cards: the opening text of the article or post. The single-item read: an article's opening paragraphs.
    var preview: String?
    /// Home cards and the single-item read: reading time for a fully retained article.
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
    /// The people `creator` names, when it names two or more ("Bradley Hope, Tom Wright").
    var authors: [String]? = nil
    /// Nil when the creator line stands.
    var byline: NextByline? = nil
    /// Home cards, and lists asked for it: what a post is drawn from.
    var post: NextPostFacts? = nil
}

extension NextContent {
    private enum CodingKeys: String, CodingKey {
        case url, platform, type, title, creator, creatorImageUrl, thumbnail, description, summary
        case durationSeconds, preview, readMinutes, threadPosts
        case id, source, chapters, entities, topics, publishedAt, authors, byline, post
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
        authors = (try? c.decodeIfPresent(NextLossyArray<String>.self, forKey: .authors))?.values
        byline = try? c.decodeIfPresent(NextByline.self, forKey: .byline)
        post = try? c.decodeIfPresent(NextPostFacts.self, forKey: .post)
    }
}

extension NextContent: Encodable {
    /// The API's names, so an item written by `NextItemCache` reads back with the decoder above.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(url, forKey: .url)
        try c.encodeIfPresent(platform, forKey: .platform)
        try c.encode(type, forKey: .type)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(creator, forKey: .creator)
        try c.encodeIfPresent(creatorImageUrl, forKey: .creatorImageUrl)
        try c.encodeIfPresent(thumbnail, forKey: .thumbnail)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(durationSeconds, forKey: .durationSeconds)
        try c.encodeIfPresent(preview, forKey: .preview)
        try c.encodeIfPresent(readMinutes, forKey: .readMinutes)
        try c.encodeIfPresent(threadPosts, forKey: .threadPosts)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(chapters, forKey: .chapters)
        try c.encodeIfPresent(entities, forKey: .entities)
        try c.encodeIfPresent(topics, forKey: .topics)
        try c.encodeIfPresent(publishedAt, forKey: .publishedAt)
        try c.encodeIfPresent(authors, forKey: .authors)
        try c.encodeIfPresent(byline, forKey: .byline)
        try c.encodeIfPresent(post, forKey: .post)
    }
}

/// One card of `GET /v1/home`.
struct NextHomeCard: Decodable, Hashable, Identifiable, Sendable {
    var id: String
    var savedAt: String?
    var progress: NextProgress
    var content: NextContent
    // What the bookmark page opens with, named as on the item (API commit "Home cards carry what
    // the bookmark page opens with"). Optional: a server from before that change leaves them out,
    // and the page then falls back on what an open save would be until the item has been read.
    var status: String? = nil
    var archived: Bool? = nil
    /// Holds only `thread`, when the item keeps a conversation.
    var enrichment: NextEnrichment? = nil
}

extension NextHomeCard {
    private enum CodingKeys: String, CodingKey {
        case id, savedAt, progress, content, status, archived, enrichment
    }

    /// The card's own fields strictly, as before; the ones added for the bookmark page leniently,
    /// so a surprise in them never costs Home a card.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        savedAt = try c.decodeIfPresent(String.self, forKey: .savedAt)
        progress = try c.decode(NextProgress.self, forKey: .progress)
        content = try c.decode(NextContent.self, forKey: .content)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        archived = try? c.decodeIfPresent(Bool.self, forKey: .archived)
        enrichment = try? c.decodeIfPresent(NextEnrichment.self, forKey: .enrichment)
    }
}

struct NextHomeSection: Decodable, Hashable, Identifiable, Sendable {
    var id: String
    /// `resume`, `recent`, `collection` or `missed` (old saves never started, always last).
    var kind: String
    var title: String
    var cards: [NextHomeCard]
    /// Collections only, when not the default spotlight: `grid` (a tight two-column, three-row
    /// grid in swipeable pages of six). Absent on everything else.
    var layout: String? = nil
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
    /// When the item reached the inbox (the inbox's order); nil on Home cards and older servers.
    var ingestedAt: String? = nil
    /// Why it arrived on its own (someone you follow everywhere); nil otherwise and on older servers.
    var reason: NextItemReason? = nil

    var asHomeCard: NextHomeCard {
        NextHomeCard(
            id: id, savedAt: savedAt, progress: progress, content: content, status: status, archived: archived,
            enrichment: enrichment)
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
        case id, status, archived, savedAt, progress, content, context, occurrences, enrichment, ingestedAt, reason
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
        ingestedAt = try? c.decodeIfPresent(String.self, forKey: .ingestedAt)
        reason = try? c.decodeIfPresent(NextItemReason.self, forKey: .reason)
    }
}

extension NextItem {
    /// What a Home card (or a list item shown as one) already says about the item, for the
    /// bookmark page to draw at once before the item has been read: everything but notes,
    /// arrivals, chapters, people and topics, which only the full item carries. A card without
    /// `status` (a server from before Home cards carried it) is taken for an open save, as every
    /// edition card is.
    init(preview card: NextHomeCard) {
        self.init(
            id: card.id, status: card.status ?? "saved", archived: card.archived ?? false, savedAt: card.savedAt,
            progress: card.progress, content: card.content, enrichment: card.enrichment ?? .init())
    }
}

extension NextItem: Encodable {
    /// The API's shape (as far as this model keeps it), so `NextItemCache` can write items to disk
    /// and read them back with the decoder above.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(status, forKey: .status)
        try c.encode(archived, forKey: .archived)
        try c.encodeIfPresent(savedAt, forKey: .savedAt)
        try c.encode(progress, forKey: .progress)
        try c.encode(content, forKey: .content)
        try c.encode(context, forKey: .context)
        try c.encode(occurrences, forKey: .occurrences)
        try c.encode(enrichment, forKey: .enrichment)
        try c.encodeIfPresent(ingestedAt, forKey: .ingestedAt)
        try c.encodeIfPresent(reason, forKey: .reason)
    }
}

/// A note or other context on an item; `origin` is `explicit`, `experience` or `inferred`.
struct NextContextEntry: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var text: String
    var origin: String
    var contributor: String?
    var createdAt: String?
}

/// One arrival of an item. `route` says how it came (a save, a subscription, an import).
struct NextOccurrence: Codable, Hashable, Sendable {
    var id: String?
    var route: String
    var subscriptionId: String?
    var createdAt: String?
    /// The link this arrival was saved from. For items brought over from the previous app it is
    /// that app's link for the item, which is how an open here is matched to its bookmark there.
    var inputUrl: String? = nil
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

extension NextEnrichment.Component: Encodable {}

extension NextEnrichment: Encodable {
    /// Field names as `{ name: true }`, which the decoder above reads back.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Dictionary(uniqueKeysWithValues: fields.map { ($0, true) }), forKey: .fields)
        try c.encode(components, forKey: .components)
    }
}

struct NextItemPage: Decodable, Hashable, Sendable {
    var items: [NextItem]
    var nextCursor: String?
    /// Every item the query matches, when it asked (`NextItemQuery.countsAll`).
    var total: Int? = nil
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
