import Foundation

// Response types for the new API (`apps/api`, `/v1`). Independent of the previous app's
// `/api/v1` models: screens rebuilt on the new backend use only these. Decoding is lenient about
// fields the screens do not need, so additions on the server do not break older builds.

struct NextProgress: Decodable, Hashable, Sendable {
    var position: Double?
    var unit: String?
    var completedAt: String?
}

/// A creator arrives as a plain name or as `{ "name": ... }`.
struct NextCreator: Decodable, Hashable, Sendable {
    var name: String

    init(name: String) { self.name = name }

    init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            self.name = name
            return
        }
        struct Named: Decodable { var name: String }
        name = try Named(from: decoder).name
    }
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
    /// `resume`, `recent` or `collection`.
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

/// An item from `GET /v1/items`, reduced to what the rebuilt screens read.
struct NextItem: Decodable, Hashable, Identifiable, Sendable {
    var id: String
    /// `saved`, `received` or `dismissed`.
    var status: String
    var archived: Bool
    var savedAt: String?
    var progress: NextProgress
    var content: NextContent

    var asHomeCard: NextHomeCard {
        NextHomeCard(id: id, savedAt: savedAt, progress: progress, content: content)
    }

    var isOpenSave: Bool { status == "saved" && !archived && progress.completedAt == nil }
    var isWaitingInInbox: Bool { status == "received" && !archived }
}

struct NextItemPage: Decodable, Hashable, Sendable {
    var items: [NextItem]
    var nextCursor: String?
}
