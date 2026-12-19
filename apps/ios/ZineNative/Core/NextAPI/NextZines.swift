import Foundation

// Zines on the new API (`apps/api/docs/zines.md`): editions laid out like Home that their owner
// publishes and shares by link. A personal link is for one person and joins the two of you in
// each other's circle when they open it; a public link can be passed around and connects nobody.

/// A zine in the owner's list.
struct NextZineSummary: Decodable, Hashable, Identifiable, Sendable {
    struct Published: Decodable, Hashable, Sendable {
        var publishedAt: String
        /// The reusable public link, when the owner made one.
        var slug: String?
        var url: String?
    }

    var id: String
    var title: String
    var intro: String?
    var itemCount: Int
    var sectionCount: Int
    var coverItemIds: [String]
    var published: Published?
    var createdAt: String
    var updatedAt: String
}

struct NextZineList: Decodable, Sendable {
    var zines: [NextZineSummary]
}

/// One item in a zine section, with the owner's note on it.
struct NextZineEntry: Codable, Hashable, Sendable {
    var itemId: String
    var note: String?
}

/// A section: a heading over a big card with rows beside it (`lead`) or a rail of tiles (`rail`).
struct NextZineSection: Codable, Hashable, Identifiable, Sendable {
    enum Layout: String, Codable, Sendable, CaseIterable {
        case lead, rail, grid

        /// A layout this app does not know yet reads as `lead`, so a newer zine still opens.
        init(from decoder: Decoder) throws {
            self = Layout(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .lead
        }
    }

    var id: String
    var title: String
    var layout: Layout
    var items: [NextZineEntry]

    init(id: String = NextZineSection.newID(), title: String, layout: Layout = .lead, items: [NextZineEntry] = []) {
        self.id = id
        self.title = title
        self.layout = layout
        self.items = items
    }

    static func newID() -> String { "s" + UUID().uuidString.prefix(8).lowercased() }
}

/// A zine as its owner edits it: the draft, with a card for each item that still exists.
struct NextZine: Decodable, Sendable {
    var id: String
    var title: String
    var intro: String?
    var itemCount: Int
    var sectionCount: Int
    var coverItemIds: [String]
    var published: NextZineSummary.Published?
    var createdAt: String
    var updatedAt: String
    var sections: [NextZineSection]
    var cards: [String: NextHomeCard]
}

/// A personal link, minted for one person.
struct NextZineInvite: Decodable, Sendable {
    var code: String
    var url: String
}

/// What a link opens: the published copy, or (a personal link read without opening it) only who
/// it is from and whether it has been used.
struct NextSharedZine: Decodable, Sendable {
    struct Author: Decodable, Hashable, Sendable { var name: String? }

    struct Card: Decodable, Hashable, Sendable {
        var card: NextHomeCard
        var note: String?

        private enum CodingKeys: String, CodingKey { case note }

        init(from decoder: Decoder) throws {
            card = try NextHomeCard(from: decoder)
            note = try? decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .note)
        }
    }

    struct Section: Decodable, Hashable, Sendable {
        var id: String
        var title: String
        var layout: NextZineSection.Layout
        var cards: [Card]
    }

    /// `public` or `invite`.
    var kind: String
    var title: String
    var intro: String?
    var author: Author
    var publishedAt: String?
    var url: String?
    var sections: [Section]?
    /// A personal link someone has already opened.
    var spent: Bool?
}

extension NextAPIClient {
    /// `GET /v1/zines`.
    func zines() async throws -> NextZineList {
        try await get("/v1/zines")
    }

    /// `POST /v1/zines`: a new, empty draft.
    func createZine(title: String) async throws -> NextZine {
        struct Body: Encodable, Sendable { var title: String }
        return try await send("POST", "/v1/zines", body: Body(title: title))
    }

    func zine(id: String) async throws -> NextZine {
        try await get("/v1/zines/" + Self.pathSegment(id))
    }

    /// `PATCH /v1/zines/{id}`. Sections, when given, replace the draft's whole.
    func updateZine(
        id: String, title: String? = nil, intro: String? = nil, sections: [NextZineSection]? = nil
    ) async throws -> NextZine {
        struct Body: Encodable, Sendable {
            var title: String?
            var intro: String?
            var sections: [NextZineSection]?
        }
        return try await send(
            "PATCH", "/v1/zines/" + Self.pathSegment(id), body: Body(title: title, intro: intro, sections: sections))
    }

    func deleteZine(id: String) async throws {
        try await change("DELETE", "/v1/zines/" + Self.pathSegment(id))
    }

    /// Freezes the draft as it is now; links show this copy until it is published again.
    func publishZine(id: String, authorName: String?) async throws -> NextZineSummary {
        struct Body: Encodable, Sendable { var authorName: String? }
        return try await send("POST", "/v1/zines/" + Self.pathSegment(id) + "/publish", body: Body(authorName: authorName))
    }

    /// Ends every link, public and personal.
    func unpublishZine(id: String) async throws -> NextZineSummary {
        try await send("POST", "/v1/zines/" + Self.pathSegment(id) + "/unpublish")
    }

    /// Makes (or returns) the reusable public link.
    func zinePublicLink(id: String) async throws -> NextZineSummary {
        try await send("POST", "/v1/zines/" + Self.pathSegment(id) + "/public-link")
    }

    /// A one-time personal link for one person.
    func zineInvite(id: String) async throws -> NextZineInvite {
        try await send("POST", "/v1/zines/" + Self.pathSegment(id) + "/invites")
    }

    /// Opens a link signed in. Opening someone's personal link spends it and joins their circle.
    /// A link someone else already used answers 410 `invite_spent`.
    func openZineLink(code: String, name: String?) async throws -> NextSharedZine {
        struct Body: Encodable, Sendable { var name: String? }
        return try await send("POST", "/v1/zine-links/" + Self.pathSegment(code) + "/open", body: Body(name: name))
    }

    /// A link as anyone sees it without opening it: for a used personal link, who it is from.
    func zineLinkPreview(code: String) async throws -> NextSharedZine {
        try await get("/v1/shared/zines/" + Self.pathSegment(code))
    }
}

/// Zine links: `https://myzine.app/z/<code>` (public or personal; the API tells them apart).
enum NextZineLink {
    static func code(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              ["myzine.app", "www.myzine.app"].contains(components.host?.lowercased() ?? "") else { return nil }
        let parts = components.path.split(separator: "/")
        guard parts.count == 2, parts[0] == "z" else { return nil }
        let code = String(parts[1])
        guard (6...32).contains(code.count),
              code.unicodeScalars.allSatisfy({ CharacterSet.lowercaseLetters.contains($0) || CharacterSet.decimalDigits.contains($0) })
        else { return nil }
        return code.lowercased() == code ? code : nil
    }
}

struct NextZineLinkRequest: Identifiable, Equatable, Sendable {
    let id = UUID()
    let code: String
}

/// A zine as Home elements: a `lead` section is Home's big card with three rows beside it, and
/// any more cards in Home's tight two-column grid under it; a `rail` section is a sideways rail of tiles; a `grid` section is Home's compact grid,
/// two columns and three rows to a page. The owner's note on an item takes the place
/// of its description, after the owner's name.
enum NextZineFeed {
    struct Section: Sendable {
        var id: String
        var title: String
        var layout: NextZineSection.Layout
        var cards: [NextCardItem]
    }

    static func elements(_ sections: [Section]) -> [NextHomeElement] {
        var blockIndex = 0
        return sections.compactMap { section in
            guard !section.cards.isEmpty else { return nil }
            let id = elementID(section.id)
            switch section.layout {
            case .rail:
                return .rail(id: id, title: section.title, cards: section.cards)
            case .grid:
                return .grid(id: id, title: section.title, cards: section.cards)
            case .lead:
                // Like an edition's collection on Home: one big card beside three rows, never a
                // short block whose big card stands beside a lone row. Two or three cards are a
                // tight grid alone; past four, the rest follow the block as that grid (Erik,
                // 19 Dec 2026: "awkward white space throughout").
                let (lead, more) = leadSplit(section.cards)
                var blocks: [NextHomeBlock] = []
                if let lead {
                    blocks.append(NextHomeBlock(group: id, spread: lead, index: blockIndex, slot: 0))
                    blockIndex += 1
                }
                return .section(id: id, title: section.title, blocks: blocks, more: more)
            }
        }
    }

    /// A `lead` section's big block, if it has one, and the cards that follow it as a grid.
    static func leadSplit(_ cards: [NextCardItem]) -> (block: NextSpread?, more: [NextCardItem]) {
        switch cards.count {
        case 0: return (nil, [])
        case 1: return (NextHomeFeed.spreads(cards).first, [])
        case 2...3: return (nil, cards)
        default:
            let block = NextHomeFeed.spreads(Array(cards.prefix(NextHomeFeed.sectionCardLimit)))[0]
            return (block, Array(cards.dropFirst(NextHomeFeed.sectionCardLimit)))
        }
    }

    /// The element id of a section, and back.
    static func elementID(_ sectionID: String) -> String { "zine-" + sectionID }
    static func sectionID(_ elementID: String) -> String? {
        elementID.hasPrefix("zine-") ? String(elementID.dropFirst(5)) : nil
    }

    /// A card with the note in place of its description.
    static func card(_ card: NextHomeCard, note: String?, author: String?) -> NextCardItem? {
        guard var item = NextCardItem(card) else { return nil }
        if let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            item.description = author.map { "\($0): \(note)" } ?? note
            item.note = item.description
        }
        return item
    }

    /// The owner's draft as sections of cards.
    static func sections(_ zine: NextZine, author: String?) -> [Section] {
        zine.sections.map { section in
            Section(
                id: section.id, title: section.title, layout: section.layout,
                cards: section.items.compactMap { entry in
                    zine.cards[entry.itemId].flatMap { card($0, note: entry.note, author: author) }
                })
        }
    }

    /// A published copy as sections of cards.
    static func sections(_ shared: NextSharedZine) -> [Section] {
        (shared.sections ?? []).map { section in
            Section(
                id: section.id, title: section.title, layout: section.layout,
                cards: section.cards.compactMap { card($0.card, note: $0.note, author: shared.author.name) })
        }
    }
}
