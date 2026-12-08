import Foundation

// The Library and creator pages' calls. `GET /v1/creators` and `GET /v1/library` arrived with
// these pages; a server from before them answers 404, and the `...OrDerived` calls then work the
// same answers out from item pages, so an older server never breaks either page.
extension NextAPIClient {
    /// The most `GET /v1/items` hands out per page.
    static let maxPageSize = 100

    // MARK: Items

    /// One page of `GET /v1/items` with the given filters.
    func items(_ query: NextItemQuery) async throws -> NextItemPage {
        try await get("/v1/items", query: query.queryItems)
    }

    /// Every page of a query, up to `cap` items, in the server's order (newest first).
    func allItems(_ query: NextItemQuery, cap: Int = 1000) async throws -> (items: [NextItem], complete: Bool) {
        var query = query
        query.limit = Self.maxPageSize
        var items: [NextItem] = []
        while true {
            try Task.checkCancellation()
            let page = try await self.items(query)
            items += page.items
            guard let cursor = page.nextCursor, !page.items.isEmpty else { return (items, true) }
            if items.count >= cap { return (items, false) }
            query.cursor = cursor
        }
    }

    // MARK: Creators

    /// `GET /v1/creators`.
    func creators(
        sort: NextCreatorSort = .recent, types: [String] = [], limit: Int = 50, cursor: String? = nil
    ) async throws -> NextCreatorList {
        var query = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "sort", value: sort.rawValue),
        ]
        if !types.isEmpty { query.append(URLQueryItem(name: "type", value: types.joined(separator: ","))) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await get("/v1/creators", query: query)
    }

    /// `GET /v1/creators?name=`: the creator shown under exactly this name, or nil.
    func creator(named name: String) async throws -> NextCreatorRecord? {
        let list: NextCreatorList = try await get("/v1/creators", query: [URLQueryItem(name: "name", value: name)])
        return list.creators.first { $0.name == name } ?? list.creators.first
    }

    /// The creator record, from `GET /v1/creators` or, on a server without it, from their items
    /// (`NextLibraryDerivation.creator`). `items` are their items when the caller already has them.
    func creatorOrDerived(named name: String, items known: [NextItem]? = nil) async throws -> NextCreatorRecord? {
        do {
            return try await creator(named: name)
        } catch let error where Self.isMissingEndpoint(error) {
            let items: [NextItem]
            if let known {
                items = known
            } else {
                async let saved = allItems(NextItemQuery(creator: name), cap: 300)
                async let inbox = self.items(NextItemQuery(status: "received", archived: false, creator: name, limit: Self.maxPageSize))
                items = try await saved.items + inbox.items
            }
            return NextLibraryDerivation.creator(named: name, from: items)
        }
    }

    /// The creators list, from `GET /v1/creators` or, without it, grouped from recent saves.
    func creatorsOrDerived(sort: NextCreatorSort = .recent, types: [String] = [], limit: Int = 50) async throws -> NextCreatorList {
        do {
            return try await creators(sort: sort, types: types, limit: limit)
        } catch let error where Self.isMissingEndpoint(error) {
            let items = try await allItems(NextItemQuery(types: types), cap: 400).items
            let creators = NextLibraryDerivation.creators(from: items, sort: sort)
            return NextCreatorList(creators: Array(creators.prefix(limit)), nextCursor: nil)
        }
    }

    // MARK: Library

    /// `GET /v1/library`.
    func library(types: [String] = []) async throws -> NextLibrarySummary {
        let query = types.isEmpty ? [] : [URLQueryItem(name: "type", value: types.joined(separator: ","))]
        return try await get("/v1/library", query: query)
    }

    /// The shelf counts, from `GET /v1/library` or, without it, counted from the first page of
    /// each list (`isExact` false: a full page reads as "100+").
    func libraryOrDerived(types: [String] = []) async throws -> NextLibrarySummary {
        do {
            return try await library(types: types)
        } catch let error where Self.isMissingEndpoint(error) {
            let page = Self.maxPageSize
            async let open = items(NextItemQuery(archived: false, completed: false, types: types, limit: page))
            async let finished = items(NextItemQuery(completed: true, types: types, limit: page))
            async let archived = items(NextItemQuery(archived: true, types: types, limit: page))
            async let inbox = items(NextItemQuery(status: "received", archived: false, types: types, limit: page))
            async let tags = (try? self.tags()) ?? NextTagList(tags: [])
            let lists = try await (open, finished, archived, inbox)
            return NextLibraryDerivation.summary(
                open: lists.0.items, finished: lists.1.items, archived: lists.2.items, inbox: lists.3.items,
                tags: await tags.tags.count)
        }
    }

    /// `GET /v1/tags`: every tag with its count, most used first.
    func tags() async throws -> NextTagList {
        try await get("/v1/tags")
    }

    /// `GET /v1/collections`.
    func collections(limit: Int = 50) async throws -> NextCollectionList {
        try await get("/v1/collections", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    /// `POST /v1/collections`: a new, empty collection.
    func createCollection(name: String) async throws -> NextCollection {
        struct Body: Encodable, Sendable { var name: String }
        return try await send("POST", "/v1/collections", body: Body(name: name))
    }

    /// `GET /v1/collections/{id}/items`: members in order.
    func collectionItems(id: String, limit: Int = 100, cursor: String? = nil) async throws -> NextOrderedItems {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await get("/v1/collections/" + Self.pathSegment(id) + "/items", query: query)
    }

    // MARK: Search

    /// `POST /v1/items/search`, hybrid, over saves (archived ones included) of the given types,
    /// optionally one creator's.
    func search(_ text: String, types: [String] = [], creator: String? = nil, limit: Int = 30) async throws -> NextSearchResult {
        struct Filters: Encodable, Sendable {
            var status = "saved"
            var types: [String]?
            var creator: String?
        }
        struct Body: Encodable, Sendable {
            var query: String
            var match = "hybrid"
            var filters: Filters
            var limit: Int
        }
        let body = Body(
            query: text, filters: Filters(types: types.isEmpty ? nil : types, creator: creator), limit: min(50, limit))
        return try await send("POST", "/v1/items/search", body: body)
    }

    // MARK: Following

    /// `POST /v1/sources/resolve`: the source behind a profile address, with its routes.
    func resolveSource(url: String) async throws -> NextResolvedSource {
        struct Body: Encodable, Sendable { var url: String }
        return try await send("POST", "/v1/sources/resolve", body: Body(url: url))
    }

    /// `POST /v1/subscriptions`: new arrivals go to the inbox (`autoSave: false`).
    func subscribe(sourceID: String, routeID: String) async throws -> NextSubscriptionCreated {
        struct Body: Encodable, Sendable {
            var sourceId: String
            var routeId: String
            var autoSave = false
        }
        return try await send("POST", "/v1/subscriptions", body: Body(sourceId: sourceID, routeId: routeID))
    }

    /// Follows a creator by their profile address: resolve, then subscribe on the feed route.
    func follow(profileURL: String) async throws -> NextSubscriptionCreated {
        let source = try await resolveSource(url: profileURL)
        guard let route = source.followRoute else {
            throw NextAPIError.service(
                status: 422, code: "no_route", message: "Zine can't follow this creator yet.", requestID: nil)
        }
        var created = try await subscribe(sourceID: source.id, routeID: route.id)
        if created.sourceId == nil { created.sourceId = source.id }
        return created
    }

    /// `DELETE /v1/subscriptions/{id}`. Items already delivered stay.
    func unsubscribe(id: String) async throws {
        try await change("DELETE", "/v1/subscriptions/" + Self.pathSegment(id))
    }

    /// A 404 for the route itself (an older server), not a missing resource: worth a fallback.
    static func isMissingEndpoint(_ error: Error) -> Bool {
        if case let NextAPIError.service(status, _, _, _) = error { return status == 404 || status == 405 }
        return false
    }
}
