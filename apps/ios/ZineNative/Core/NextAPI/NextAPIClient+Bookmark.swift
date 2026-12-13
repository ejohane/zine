import Foundation

/// "More from this creator" as three raw pages, newest first, before the creator-name check.
struct NextSiblingPages: Codable, Hashable, Sendable {
    /// Saves not finished and not archived (up to 30).
    var saved: [NextItem]
    /// What waits in the inbox (up to 12).
    var feed: [NextItem]
    /// Finished saves (up to 12).
    var finished: [NextItem]

    /// The lists as the server would answer them once `item` is as given: the item leaves every
    /// list and joins the front of the ones its state now belongs to (the filters `siblings`
    /// asks for: unfinished unarchived saves; inbox items; finished items). Items not in the
    /// lists already are only moved, never added, since the lists are one creator's.
    func applying(_ item: NextItem) -> NextSiblingPages {
        let all = saved + feed + finished
        guard all.contains(where: { $0.id == item.id }) else { return self }
        let finishedNow = item.progress.completedAt != nil
        func place(_ list: [NextItem], belongs: Bool) -> [NextItem] {
            let rest = list.filter { $0.id != item.id }
            return belongs ? [item] + rest : rest
        }
        return NextSiblingPages(
            saved: place(saved, belongs: item.status == "saved" && !item.archived && !finishedNow),
            feed: place(feed, belongs: item.status == "received"),
            finished: place(finished, belongs: finishedNow))
    }

    var isEmpty: Bool { saved.isEmpty && feed.isEmpty && finished.isEmpty }
}

// The bookmark page's calls, mirroring `apps/next-web/src/live-api.ts`. `GET /v1/items` reads only
// the query names it knows (`status`, `archived`, `type`, `platform`, `creator`, `completed`, `url`,
// `limit`, `cursor`, ...), and a bad value for one of them is a 422, so only those are sent.
extension NextAPIClient {
    private static func itemPath(_ id: String, _ suffix: String = "") -> String {
        "/v1/items/" + pathSegment(id) + suffix
    }

    /// `GET /v1/items/{id}`. An id merged into another item answers with that item, so the
    /// returned `id` can differ from the one asked for.
    func item(id: String) async throws -> NextItem {
        try await get(Self.itemPath(id))
    }

    /// Other items by one creator on one service, as the web's three `byCreator` calls. The server
    /// matches the creator name exactly; callers still check it, as the web does.
    func siblings(creator: String, platform: String) async throws -> NextSiblingPages {
        async let saved = byCreator(creator, platform, [("completed", "false"), ("archived", "false")], limit: 30)
        async let feed = byCreator(creator, platform, [("status", "received")], limit: 12)
        async let finished = byCreator(creator, platform, [("completed", "true")], limit: 12)
        return try await NextSiblingPages(saved: saved.items, feed: feed.items, finished: finished.items)
    }

    private func byCreator(
        _ creator: String, _ platform: String, _ filter: [(String, String)], limit: Int
    ) async throws -> NextItemPage {
        var query = [
            URLQueryItem(name: "creator", value: creator),
            URLQueryItem(name: "platform", value: platform),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        query += filter.map { URLQueryItem(name: $0.0, value: $0.1) }
        return try await get("/v1/items", query: query)
    }

    /// The item already in Zine for a link: a save (archived or not) first, then something waiting
    /// in the inbox; nil when there is neither. The server identifies the link the way it does on
    /// save, so a different spelling of the same video or post still matches. A link the server
    /// cannot identify (a 422) is reported as no match.
    func item(matchingURL url: String) async throws -> NextItem? {
        for status in ["saved", "received"] {
            let page: NextItemPage
            do {
                page = try await get("/v1/items", query: [
                    URLQueryItem(name: "url", value: url),
                    URLQueryItem(name: "status", value: status),
                    URLQueryItem(name: "limit", value: "1"),
                ])
            } catch let NextAPIError.service(code, _, _, _) where code == 422 {
                return nil
            }
            if let first = page.items.first { return first }
        }
        return nil
    }

    // The changes below answer with partial records, not the item (`apps/api/src/items.ts`
    // `patchCanonicalItem` and `updateCanonicalProgress`, `apps/api/src/personal.ts` context POST).
    // Like the web (`LiveApp.tsx`, `BookmarkPage.tsx`), the page reads the item again after each
    // change instead of reading these answers, so a 2xx is enough and the body is not decoded.

    /// `PATCH /v1/items/{id}` with any of `status` and `archived`. The API answers
    /// `{"id","status","archived"}` (`ItemPatchResult` in its OpenAPI document).
    func patchItem(id: String, _ patch: NextItemPatch) async throws {
        try await change("PATCH", Self.itemPath(id), body: patch)
    }

    /// `POST /v1/items/{id}/opened`: the owner opened the item where it lives. The API keeps the
    /// latest open per item (`OpenRecorded`) and adds it to the usage history with where it came
    /// from (`context`: surface, section, position, edition, destination). An empty context sends
    /// no body, as older builds did.
    func recordOpen(itemID: String, context: NextOpenContext = NextOpenContext()) async throws {
        try await change("POST", Self.itemPath(itemID, "/opened"), body: context.isEmpty ? nil : context)
    }

    /// `GET /v1/items/opened`: open items (saved or in the inbox, not archived, not finished),
    /// most recently opened first (`OpenedItemList`). The home screen widget shows these.
    func recentlyOpened(limit: Int = 6) async throws -> [NextItem] {
        // One item this build cannot read is dropped rather than emptying the widget.
        struct Page: Decodable { var items: NextLossyArray<NextItem> }
        let page: Page = try await get("/v1/items/opened", query: [URLQueryItem(name: "limit", value: String(limit))])
        return page.items.values
    }

    /// Saves an item from the inbox (`{"status":"saved"}`).
    func setStatusSaved(itemID: String) async throws {
        try await patchItem(id: itemID, .save)
    }

    /// Archives a save, or brings it back (`{"archived":...}`).
    func setArchived(itemID: String, _ archived: Bool) async throws {
        try await patchItem(id: itemID, .archive(archived))
    }

    /// `PATCH /v1/items/{id}/progress` with `{"completed":...}`. The API answers with the progress
    /// record alone: `{"position","unit","completedAt","updatedAt"}` (`Progress`).
    func setCompleted(itemID: String, _ completed: Bool) async throws {
        struct Body: Encodable, Sendable { var completed: Bool }
        try await change("PATCH", Self.itemPath(itemID, "/progress"), body: Body(completed: completed))
    }

    /// `POST /v1/items/{id}/context` with `{"text":...,"origin":"explicit"}`: a note of your own.
    /// The API answers 201 with the new entry (`Context`).
    func addNote(itemID: String, text: String) async throws {
        struct Body: Encodable, Sendable { var text: String; var origin = "explicit" }
        try await change("POST", Self.itemPath(itemID, "/context"), body: Body(text: text))
    }

    /// The `value` of `GET /v1/items/{id}/{field}` (`transcript`, `article` or `thread`), decoded as
    /// the caller's type. A 404 means there is none; a 409 means it is still being prepared.
    func material<T: Decodable>(itemID: String, field: String, as type: T.Type = T.self) async throws -> T {
        let material: NextMaterial<T> = try await get(Self.itemPath(itemID, "/" + Self.pathSegment(field)))
        return material.value
    }
}
