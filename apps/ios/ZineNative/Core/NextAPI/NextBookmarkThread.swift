import Foundation

// Posts on the bookmark page, ported from apps/next-web (`storedPost`, `threadPosts` in
// `bookmark.ts`).

/// The conversation Zine keeps for some X posts, as the API sends it. Every field may be missing,
/// and a field of the wrong shape reads as missing.
struct NextRawThread: Decodable, Hashable, Sendable {
    struct Post: Decodable, Hashable, Sendable {
        struct Attachments: Decodable, Hashable, Sendable {
            var mediaKeys: [String]?
            enum CodingKeys: String, CodingKey { case mediaKeys = "media_keys" }
            init(mediaKeys: [String]? = nil) { self.mediaKeys = mediaKeys }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                mediaKeys = try? c.decodeIfPresent([String].self, forKey: .mediaKeys)
            }
        }

        struct Link: Decodable, Hashable, Sendable {
            var url: String?
            var expandedURL: String?
            var mediaKey: String?
            enum CodingKeys: String, CodingKey { case url, expandedURL = "expanded_url", mediaKey = "media_key" }
            init(url: String?, expandedURL: String? = nil, mediaKey: String? = nil) {
                self.url = url
                self.expandedURL = expandedURL
                self.mediaKey = mediaKey
            }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                url = try? c.decodeIfPresent(String.self, forKey: .url)
                expandedURL = try? c.decodeIfPresent(String.self, forKey: .expandedURL)
                mediaKey = try? c.decodeIfPresent(String.self, forKey: .mediaKey)
            }
        }

        struct Entities: Decodable, Hashable, Sendable {
            var urls: [Link]?
            init(urls: [Link]? = nil) { self.urls = urls }
            enum CodingKeys: String, CodingKey { case urls }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                urls = try? c.decodeIfPresent([Link].self, forKey: .urls)
            }
        }

        struct Reference: Decodable, Hashable, Sendable {
            var id: String?
            var type: String?
            init(id: String?, type: String?) {
                self.id = id
                self.type = type
            }
            enum CodingKeys: String, CodingKey { case id, type }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                id = try? c.decodeIfPresent(String.self, forKey: .id)
                type = try? c.decodeIfPresent(String.self, forKey: .type)
            }
        }

        /// The long-form article the post carries.
        struct Article: Decodable, Hashable, Sendable { var title: String? }

        var id: String?
        var text: String?
        var article: Article?
        var authorID: String?
        var createdAt: String?
        var attachments: Attachments?
        var entities: Entities?
        var referencedTweets: [Reference]?

        enum CodingKeys: String, CodingKey {
            case id, text, article, attachments, entities
            case authorID = "author_id", createdAt = "created_at", referencedTweets = "referenced_tweets"
        }

        init(
            id: String?, text: String? = nil, authorID: String? = nil, createdAt: String? = nil,
            attachments: Attachments? = nil, entities: Entities? = nil, referencedTweets: [Reference]? = nil
        ) {
            self.id = id
            self.text = text
            self.authorID = authorID
            self.createdAt = createdAt
            self.attachments = attachments
            self.entities = entities
            self.referencedTweets = referencedTweets
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try? c.decodeIfPresent(String.self, forKey: .id)
            text = try? c.decodeIfPresent(String.self, forKey: .text)
            article = try? c.decodeIfPresent(Article.self, forKey: .article)
            authorID = try? c.decodeIfPresent(String.self, forKey: .authorID)
            createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
            attachments = try? c.decodeIfPresent(Attachments.self, forKey: .attachments)
            entities = try? c.decodeIfPresent(Entities.self, forKey: .entities)
            referencedTweets = try? c.decodeIfPresent([Reference].self, forKey: .referencedTweets)
        }
    }

    struct User: Decodable, Hashable, Sendable {
        var id: String?
        var name: String?
        var username: String?
        var profileImageURL: String?

        enum CodingKeys: String, CodingKey { case id, name, username, profileImageURL = "profile_image_url" }

        init(id: String?, name: String? = nil, username: String? = nil, profileImageURL: String? = nil) {
            self.id = id
            self.name = name
            self.username = username
            self.profileImageURL = profileImageURL
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try? c.decodeIfPresent(String.self, forKey: .id)
            name = try? c.decodeIfPresent(String.self, forKey: .name)
            username = try? c.decodeIfPresent(String.self, forKey: .username)
            profileImageURL = try? c.decodeIfPresent(String.self, forKey: .profileImageURL)
        }
    }

    struct Media: Decodable, Hashable, Sendable {
        var mediaKey: String?
        var type: String?
        var url: String?
        var previewImageURL: String?
        var width: Double?
        var height: Double?

        enum CodingKeys: String, CodingKey {
            case type, url, width, height
            case mediaKey = "media_key", previewImageURL = "preview_image_url"
        }

        init(
            mediaKey: String?, type: String? = nil, url: String? = nil, previewImageURL: String? = nil,
            width: Double? = nil, height: Double? = nil
        ) {
            self.mediaKey = mediaKey
            self.type = type
            self.url = url
            self.previewImageURL = previewImageURL
            self.width = width
            self.height = height
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            mediaKey = try? c.decodeIfPresent(String.self, forKey: .mediaKey)
            type = try? c.decodeIfPresent(String.self, forKey: .type)
            url = try? c.decodeIfPresent(String.self, forKey: .url)
            previewImageURL = try? c.decodeIfPresent(String.self, forKey: .previewImageURL)
            width = try? c.decodeIfPresent(Double.self, forKey: .width)
            height = try? c.decodeIfPresent(Double.self, forKey: .height)
        }
    }

    var selectedId: String?
    var posts: [Post]?
    var users: [User]?
    var media: [Media]?

    enum CodingKeys: String, CodingKey { case selectedId, posts, users, media }

    init(selectedId: String?, posts: [Post]? = nil, users: [User]? = nil, media: [Media]? = nil) {
        self.selectedId = selectedId
        self.posts = posts
        self.users = users
        self.media = media
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selectedId = try? c.decodeIfPresent(String.self, forKey: .selectedId)
        posts = try? c.decodeIfPresent([Post].self, forKey: .posts)
        users = try? c.decodeIfPresent([User].self, forKey: .users)
        media = try? c.decodeIfPresent([Media].self, forKey: .media)
    }
}

/// One post as the bookmark page shows it.
struct NextPost: Hashable, Identifiable, Sendable {
    struct Picture: Hashable, Sendable {
        var url: URL
        var width: Double?
        var height: Double?
    }

    var id: String
    var name: String?
    /// "@name".
    var handle: String?
    var avatarURL: URL?
    /// When it was posted, as the API sent it; `NextBookmarkText.dayLabel` writes it out.
    var date: String?
    /// Set when the post is a long-form article: its headline, with `text` as its opening lines.
    var headline: String?
    var text: String
    var pictures: [Picture]
}

enum NextBookmarkThread {
    /// The post Zine stored with the item itself. A plain post's title is only its first words
    /// again, so it shows as text alone; a title that is not how the text starts is a long-form
    /// post's headline, and the stored text is its opening lines. `creatorURL` is the creator's
    /// profile address, used before `sourceURL` to find the handle.
    static func storedPost(
        id: String, title: String?, description: String?, creator: String?, creatorURL: String? = nil,
        sourceURL: String? = nil, creatorImageUrl: String?, thumbnail: String?, publishedAt: String?
    ) -> NextPost {
        let parts = NextBookmarkText.splitCreator(creator, profileURL: creatorURL ?? sourceURL)
        let title = NextBookmarkText.trim(title ?? "")
        let text = NextBookmarkText.postText(description ?? "")
        let flat = { (value: String) -> String in
            let spaced = NextBookmarkText.replace(whitespace, in: value, with: " ")
            return NextBookmarkText.replace(trailingEllipsis, in: spaced, with: "").lowercased()
        }
        let repeats = title.isEmpty || text.isEmpty
            || flat(text).utf16.starts(with: flat(title).utf16.prefix(40))
        // Some posts were stored with the author's avatar as their picture; that is not the post's.
        let picture = thumbnail.flatMap { value -> URL? in
            guard value.hasPrefix("https://"), value != creatorImageUrl, !value.contains("/profile_images/")
            else { return nil }
            return URL(string: value)
        }
        return NextPost(
            id: id,
            name: parts.name,
            handle: parts.handle,
            avatarURL: https(creatorImageUrl),
            date: publishedAt,
            headline: repeats ? nil : title,
            text: text.isEmpty ? title : text,
            pictures: picture.map { [NextPost.Picture(url: $0)] } ?? [])
    }

    private static let shortLink = NextBookmarkText.regex(#"https?://t\.co/\w+"#)
    private static let whitespace = NextBookmarkText.regex(#"\s+"#)
    private static let trailingEllipsis = NextBookmarkText.regex(#"[….]+\z"#)

    /// The saved post and the posts it replies to, oldest first, from the conversation Zine keeps
    /// for some posts. Short links are written out in full, except the one to a post's own media.
    /// Returns nothing when the conversation does not hold the saved post.
    static func threadPosts(_ thread: NextRawThread?) -> [NextPost] {
        var posts: [String: NextRawThread.Post] = [:]
        for post in thread?.posts ?? [] { if let id = post.id { posts[id] = post } }
        var users: [String: NextRawThread.User] = [:]
        for user in thread?.users ?? [] { if let id = user.id { users[id] = user } }
        var media: [String: NextRawThread.Media] = [:]
        for entry in thread?.media ?? [] { if let key = entry.mediaKey { media[key] = entry } }

        var chain: [NextRawThread.Post] = []
        var seen = Set<String>()
        var next = thread?.selectedId.flatMap { posts[$0] }
        while let post = next, let id = post.id, !seen.contains(id) {
            seen.insert(id)
            chain.insert(post, at: 0)
            let parent = post.referencedTweets?.first { $0.type == "replied_to" }?.id
            next = parent.flatMap { posts[$0] }
        }

        return chain.map { post in
            let user = post.authorID.flatMap { users[$0] }
            var text = post.text ?? ""
            // A post that is only the link to its author's article is that article's headline.
            let title = post.article?.title.map(NextBookmarkText.trim) ?? ""
            let isArticle = !title.isEmpty && NextBookmarkText.trim(NextBookmarkText.replace(shortLink, in: text, with: "")).isEmpty
            if isArticle { text = "" }
            for link in post.entities?.urls ?? [] {
                guard let short = link.url, !short.isEmpty else { continue }
                text = text.replacingOccurrences(
                    of: short, with: link.mediaKey != nil ? "" : (link.expandedURL ?? short))
            }
            // The stored avatar is the 48px one; the same address with this suffix is larger.
            let avatar = user?.profileImageURL.flatMap { value -> URL? in
                guard value.hasPrefix("https://") else { return nil }
                guard let range = value.range(of: "_normal.") else { return URL(string: value) }
                return URL(string: value.replacingCharacters(in: range, with: "_200x200."))
            }
            let pictures = (post.attachments?.mediaKeys ?? []).compactMap { key -> NextPost.Picture? in
                let entry = media[key]
                guard let value = entry?.url ?? entry?.previewImageURL, value.hasPrefix("https://"),
                      let url = URL(string: value)
                else { return nil }
                return NextPost.Picture(url: url, width: entry?.width, height: entry?.height)
            }
            return NextPost(
                id: post.id ?? "",
                name: user?.name,
                handle: user?.username.flatMap { $0.isEmpty ? nil : "@" + $0 },
                avatarURL: avatar,
                date: post.createdAt,
                headline: isArticle ? title : nil,
                text: NextBookmarkText.postText(text),
                pictures: pictures)
        }
    }

    private static func https(_ value: String?) -> URL? {
        guard let value, value.hasPrefix("https://") else { return nil }
        return URL(string: value)
    }
}
