import Foundation

// Sharing one item by link (`apps/api/docs/item-shares.md`): `POST /v1/items/{id}/share` gives
// the owner `https://myzine.app/s/<code>`, the same link each time for the same item. Whoever
// opens it sees what the item is and can save it to their own library. Nothing lands in anyone's
// Inbox and nobody is connected.

/// The owner's link to one item.
struct NextItemShare: Decodable, Hashable, Sendable {
    var code: String
    var url: String
}

/// What an item link opens: the item's card without the sharer's state, and who shared it.
struct NextSharedItem: Decodable, Sendable {
    struct Author: Decodable, Hashable, Sendable { var name: String? }
    var code: String
    var url: String
    var author: Author
    var card: NextHomeCard
}

extension NextAPIClient {
    /// `POST /v1/items/{id}/share`: the item's link, made the first time.
    func shareItem(id: String, authorName: String?) async throws -> NextItemShare {
        struct Body: Encodable, Sendable { var authorName: String? }
        return try await send(
            "POST", "/v1/items/" + Self.pathSegment(id) + "/share", body: Body(authorName: authorName))
    }

    /// `GET /v1/shared/items/{code}`: what someone's item link shows.
    func sharedItem(code: String) async throws -> NextSharedItem {
        try await get("/v1/shared/items/" + Self.pathSegment(code))
    }
}

/// Item links: `https://myzine.app/s/<code>`.
enum NextItemLink {
    static func code(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              ["myzine.app", "www.myzine.app"].contains(components.host?.lowercased() ?? "") else { return nil }
        let parts = components.path.split(separator: "/")
        guard parts.count == 2, parts[0] == "s" else { return nil }
        let code = String(parts[1])
        guard (6...32).contains(code.count),
              code.unicodeScalars.allSatisfy({ CharacterSet.lowercaseLetters.contains($0) || CharacterSet.decimalDigits.contains($0) }),
              code.lowercased() == code
        else { return nil }
        return code
    }
}

struct NextItemLinkRequest: Identifiable, Equatable, Sendable {
    let id = UUID()
    let code: String
}
