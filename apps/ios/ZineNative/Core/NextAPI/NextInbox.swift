import Foundation

/// The Inbox tab on the new API. Home's Inbox row reads `/v1`, so the tab does too and both show
/// the same things (Erik, 8 Dec 2026). The tab keeps its list as it is until its redesign, so
/// each item is drawn as the list's `Bookmark`, whose `id` is then the `/v1` item id.
enum NextInbox {
    /// The list's format for an API content type; nil for one the list has no filter for.
    static func contentType(_ type: String) -> ContentType? {
        switch type {
        case "video", "short_video": .video
        case "podcast_episode": .podcast
        case "article": .article
        case "post", "thread": .post
        case "book": .book
        default: nil
        }
    }

    /// The API's content types for one of the list's formats; empty for all of them.
    static func types(_ contentType: ContentType?) -> [String] {
        switch contentType {
        case nil: []
        case .video: ["video", "short_video"]
        case .podcast: ["podcast_episode"]
        case .article: ["article"]
        case .post: ["post", "thread"]
        case .book: ["book"]
        }
    }

    static func provider(_ platform: String?) -> Provider {
        switch platform?.lowercased() {
        case "youtube": .youtube
        case "spotify": .spotify
        case "x", "twitter": .x
        case "substack": .substack
        case "gmail", "email", "newsletter": .gmail
        case "rss", "feed": .rss
        default: .web
        }
    }

    /// An inbox item as a list row. A post has no title of its own, so its words stand in.
    static func bookmark(_ item: NextItem) -> Bookmark? {
        let content = item.content
        guard let url = URL(string: content.url), let contentType = contentType(content.type) else { return nil }
        let words = content.title ?? content.preview ?? content.description ?? content.summary
        let title = (words ?? "").replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let seconds = content.durationSeconds.flatMap { $0 > 0 ? Int($0.rounded()) : nil }
        return Bookmark(
            id: item.id,
            itemId: item.id,
            title: title.isEmpty ? (item.creatorName ?? content.url) : title,
            thumbnailUrl: content.thumbnail.flatMap(URL.init(string:)),
            canonicalUrl: url,
            contentType: contentType,
            provider: provider(content.platform),
            creator: item.creatorName ?? "",
            creatorImageUrl: content.creatorImageUrl.flatMap(URL.init(string:)),
            creatorId: nil,
            publisher: nil,
            summary: content.summary ?? content.description,
            duration: seconds,
            publishedAt: content.publishedAt,
            wordCount: nil,
            readingTimeMinutes: content.readMinutes,
            state: "INBOX",
            ingestedAt: content.publishedAt ?? "",
            bookmarkedAt: nil,
            lastOpenedAt: nil,
            progress: nil,
            isFinished: item.progress.completedAt != nil,
            finishedAt: item.progress.completedAt,
            tags: []
        )
    }

    static func page(_ page: NextItemPage) -> PaginatedBookmarksResponse {
        PaginatedBookmarksResponse(
            items: page.items.filter(\.isWaitingInInbox).compactMap(bookmark), nextCursor: page.nextCursor)
    }
}

extension NextAPIClient {
    /// A page of what waits in the inbox, as Home's Inbox row reads it, for one format or all.
    func inboxBookmarks(contentType: ContentType?, cursor: String? = nil) async throws -> PaginatedBookmarksResponse {
        var query = [
            URLQueryItem(name: "status", value: "received"),
            URLQueryItem(name: "archived", value: "false"),
            URLQueryItem(name: "limit", value: String(Self.pageSize)),
        ]
        let types = NextInbox.types(contentType)
        if !types.isEmpty { query.append(URLQueryItem(name: "type", value: types.joined(separator: ","))) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let page: NextItemPage = try await get("/v1/items", query: query)
        return NextInbox.page(page)
    }

    /// Saves an inbox item, and tells Home its card has left the inbox.
    @MainActor
    func saveInboxItem(id: String) async throws {
        try await patchItem(id: id, .save)
        NextItemChange(id: id, isOpenSave: true, isWaitingInInbox: false).post()
    }

    /// Dismisses an inbox item (the old inbox's Archive), and tells Home.
    @MainActor
    func dismissInboxItem(id: String) async throws {
        try await patchItem(id: id, NextItemPatch(status: "dismissed"))
        NextItemChange(id: id, isOpenSave: false, isWaitingInInbox: false).post()
    }
}
