import Foundation

/// A run of text in a reader block, with its emphasis and link (`ReaderSpan` in `apps/api/src/reader.ts`).
struct NextReaderSpan: Codable, Hashable, Sendable {
    var text: String
    var em: Bool?
    var strong: Bool?
    var code: Bool?
    var href: String?

    init(text: String, em: Bool? = nil, strong: Bool? = nil, code: Bool? = nil, href: String? = nil) {
        self.text = text
        self.em = em
        self.strong = strong
        self.code = code
        self.href = href
    }
}

/// One block of an article as the API lays it out for the reader (`ReaderBlock`). A kind this
/// build does not know decodes as `.unknown` and is skipped, so a newer API never empties the page.
enum NextReaderBlock: Hashable, Sendable {
    case heading(level: Int, spans: [NextReaderSpan])
    case paragraph([NextReaderSpan])
    case quote([NextReaderSpan])
    case list(ordered: Bool, items: [[NextReaderSpan]])
    case image(url: URL, caption: String?)
    case code(String)
    case rule
    case unknown

    /// The block's words, as read aloud and searched: no markup, list items one per line.
    var plainText: String {
        func joined(_ spans: [NextReaderSpan]) -> String { spans.map(\.text).joined() }
        switch self {
        case let .heading(_, spans), let .paragraph(spans), let .quote(spans): return joined(spans)
        case let .list(_, items): return items.map(joined).joined(separator: "\n")
        case let .image(_, caption): return caption ?? ""
        case let .code(text): return text
        case .rule, .unknown: return ""
        }
    }
}

extension NextReaderBlock: Decodable {
    private enum Key: String, CodingKey { case kind, level, spans, ordered, items, url, caption, text }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let kind = (try? container.decode(String.self, forKey: .kind)) ?? ""
        func spans() -> [NextReaderSpan] { (try? container.decode([NextReaderSpan].self, forKey: .spans)) ?? [] }
        switch kind {
        case "heading":
            let level = (try? container.decode(Int.self, forKey: .level)) ?? 2
            self = .heading(level: min(3, max(1, level)), spans: spans())
        case "paragraph": self = .paragraph(spans())
        case "quote": self = .quote(spans())
        case "list":
            self = .list(
                ordered: (try? container.decode(Bool.self, forKey: .ordered)) ?? false,
                items: (try? container.decode([[NextReaderSpan]].self, forKey: .items)) ?? [])
        case "image":
            // The reader loads pictures directly, so only https ones are drawn.
            guard let raw = try? container.decode(String.self, forKey: .url), let url = URL(string: raw),
                  url.scheme == "https"
            else { self = .unknown; return }
            self = .image(url: url, caption: try? container.decode(String.self, forKey: .caption))
        case "code": self = .code((try? container.decode(String.self, forKey: .text)) ?? "")
        case "rule": self = .rule
        default: self = .unknown
        }
    }
}

/// `GET /v1/items/{id}/reader` (`ReaderDocument`).
struct NextReaderDocument: Decodable, Hashable, Sendable {
    var itemId: String
    var url: String
    var title: String?
    var creator: String?
    /// The author's picture, else their publication's.
    var creatorImageUrl: String?
    var publishedAt: String?
    var readMinutes: Int?
    /// `available` or `unavailable`.
    var status: String
    var reasonCode: String?
    /// `saved` (kept when the item was saved) or `fetched` (read from the source just now).
    var source: String?
    /// `complete`, `partial` (a paywall preview) or `unknown`.
    var coverage: String?
    var blocks: [NextReaderBlock]

    private enum Key: String, CodingKey {
        case itemId, url, title, creator, creatorImageUrl, publishedAt, readMinutes, status, reasonCode, source, coverage, blocks
    }

    init(
        itemId: String, url: String, title: String? = nil, creator: String? = nil, creatorImageUrl: String? = nil,
        publishedAt: String? = nil,
        readMinutes: Int? = nil, status: String = "available", reasonCode: String? = nil, source: String? = nil,
        coverage: String? = nil, blocks: [NextReaderBlock]
    ) {
        self.itemId = itemId
        self.url = url
        self.title = title
        self.creator = creator
        self.creatorImageUrl = creatorImageUrl
        self.publishedAt = publishedAt
        self.readMinutes = readMinutes
        self.status = status
        self.reasonCode = reasonCode
        self.source = source
        self.coverage = coverage
        self.blocks = blocks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        itemId = try container.decode(String.self, forKey: .itemId)
        url = try container.decode(String.self, forKey: .url)
        title = try? container.decode(String.self, forKey: .title)
        creator = try? container.decode(String.self, forKey: .creator)
        creatorImageUrl = try? container.decode(String.self, forKey: .creatorImageUrl)
        publishedAt = try? container.decode(String.self, forKey: .publishedAt)
        readMinutes = try? container.decode(Int.self, forKey: .readMinutes)
        status = (try? container.decode(String.self, forKey: .status)) ?? "unavailable"
        reasonCode = try? container.decode(String.self, forKey: .reasonCode)
        source = try? container.decode(String.self, forKey: .source)
        coverage = try? container.decode(String.self, forKey: .coverage)
        blocks = ((try? container.decode([NextReaderBlock].self, forKey: .blocks)) ?? []).filter { $0 != .unknown }
    }

    /// Whether there is anything to read: the API said so and at least one block has words.
    var isReadable: Bool {
        status == "available" && blocks.contains { !$0.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Whether the source showed only a preview (a paywall), so the reader says the rest is on the site.
    var isPreviewOnly: Bool { coverage == "partial" }
}

extension NextAPIClient {
    /// `GET /v1/items/{id}/reader`: the article laid out for the reader. An older save is read from
    /// its source while this waits, so it can take a few seconds.
    func reader(itemID: String) async throws -> NextReaderDocument {
        try await get("/v1/items/" + Self.pathSegment(itemID) + "/reader")
    }

    /// `PATCH /v1/items/{id}/progress` with how far through the article the reader is, 0 to 1.
    func setReadingPosition(itemID: String, fraction: Double) async throws {
        struct Body: Encodable, Sendable { var position: Double; var unit = "fraction" }
        let position = (min(1, max(0, fraction)) * 1000).rounded() / 1000
        try await change("PATCH", "/v1/items/" + Self.pathSegment(itemID) + "/progress", body: Body(position: position))
    }

    /// `DELETE /v1/items/{id}`: removes the item and everything kept for it. The API answers 204.
    func deleteItem(itemID: String) async throws {
        try await change("DELETE", "/v1/items/" + Self.pathSegment(itemID))
    }
}
