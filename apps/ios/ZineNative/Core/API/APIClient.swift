import Foundation

extension Notification.Name {
    static let zineBookmarkSaved = Notification.Name("app.zine.bookmarkSaved")
}

struct LibraryQuery: Hashable, Codable {
    var search = ""
    var isFinished = false
    var includesFinished = false
    var provider: Provider?
    var contentType: ContentType?

    var cacheKey: String {
        [
            search.trimmingCharacters(in: .whitespacesAndNewlines),
            includesFinished ? "all-statuses" : String(isFinished),
            provider?.rawValue ?? "all",
            contentType?.rawValue ?? "all",
        ].joined(separator: "|")
    }
}

extension LibraryQuery {
    private enum CodingKeys: String, CodingKey {
        case search, isFinished, includesFinished, provider, contentType
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        search = try values.decodeIfPresent(String.self, forKey: .search) ?? ""
        isFinished = try values.decodeIfPresent(Bool.self, forKey: .isFinished) ?? false
        includesFinished = try values.decodeIfPresent(Bool.self, forKey: .includesFinished) ?? false
        provider = try values.decodeIfPresent(Provider.self, forKey: .provider)
        contentType = try values.decodeIfPresent(ContentType.self, forKey: .contentType)
    }
}

struct InboxQuery: Hashable {
    var provider: Provider?
    var contentType: ContentType?

    var cacheKey: String {
        [
            provider?.rawValue ?? "all",
            contentType?.rawValue ?? "all",
        ].joined(separator: "|")
    }
}

struct APIClient {
    typealias TokenProvider = () async throws -> String

    let bookmarkState = BookmarkMutationState()

    let baseURL: URL
    let tokenProvider: TokenProvider
    var session: URLSession
    private let articleBodyCache: ArticleBodyCache?
    private let bookmarkMutationOutbox: OfflineBookmarkMutationOutbox?
    private let articleContentRequests: ArticleContentRequestCoordinator

    init(
        baseURL: URL,
        tokenProvider: @escaping TokenProvider,
        session: URLSession = .shared,
        articleBodyCache: ArticleBodyCache? = nil,
        bookmarkMutationOutbox: OfflineBookmarkMutationOutbox? = nil
    ) {
        self.baseURL = baseURL
        self.tokenProvider = tokenProvider
        self.session = session
        self.articleBodyCache = articleBodyCache
        self.bookmarkMutationOutbox = bookmarkMutationOutbox
        articleContentRequests = ArticleContentRequestCoordinator()
    }

    func getHome() async throws -> HomeResponse {
        let response: HomeResponse = try await request(url: baseURL.appending(path: "/api/v1/home"))
        return await overlayHome(response)
    }

    func overlayHome(_ response: HomeResponse) async -> HomeResponse {
        guard let bookmarkMutationOutbox else { return response }
        let hiddenIDs = await bookmarkMutationOutbox.hiddenHomeItemIDs()
        let pending = await bookmarkMutationOutbox.pendingMutations()
        let archivedIDs = Set(pending.filter { $0.kind == .archive }.map(\.bookmarkID))
        let finishedStates = Dictionary(pending.compactMap { mutation -> (String, Bool)? in
            guard mutation.kind == .finished, let finished = mutation.isFinished else { return nil }
            return (mutation.bookmarkID, finished)
        }, uniquingKeysWith: { _, latest in latest })
        return Self.filterHome(response, hiding: hiddenIDs, hidingFromCollections: archivedIDs, collectionFinishedStates: finishedStates)
    }

    func getEditorialToday() async throws -> EditorialTodayResponse {
        try await request(url: baseURL.appending(path: "/api/v1/editorial/today"))
    }

    func getPeopleDailyToday() async throws -> PeopleDailyOverviewResponse {
        try await request(url: baseURL.appending(path: "/api/v1/today"))
    }

    func getPeopleDailySection(id: String) async throws -> PeopleDailySectionResponse {
        try await request(
            url: baseURL.appending(path: "/api/v1/today/sections/\(id)")
        )
    }

    func getDailyFeed(date: String? = nil) async throws -> DailyFeedResponse {
        var components = URLComponents(
            url: baseURL.appending(path: "/api/v1/today/feed"),
            resolvingAgainstBaseURL: false
        )!
        if let date {
            components.queryItems = [URLQueryItem(name: "date", value: date)]
        }
        return try await request(url: components.url!)
    }

    func getDailyAuthorActivity(
        authorKey: String,
        date: String,
        range: DailyAuthorRange
    ) async throws -> DailyAuthorActivityResponse {
        var components = URLComponents(
            url: baseURL.appending(path: "/api/v1/today/authors/\(authorKey)"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "date", value: date),
            URLQueryItem(name: "range", value: range.rawValue),
        ]
        return try await request(url: components.url!)
    }

    func listEditorialExperiments(limit: Int = 20) async throws -> EditorialExperimentListResponse {
        var components = URLComponents(
            url: baseURL.appending(path: "/api/v1/editorial/experiments"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "limit", value: String(limit))]
        return try await request(url: components.url!)
    }

    func getEditorialExperimentPreview(
        experimentID: String,
        variantID: String
    ) async throws -> EditorialExperimentPreviewResponse {
        try await request(
            url: baseURL.appending(
                path: "/api/v1/editorial/experiments/\(experimentID)/variants/\(variantID)"
            )
        )
    }

    func submitEditorialExperimentDecision(
        experimentID: String,
        preference: EditorialExperimentPreference,
        notes: String,
        clientEventID: String
    ) async throws -> EditorialExperimentDecisionResponse {
        var request = URLRequest(
            url: baseURL.appending(path: "/api/v1/editorial/experiments/\(experimentID)/decision")
        )
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(
            EditorialExperimentDecisionRequest(
                clientEventId: clientEventID,
                preference: preference,
                notes: notes
            )
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await send(request)
    }

    func sendEditorialFeedback(
        _ feedback: EditorialFeedbackRequest
    ) async throws -> EditorialFeedbackResponse {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/editorial/feedback"))
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(feedback)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await send(request)
    }

    func saveBookmark(url: URL) async throws -> EditorialBookmarkSaveResult {
        let archives = await bookmarkMutationOutbox?.pendingMutations().filter { $0.kind == .archive } ?? []
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/bookmarks"))
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(
            SaveEditorialBookmarkRequest(url: url.absoluteString, tags: [])
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let result: EditorialBookmarkSaveResult = try await send(request)
        for mutation in archives where mutation.bookmarkID == result.bookmark.userItemId {
            await bookmarkMutationOutbox?.remove(mutation)
        }
        await MainActor.run {
            NotificationCenter.default.post(name: .zineBookmarkSaved, object: nil)
        }
        return result
    }

    func startSyncJob() async throws -> NativeSyncStart {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/sync-jobs"))
        request.httpMethod = "POST"
        return try await send(request)
    }

    func activeSyncJob() async throws -> NativeSyncActive {
        try await request(url: baseURL.appending(path: "/api/v1/sync-jobs/active"))
    }

    func syncJob(id: String) async throws -> NativeSyncStatus {
        guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            throw CommandError("invalid_sync_job_id")
        }
        return try await request(url: baseURL.appending(path: "/api/v1/sync-jobs/\(id)"))
    }

    func listBookmarks(
        query: LibraryQuery,
        cursor: String? = nil,
        limit: Int = 30
    ) async throws -> PaginatedBookmarksResponse {
        if query.includesFinished {
            let page = cursor.flatMap { Data(base64Encoded: $0) }
                .flatMap { try? JSONDecoder().decode(AllBookmarksCursor.self, from: $0) }
            var unfinishedQuery = query
            unfinishedQuery.includesFinished = false
            unfinishedQuery.isFinished = false
            var finishedQuery = unfinishedQuery
            finishedQuery.isFinished = true
            async let unfinished = page?.unfinishedDone == true
                ? PaginatedBookmarksResponse(items: [], nextCursor: nil)
                : listBookmarks(query: unfinishedQuery, cursor: page?.unfinished, limit: limit)
            async let finished = page?.finishedDone == true
                ? PaginatedBookmarksResponse(items: [], nextCursor: nil)
                : listBookmarks(query: finishedQuery, cursor: page?.finished, limit: limit)
            let (first, second) = try await (unfinished, finished)
            let next = AllBookmarksCursor(
                unfinished: first.nextCursor, finished: second.nextCursor,
                unfinishedDone: first.nextCursor == nil, finishedDone: second.nextCursor == nil
            )
            let nextCursor = next.unfinishedDone && next.finishedDone
                ? nil : try JSONEncoder().encode(next).base64EncodedString()
            var seen = Set<String>()
            let merged = (first.items + second.items).filter { seen.insert($0.id).inserted }
                .sorted { ($0.bookmarkedAt ?? $0.ingestedAt) > ($1.bookmarkedAt ?? $1.ingestedAt) }
            return PaginatedBookmarksResponse(items: merged, nextCursor: nextCursor)
        }
        var components = URLComponents(
            url: baseURL.appending(path: "/api/v1/bookmarks"),
            resolvingAgainstBaseURL: false
        )!
        var items = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "isFinished", value: String(query.isFinished)),
        ]
        if !query.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "search", value: query.search))
        }
        if let provider = query.provider {
            items.append(URLQueryItem(name: "provider", value: provider.rawValue))
        }
        if let contentType = query.contentType {
            items.append(URLQueryItem(name: "contentType", value: contentType.rawValue))
        }
        if let cursor {
            items.append(URLQueryItem(name: "cursor", value: cursor))
        }
        components.queryItems = items
        let response: PaginatedBookmarksResponse = try await request(url: components.url!)
        guard let bookmarkMutationOutbox else { return response }
        return PaginatedBookmarksResponse(
            items: await bookmarkMutationOutbox.overlay(response.items, matching: query),
            nextCursor: response.nextCursor
        )
    }

    func listOpenedBookmarks(
        contentType: ContentType? = nil,
        cursor: String? = nil,
        limit: Int = 30
    ) async throws -> PaginatedBookmarksResponse {
        var components = URLComponents(
            url: baseURL.appending(path: "/api/v1/bookmarks/opened"),
            resolvingAgainstBaseURL: false
        )!
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let contentType {
            items.append(URLQueryItem(name: "contentType", value: contentType.rawValue))
        }
        if let cursor {
            items.append(URLQueryItem(name: "cursor", value: cursor))
        }
        components.queryItems = items
        let response: PaginatedBookmarksResponse = try await request(url: components.url!)
        return await overlayUnfinishedBookmarks(response, contentType: contentType)
    }

    func listQuickWinBookmarks(
        contentType: ContentType? = nil,
        cursor: String? = nil,
        limit: Int = 30
    ) async throws -> PaginatedBookmarksResponse {
        var components = URLComponents(
            url: baseURL.appending(path: "/api/v1/bookmarks/quick-wins"),
            resolvingAgainstBaseURL: false
        )!
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let contentType {
            items.append(URLQueryItem(name: "contentType", value: contentType.rawValue))
        }
        if let cursor {
            items.append(URLQueryItem(name: "cursor", value: cursor))
        }
        components.queryItems = items
        let response: PaginatedBookmarksResponse = try await request(url: components.url!)
        return await overlayUnfinishedBookmarks(response, contentType: contentType)
    }

    func listCollectionItems(
        id: String,
        contentType: ContentType? = nil,
        cursor: String? = nil,
        limit: Int = 30
    ) async throws -> PaginatedBookmarksResponse {
        var components = URLComponents(
            url: baseURL.appending(path: "/api/v1/collections/\(id)/items"),
            resolvingAgainstBaseURL: false
        )!
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let contentType {
            items.append(URLQueryItem(name: "contentType", value: contentType.rawValue))
        }
        if let cursor {
            items.append(URLQueryItem(name: "cursor", value: cursor))
        }
        components.queryItems = items
        let response: PaginatedBookmarksResponse = try await request(url: components.url!)
        guard let bookmarkMutationOutbox else { return response }
        return PaginatedBookmarksResponse(
            items: await bookmarkMutationOutbox.overlay(response.items, matching: LibraryQuery(includesFinished: true, contentType: contentType), insertMissing: false),
            nextCursor: response.nextCursor,
            completionMembership: response.completionMembership)
    }

    func listInbox(
        query: InboxQuery,
        cursor: String? = nil,
        limit: Int = 30
    ) async throws -> PaginatedBookmarksResponse {
        var components = URLComponents(
            url: baseURL.appending(path: "/api/v1/inbox"),
            resolvingAgainstBaseURL: false
        )!
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let provider = query.provider {
            items.append(URLQueryItem(name: "provider", value: provider.rawValue))
        }
        if let contentType = query.contentType {
            items.append(URLQueryItem(name: "contentType", value: contentType.rawValue))
        }
        if let cursor {
            items.append(URLQueryItem(name: "cursor", value: cursor))
        }
        components.queryItems = items
        return try await request(url: components.url!)
    }

    func getBookmark(id: String) async throws -> Bookmark {
        let response: BookmarkResponse = try await request(
            url: baseURL.appending(path: "/api/v1/bookmarks/\(id)")
        )
        guard let bookmarkMutationOutbox else { return await bookmarkState.overlay(response.item) }
        guard let overlaid = await bookmarkMutationOutbox.overlay(response.item) else {
            throw APIError.server(
                status: 404,
                message: "This bookmark was removed on this device.",
                code: nil
            )
        }
        return await bookmarkState.overlay(overlaid)
    }

    func getBookmarkSubscriptionSettings(id: String) async throws -> BookmarkSubscriptionSettings? {
        let response: BookmarkSubscriptionSettingsResponse = try await request(
            url: baseURL.appending(path: "/api/v1/bookmarks/\(id)/subscription-settings")
        )
        return response.subscription
    }

    func setBookmarkSubscriptionAutoBookmark(
        _ settings: BookmarkSubscriptionSettings,
        enabled: Bool
    ) async throws {
        switch settings.provider {
        case .youtube, .spotify:
            guard let source = SubscriptionSource(rawValue: settings.provider.rawValue) else {
                throw APIError.invalidResponse
            }
            try await setProviderSubscriptionAutoBookmark(
                id: settings.sourceId,
                provider: source,
                enabled: enabled
            )
        case .gmail:
            try await updateNewsletter(
                id: settings.sourceId,
                action: enabled ? "auto_bookmark_on" : "auto_bookmark_off"
            )
        case .rss:
            try await updateRssFeed(
                id: settings.sourceId,
                action: enabled ? "auto_bookmark_on" : "auto_bookmark_off"
            )
        case .substack, .web, .x:
            throw APIError.invalidResponse
        }
    }

    func getCreator(id: String) async throws -> CreatorResponse {
        try await request(url: baseURL.appending(path: "/api/v1/creators/\(id)"))
    }

    func listCreatorBookmarks(
        creatorId: String,
        cursor: String? = nil,
        isFinished: Bool? = nil,
        limit: Int = 30
    ) async throws -> PaginatedBookmarksResponse {
        var components = URLComponents(
            url: baseURL.appending(path: "/api/v1/creators/\(creatorId)/bookmarks"),
            resolvingAgainstBaseURL: false
        )!
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor {
            items.append(URLQueryItem(name: "cursor", value: cursor))
        }
        if let isFinished {
            items.append(URLQueryItem(name: "isFinished", value: String(isFinished)))
        }
        components.queryItems = items
        return try await request(url: components.url!)
    }

    func getCreatorLatestContent(id: String) async throws -> CreatorLatestContentResponse {
        try await request(
            url: baseURL.appending(path: "/api/v1/creators/\(id)/latest-content")
        )
    }

    func setFinished(id: String, isFinished: Bool, bookmark: Bookmark? = nil) async throws -> FinishedStateResponse.FinishedBookmark {
        try await setFinishedWithReceipt(id: id, isFinished: isFinished, bookmark: bookmark).value
    }

    func setFinishedWithReceipt(
        id: String,
        isFinished: Bool,
        bookmark: Bookmark? = nil,
        previousFinished: Bool? = nil,
        previousFinishedAt: String? = nil
    ) async throws -> NativeMutationReceipt<FinishedStateResponse.FinishedBookmark> {
        let transaction: BookmarkMutationState.Transaction?
        if let bookmark {
            transaction = try await bookmarkState.begin(bookmark, finished: isFinished)
        } else if let previousFinished {
            transaction = try await bookmarkState.begin(id: id, previous: .init(isFinished: previousFinished, finishedAt: previousFinishedAt, state: "BOOKMARKED"), finished: isFinished)
        } else { transaction = nil }
        do {
            let receipt = try await performFinished(id: id, isFinished: isFinished, bookmark: bookmark)
            if let transaction { await bookmarkState.commit(transaction, isFinished: receipt.value.isFinished, finishedAt: receipt.value.finishedAt) }
            return receipt
        } catch {
            if let transaction { await bookmarkState.rollback(transaction) }
            throw error
        }
    }

    private func performFinished(id: String, isFinished: Bool, bookmark: Bookmark?) async throws -> NativeMutationReceipt<FinishedStateResponse.FinishedBookmark> {
        guard let bookmarkMutationOutbox else {
            return NativeMutationReceipt(value: try await sendFinished(id: id, isFinished: isFinished), delivery: .serverCommitted)
        }
        let mutation = await bookmarkMutationOutbox.stageFinished(
            bookmarkID: id,
            isFinished: isFinished,
            bookmark: bookmark
        )

        do {
            let response = try await sendFinished(id: id, isFinished: isFinished)
            await bookmarkMutationOutbox.remove(mutation)
            return NativeMutationReceipt(value: response, delivery: .serverCommitted)
        } catch where error.isRetryableOfflineMutationFailure {
            return NativeMutationReceipt(value: FinishedStateResponse.FinishedBookmark(
                id: id,
                itemId: bookmark?.itemId ?? id,
                isFinished: isFinished,
                finishedAt: isFinished ? mutation.createdAt : nil
            ), delivery: .localPending)
        } catch {
            await bookmarkMutationOutbox.remove(mutation)
            throw error
        }
    }

    private func sendFinished(
        id: String,
        isFinished: Bool
    ) async throws -> FinishedStateResponse.FinishedBookmark {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/bookmarks/\(id)"))
        request.httpMethod = "PATCH"
        request.httpBody = try JSONEncoder().encode(["isFinished": isFinished])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response: FinishedStateResponse = try await send(request)
        return response.bookmark
    }

    func listTags() async throws -> [BookmarkTag] {
        do {
            let response: BookmarkTagsResponse = try await request(
                url: baseURL.appending(path: "/api/v1/tags")
            )
            await bookmarkMutationOutbox?.cacheKnownTags(response.tags)
            return response.tags
        } catch where error.isRetryableOfflineMutationFailure {
            guard let bookmarkMutationOutbox else { throw error }
            let tags = await bookmarkMutationOutbox.knownTags()
            guard !tags.isEmpty else { throw error }
            return tags
        }
    }

    func tagSuggestions(id: String) async throws -> [TagSuggestion] {
        let response: TagSuggestionsResponse = try await request(
            url: baseURL.appending(path: "/api/v1/bookmarks/\(id)/tag-suggestions")
        )
        return response.suggestions
    }

    func decideTagSuggestion(id: String, suggestionID: String, accept: Bool) async throws -> TagSuggestionDecisionResponse {
        // Deliver older offline tag replacements first so they cannot undo a new acceptance.
        let failures = await flushPendingBookmarkMutations()
        let pending = await bookmarkMutationOutbox?.pendingMutations() ?? []
        guard !failures.contains(where: { $0.hasPrefix(id + ":") }),
              !pending.contains(where: { $0.bookmarkID == id }) else {
            throw APIError.server(status: 409, message: "Sync your pending changes before updating suggestions.", code: "PENDING_BOOKMARK_CHANGES")
        }
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/bookmarks/\(id)/tag-suggestions/\(suggestionID)"))
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(["decision": accept ? "ACCEPTED" : "DISMISSED"])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response: TagSuggestionDecisionResponse = try await send(request)
        await bookmarkMutationOutbox?.cacheKnownTags(response.tags)
        return response
    }

    func setTags(id: String, tags: [String], bookmark: Bookmark? = nil) async throws -> [BookmarkTag] {
        try await setTagsWithReceipt(id: id, tags: tags, bookmark: bookmark).value
    }

    func setTagsWithReceipt(
        id: String,
        tags: [String],
        bookmark: Bookmark? = nil
    ) async throws -> NativeMutationReceipt<[BookmarkTag]> {
        let tags = try ReaderTagNames.validate(tags)
        guard let bookmarkMutationOutbox else {
            return NativeMutationReceipt(value: try await sendTags(id: id, tags: tags), delivery: .serverCommitted)
        }
        let mutation = await bookmarkMutationOutbox.stageTags(
            bookmarkID: id,
            tags: tags,
            bookmark: bookmark
        )

        do {
            let response = try await sendTags(id: id, tags: tags)
            await bookmarkMutationOutbox.cacheKnownTags(response)
            await bookmarkMutationOutbox.remove(mutation)
            return NativeMutationReceipt(value: response, delivery: .serverCommitted)
        } catch where error.isRetryableOfflineMutationFailure {
            return NativeMutationReceipt(value: OfflineBookmarkMutationOutbox.localTags(for: tags), delivery: .localPending)
        } catch {
            await bookmarkMutationOutbox.remove(mutation)
            throw error
        }
    }

    private func sendTags(id: String, tags: [String]) async throws -> [BookmarkTag] {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/bookmarks/\(id)/tags"))
        request.httpMethod = "PUT"
        request.httpBody = try JSONEncoder().encode(["tags": tags])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response: BookmarkTagsResponse = try await send(request)
        return response.tags
    }

    func archiveBookmark(id: String, bookmark: Bookmark? = nil) async throws {
        _ = try await archiveBookmarkWithReceipt(id: id, bookmark: bookmark)
    }

    func archiveBookmarkWithReceipt(id: String, bookmark: Bookmark? = nil) async throws -> NativeMutationDelivery {
        let transaction: BookmarkMutationState.Transaction? = if let bookmark { try await bookmarkState.begin(bookmark, state: "ARCHIVED") } else { nil }
        do {
            let delivery = try await performArchive(id: id, bookmark: bookmark)
            if let transaction { await bookmarkState.commit(transaction) }
            return delivery
        } catch {
            if let transaction { await bookmarkState.rollback(transaction) }
            throw error
        }
    }

    private func performArchive(id: String, bookmark: Bookmark?) async throws -> NativeMutationDelivery {
        guard let bookmarkMutationOutbox else {
            try await sendArchiveBookmark(id: id)
            return .serverCommitted
        }
        let mutation = await bookmarkMutationOutbox.stageArchive(
            bookmarkID: id,
            bookmark: bookmark
        )

        do {
            try await sendArchiveBookmark(id: id)
            await bookmarkMutationOutbox.remove(mutation)
            await articleBodyCache?.remove(bookmarkID: id)
            return .serverCommitted
        } catch where error.isRetryableOfflineMutationFailure {
            await articleBodyCache?.remove(bookmarkID: id)
            return .localPending
        } catch {
            await bookmarkMutationOutbox.remove(mutation)
            throw error
        }
    }

    private func sendArchiveBookmark(id: String) async throws {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/bookmarks/\(id)"))
        request.httpMethod = "DELETE"
        let _: EmptyResponse = try await send(request)
    }

    func bookmarkItem(id: String, bookmark: Bookmark? = nil) async throws {
        let transaction: BookmarkMutationState.Transaction? = if let bookmark { try await bookmarkState.begin(bookmark, state: "BOOKMARKED") } else { nil }
        do {
            try await performBookmarkItem(id: id)
            if let transaction { await bookmarkState.commit(transaction) }
        } catch {
            if let transaction { await bookmarkState.rollback(transaction) }
            throw error
        }
    }

    private func performBookmarkItem(id: String) async throws {
        let archives = await bookmarkMutationOutbox?.pendingMutations().filter { $0.bookmarkID == id && $0.kind == .archive } ?? []
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/inbox/\(id)/bookmark"))
        request.httpMethod = "POST"
        let _: EmptyResponse = try await send(request)
        for mutation in archives { await bookmarkMutationOutbox?.remove(mutation) }
    }

    func archiveInboxItem(id: String, bookmark: Bookmark? = nil) async throws {
        let transaction: BookmarkMutationState.Transaction? = if let bookmark { try await bookmarkState.begin(bookmark, state: "ARCHIVED") } else { nil }
        do {
            try await performArchiveInboxItem(id: id)
            if let transaction { await bookmarkState.commit(transaction) }
        } catch {
            if let transaction { await bookmarkState.rollback(transaction) }
            throw error
        }
    }

    private func performArchiveInboxItem(id: String) async throws {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/inbox/\(id)/archive"))
        request.httpMethod = "POST"
        let _: EmptyResponse = try await send(request)
    }

    func markOpened(id: String, interactionID: String = UUID().uuidString) async throws {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/bookmarks/\(id)/opened"))
        request.httpMethod = "POST"
        request.setValue(interactionID, forHTTPHeaderField: "X-Zine-Interaction-Id")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: EmptyResponse = try await send(request)
    }

    /// Records an open for the bookmark at one of these links and returns it: for screens that
    /// know an item by its link rather than its bookmark id (the new bookmark, creator and Library
    /// pages). A 404 means no bookmark of this account has any of these links.
    func markOpened(urls: [String], interactionID: String = UUID().uuidString) async throws -> Bookmark {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/bookmarks/opened-by-url"))
        request.httpMethod = "POST"
        request.setValue(interactionID, forHTTPHeaderField: "X-Zine-Interaction-Id")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["urls": urls])
        let response: BookmarkResponse = try await send(request)
        return await bookmarkState.overlay(response.item)
    }

    func getArticleContent(id: String) async throws -> ArticleContentResponse {
        let url = baseURL.appending(path: "/api/v1/bookmarks/\(id)/article-content")
        return try await articleContentRequests.response(
            bookmarkID: id,
            purpose: .reader
        ) {
            try await request(url: url)
        }
    }

    func warmArticleContent(id: String) async throws {
        if let cached = await cachedArticleContent(id: id),
           cached.readableContent != nil
        {
            return
        }

        let url = baseURL.appending(path: "/api/v1/bookmarks/\(id)/article-content")
        let response = try await articleContentRequests.response(
            bookmarkID: id,
            purpose: .warmup
        ) {
            try await request(url: url)
        }
        try Task.checkCancellation()
        await cacheArticleContent(response, id: id)
    }

    func cacheArticleContentForOffline(
        id: String,
        maximumAge: TimeInterval = 24 * 60 * 60
    ) async throws {
        guard let articleBodyCache else { return }
        guard await articleBodyCache.needsOfflineRefresh(
            bookmarkID: id,
            maximumAge: maximumAge
        ) else { return }

        let url = baseURL.appending(path: "/api/v1/bookmarks/\(id)/article-content")
        let response = try await articleContentRequests.response(
            bookmarkID: id,
            purpose: .warmup
        ) {
            try await request(url: url)
        }
        try Task.checkCancellation()
        await articleBodyCache.recordOfflineCheck(response, bookmarkID: id)
    }

    func requestArticleContent(id: String) async throws -> ArticleContentResponse {
        var request = URLRequest(
            url: baseURL.appending(path: "/api/v1/bookmarks/\(id)/article-content")
        )
        request.httpMethod = "POST"
        return try await send(request)
    }

    func updateProgress(id: String, fraction: Double) async throws {
        let clamped = min(max(fraction, 0), 1)
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/bookmarks/\(id)/progress"))
        request.httpMethod = "PUT"
        request.httpBody = try JSONEncoder().encode(
            ReadingProgressRequest(position: clamped, duration: 1)
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: EmptyResponse = try await send(request)
    }

    func cachedArticleContent(id: String) async -> ArticleContentResponse? {
        await articleBodyCache?.load(bookmarkID: id)
    }

    func cacheArticleContent(_ response: ArticleContentResponse, id: String) async {
        await articleBodyCache?.save(response, bookmarkID: id)
    }

    func articleReadingPosition(id: String) async -> ArticleReadingPosition? {
        await articleBodyCache?.readingPosition(bookmarkID: id)
    }

    func saveArticleReadingPosition(id: String, position: ArticleReadingPosition) async {
        await articleBodyCache?.saveReadingPosition(position, bookmarkID: id)
    }

    func pendingArticleProgress(id: String) async -> Double? {
        await articleBodyCache?.pendingProgress(bookmarkID: id)
    }

    func stageArticleProgress(id: String, fraction: Double) async {
        await articleBodyCache?.stageProgress(fraction, bookmarkID: id)
    }

    func markArticleProgressSynced(id: String, fraction: Double) async {
        await articleBodyCache?.markProgressSynced(bookmarkID: id, fraction: fraction)
    }

    func flushPendingArticleProgress() async {
        guard let pending = await articleBodyCache?.allPendingProgress() else { return }
        for (bookmarkID, fraction) in pending.sorted(by: { $0.key < $1.key }) {
            guard !Task.isCancelled else { return }
            do {
                try await updateProgress(id: bookmarkID, fraction: fraction)
                await markArticleProgressSynced(id: bookmarkID, fraction: fraction)
            } catch {
                // Keep the newest local value for the next foreground synchronization.
            }
        }
    }

    @discardableResult
    func flushPendingBookmarkMutations() async -> [String] {
        var failures: [String] = []
        guard let bookmarkMutationOutbox else { return failures }
        for mutation in await bookmarkMutationOutbox.pendingMutations() {
            guard !Task.isCancelled else { return failures }
            do {
                switch mutation.kind {
                case .finished:
                    guard let isFinished = mutation.isFinished else {
                        await bookmarkMutationOutbox.remove(mutation)
                        continue
                    }
                    _ = try await sendFinished(id: mutation.bookmarkID, isFinished: isFinished)
                case .tags:
                    let tags = try await sendTags(
                        id: mutation.bookmarkID,
                        tags: mutation.tags ?? []
                    )
                    await bookmarkMutationOutbox.cacheKnownTags(tags)
                case .archive:
                    do {
                        try await sendArchiveBookmark(id: mutation.bookmarkID)
                    } catch let APIError.server(status, _, _) where status == 404 || status == 410 {
                        // The desired terminal state is already present.
                    }
                    await articleBodyCache?.remove(bookmarkID: mutation.bookmarkID)
                }
                await bookmarkMutationOutbox.remove(mutation)
            } catch where error.isRetryableOfflineMutationFailure {
                return failures
            } catch {
                // Return rejected identities so command callers cannot report them as committed.
                failures.append(mutation.bookmarkID + ":" + mutation.kind.rawValue)
                await bookmarkMutationOutbox.remove(mutation)
            }
        }
        return failures
    }

    func overlayLibraryBookmarks(_ bookmarks: [Bookmark], query: LibraryQuery) async -> [Bookmark] {
        guard let bookmarkMutationOutbox else { return bookmarks }
        return await bookmarkMutationOutbox.overlay(bookmarks, matching: query)
    }

    func pendingBookmarkMutationIDs() async -> Set<String> {
        guard let bookmarkMutationOutbox else { return [] }
        return Set(await bookmarkMutationOutbox.pendingMutations().map(\.bookmarkID))
    }

    func pendingBookmarkMutationCount() async -> Int {
        guard let bookmarkMutationOutbox else { return 0 }
        return await bookmarkMutationOutbox.pendingMutations().count
    }

    func hasPendingBookmarkMutation(id: String, kind: OfflineBookmarkMutationKind) async -> Bool {
        await bookmarkMutationOutbox?.pendingMutations().contains { $0.bookmarkID == id && $0.kind == kind } ?? false
    }

    func pendingProgressCount() async -> Int {
        await articleBodyCache?.allPendingProgress().count ?? 0
    }

    func cacheTagsForOffline() async {
        _ = try? await listTags()
    }

    func removeOfflineArticleData() async {
        await articleBodyCache?.removeAll()
        await bookmarkMutationOutbox?.removeAll()
    }

    func listSubscriptionSources() async throws -> SubscriptionsHubResponse {
        try await request(url: baseURL.appending(path: "/api/v1/subscriptions"))
    }

    func listProviderSubscriptions(_ provider: SubscriptionSource) async throws -> ProviderSubscriptionsResponse {
        try await request(
            url: baseURL.appending(path: "/api/v1/subscriptions/\(provider.pathComponent)")
        )
    }

    func registerOAuthState(_ state: String, provider: SubscriptionSource) async throws {
        var request = URLRequest(
            url: baseURL.appending(
                path: "/api/v1/subscriptions/\(provider.pathComponent)/connection/state"
            )
        )
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(RegisterOAuthStateRequest(state: state))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: EmptyResponse = try await send(request)
    }

    func completeOAuth(
        provider: SubscriptionSource,
        code: String,
        state: String,
        codeVerifier: String,
        redirectUri: String
    ) async throws {
        var request = URLRequest(
            url: baseURL.appending(
                path: "/api/v1/subscriptions/\(provider.pathComponent)/connection/callback"
            )
        )
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(
            CompleteOAuthRequest(
                code: code,
                state: state,
                codeVerifier: codeVerifier,
                redirectUri: redirectUri
            )
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: EmptyResponse = try await send(request)
    }

    func disconnectProvider(_ provider: SubscriptionSource) async throws {
        var request = URLRequest(
            url: baseURL.appending(
                path: "/api/v1/subscriptions/\(provider.pathComponent)/connection"
            )
        )
        request.httpMethod = "DELETE"
        let _: EmptyResponse = try await send(request)
    }

    func addProviderSubscription(
        _ item: ProviderSubscriptionItem,
        provider: SubscriptionSource
    ) async throws {
        var request = URLRequest(
            url: baseURL.appending(path: "/api/v1/subscriptions/\(provider.pathComponent)")
        )
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(
            AddProviderSubscriptionRequest(
                channelId: item.channelId,
                name: item.name,
                imageUrl: item.imageUrl?.absoluteString
            )
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: EmptyResponse = try await send(request)
    }

    func removeProviderSubscription(id: String, provider: SubscriptionSource) async throws {
        var request = URLRequest(
            url: baseURL.appending(
                path: "/api/v1/subscriptions/\(provider.pathComponent)/\(id)"
            )
        )
        request.httpMethod = "DELETE"
        let _: EmptyResponse = try await send(request)
    }

    func setProviderSubscriptionPaused(
        id: String,
        provider: SubscriptionSource,
        isPaused: Bool
    ) async throws {
        var request = URLRequest(
            url: baseURL.appending(
                path: "/api/v1/subscriptions/\(provider.pathComponent)/\(id)"
            )
        )
        request.httpMethod = "PATCH"
        request.httpBody = try JSONEncoder().encode(
            UpdateProviderSubscriptionRequest(action: isPaused ? "pause" : "resume")
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: EmptyResponse = try await send(request)
    }

    func setProviderSubscriptionAutoBookmark(
        id: String,
        provider: SubscriptionSource,
        enabled: Bool
    ) async throws {
        var request = URLRequest(
            url: baseURL.appending(
                path: "/api/v1/subscriptions/\(provider.pathComponent)/\(id)"
            )
        )
        request.httpMethod = "PATCH"
        request.httpBody = try JSONEncoder().encode(
            UpdateProviderSubscriptionRequest(
                action: enabled ? "auto_bookmark_on" : "auto_bookmark_off"
            )
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: EmptyResponse = try await send(request)
    }

    func syncProviderSubscription(
        id: String,
        provider: SubscriptionSource
    ) async throws -> SubscriptionSyncResponse {
        var request = URLRequest(
            url: baseURL.appending(
                path: "/api/v1/subscriptions/\(provider.pathComponent)/\(id)/sync"
            )
        )
        request.httpMethod = "POST"
        return try await send(request)
    }

    func listNewsletters() async throws -> NewsletterSubscriptionsResponse {
        try await request(url: baseURL.appending(path: "/api/v1/subscriptions/gmail"))
    }

    func updateNewsletter(id: String, action: String) async throws {
        var request = URLRequest(
            url: baseURL.appending(path: "/api/v1/subscriptions/gmail/\(id)")
        )
        request.httpMethod = "PATCH"
        request.httpBody = try JSONEncoder().encode(ActionRequest(action: action))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: EmptyResponse = try await send(request)
    }

    func unsubscribeNewsletter(id: String) async throws {
        var request = URLRequest(
            url: baseURL.appending(path: "/api/v1/subscriptions/gmail/\(id)")
        )
        request.httpMethod = "DELETE"
        let _: EmptyResponse = try await send(request)
    }

    func syncNewsletters() async throws {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/subscriptions/gmail/sync"))
        request.httpMethod = "POST"
        let _: EmptyResponse = try await send(request)
    }

    func discoverRssFeeds(url: URL) async throws -> RssDiscovery {
        try await request(url: baseURL.appending(path: "/api/v1/subscriptions/rss/discover")
            .appending(queryItems: [URLQueryItem(name: "url", value: url.absoluteString)]))
    }

    func listRssFeeds() async throws -> RssSubscriptionsResponse {
        try await request(url: baseURL.appending(path: "/api/v1/subscriptions/rss"))
    }

    func podcastDestination(id: String, player: PodcastPlayer) async throws -> PodcastDestinationResponse {
        let url = baseURL.appending(path: "/api/v1/bookmarks/\(id)/podcast-destination")
            .appending(queryItems: [URLQueryItem(name: "player", value: player.rawValue)])
        return try await request(url: url)
    }

    func previewPodcastShow(
        bookmarkId: String,
        manualFeedUrl: String? = nil
    ) async throws -> PodcastShowPreview {
        var request = URLRequest(
            url: baseURL.appending(path: "/api/v1/subscriptions/podcast/preview")
        )
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(
            PodcastShowRequest(bookmarkId: bookmarkId, manualFeedUrl: manualFeedUrl)
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response: PodcastShowPreviewResponse = try await send(request)
        return response.podcast
    }

    func followPodcastShow(
        bookmarkId: String,
        manualFeedUrl: String? = nil
    ) async throws -> PodcastFollowResult {
        var request = URLRequest(
            url: baseURL.appending(path: "/api/v1/subscriptions/podcast/follow")
        )
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(
            PodcastShowRequest(bookmarkId: bookmarkId, manualFeedUrl: manualFeedUrl)
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response: PodcastFollowResponse = try await send(request)
        return response.feed
    }

    func addRssFeed(url: String) async throws {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/subscriptions/rss"))
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(AddRssFeedRequest(feedUrl: url, seedMode: "latest"))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: EmptyResponse = try await send(request)
    }

    func updateRssFeed(id: String, action: String) async throws {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/subscriptions/rss/\(id)"))
        request.httpMethod = "PATCH"
        request.httpBody = try JSONEncoder().encode(ActionRequest(action: action))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: EmptyResponse = try await send(request)
    }

    func removeRssFeed(id: String) async throws {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/subscriptions/rss/\(id)"))
        request.httpMethod = "DELETE"
        let _: EmptyResponse = try await send(request)
    }

    func syncRssFeed(id: String) async throws -> SubscriptionSyncResponse {
        var request = URLRequest(
            url: baseURL.appending(path: "/api/v1/subscriptions/rss/\(id)/sync")
        )
        request.httpMethod = "POST"
        return try await send(request)
    }

    func getXSubscriptions() async throws -> XSubscriptionsResponse {
        try await request(url: baseURL.appending(path: "/api/v1/subscriptions/x"))
    }

    func updateXBookmarkSettings(dailySyncEnabled: Bool) async throws {
        var request = URLRequest(
            url: baseURL.appending(path: "/api/v1/subscriptions/x/settings")
        )
        request.httpMethod = "PATCH"
        request.httpBody = try JSONEncoder().encode(
            UpdateXBookmarkSettingsRequest(dailySyncEnabled: dailySyncEnabled)
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: EmptyResponse = try await send(request)
    }

    func syncXBookmarks() async throws {
        var request = URLRequest(url: baseURL.appending(path: "/api/v1/subscriptions/x/sync"))
        request.httpMethod = "POST"
        let _: EmptyResponse = try await send(request)
    }

    static func filterHome(
        _ response: HomeResponse, hiding ids: Set<String>,
        hidingFromCollections collectionHiddenIDs: Set<String>? = nil,
        collectionFinishedStates: [String: Bool] = [:]
    ) -> HomeResponse {
        guard !ids.isEmpty || !collectionFinishedStates.isEmpty || !(collectionHiddenIDs?.isEmpty ?? true) else { return response }
        func visible(_ items: [HomeItem]) -> [HomeItem] {
            items.filter { !ids.contains($0.id) }
        }

        let collections = response.customCollections.map { collection in
            let items = collection.items.filter { item in
                guard !(collectionHiddenIDs ?? ids).contains(item.id) else { return false }
                guard let finished = collectionFinishedStates[item.id] else { return true }
                return collection.completionMembership?.includes(id: item.id, isFinished: finished) ?? true
            }
            return HomeCollection(
                collectionId: collection.collectionId,
                title: collection.title,
                layout: collection.layout,
                position: collection.position,
                count: items.count,
                items: items,
                completionMembership: collection.completionMembership
            )
        }
        return HomeResponse(
            recentBookmarks: visible(response.recentBookmarks),
            jumpBackIn: visible(response.jumpBackIn),
            byContentType: HomeContentTypeSections(
                videos: visible(response.byContentType.videos),
                podcasts: visible(response.byContentType.podcasts),
                articles: visible(response.byContentType.articles)
            ),
            customCollections: collections,
            sectionOrder: response.sectionOrder,
            requestId: response.requestId,
            traceId: response.traceId
        )
    }

    private func overlayUnfinishedBookmarks(
        _ response: PaginatedBookmarksResponse,
        contentType: ContentType?
    ) async -> PaginatedBookmarksResponse {
        guard let bookmarkMutationOutbox else { return response }
        return PaginatedBookmarksResponse(
            items: await bookmarkMutationOutbox.overlay(
                response.items,
                matching: LibraryQuery(isFinished: false, contentType: contentType)
            ),
            nextCursor: response.nextCursor
        )
    }

    private func request<Response: Decodable>(url: URL) async throws -> Response {
        let revision = await bookmarkState.revision
        // Reconciliation must see the server, not a cached pre-mutation page.
        let response: Response = try await send(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        try Task.checkCancellation()
        if let detail = response as? BookmarkResponse {
            let pending = Set(await bookmarkMutationOutbox?.pendingMutations().map(\.bookmarkID) ?? [])
            if !pending.contains(detail.item.id) { await bookmarkState.reconcile([detail.item], startedAt: revision) }
        }
        if let page = response as? PaginatedBookmarksResponse {
            let pending = Set(await bookmarkMutationOutbox?.pendingMutations().map(\.bookmarkID) ?? [])
            await bookmarkState.reconcile(page.items.filter { !pending.contains($0.id) }, startedAt: revision)
        }
        return response
    }

    private func send<Response: Decodable>(_ input: URLRequest) async throws -> Response {
        var request = input
        let token = try await tokenProvider()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let payload = try? JSONDecoder().decode(APIErrorPayload.self, from: data)
            throw APIError.server(
                status: http.statusCode,
                message: payload?.error ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
                code: payload?.code
            )
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}

private struct AddProviderSubscriptionRequest: Encodable {
    let channelId: String
    let name: String
    let imageUrl: String?
}

private struct PodcastShowRequest: Encodable {
    let bookmarkId: String
    let manualFeedUrl: String?
}

private struct ReadingProgressRequest: Encodable {
    let position: Double
    let duration: Double
}

private struct RegisterOAuthStateRequest: Encodable {
    let state: String
}

private struct CompleteOAuthRequest: Encodable {
    let code: String
    let state: String
    let codeVerifier: String
    let redirectUri: String
}

private struct UpdateProviderSubscriptionRequest: Encodable {
    let action: String
}

private struct ActionRequest: Encodable {
    let action: String
}

private struct AddRssFeedRequest: Encodable {
    let feedUrl: String
    let seedMode: String
}

private struct UpdateXBookmarkSettingsRequest: Encodable {
    let dailySyncEnabled: Bool
}

private struct SaveEditorialBookmarkRequest: Encodable {
    let url: String
    let tags: [String]
}

private struct EmptyResponse: Decodable {}

private struct AllBookmarksCursor: Codable {
    let unfinished: String?
    let finished: String?
    let unfinishedDone: Bool
    let finishedDone: Bool
}
