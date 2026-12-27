import CoreGraphics
import CoreText
import Foundation

// Home's Posts page (Erik, 24 Dec 2026: "it should feel like a tweet but not a card", like
// reading a newspaper's front page): the newest posts, then the ones to watch, then the long
// reads, then everything saved before.

/// `content.post` (`apps/api/src/post-facts.ts`): what a post is drawn from.
struct NextPostFacts: Codable, Hashable, Sendable {
    struct Media: Codable, Hashable, Sendable {
        /// `video` or `photo`; the picture itself is the item's thumbnail.
        var kind: String
        var durationSeconds: Double?
        var width: Double?
        var height: Double?
    }

    /// Without the "@".
    var handle: String?
    /// The post's own words, short links written out.
    var text: String?
    /// The post is a long-form article: its title.
    var headline: String?
    /// The post has its own words and carries this long-form article.
    var article: String?
    var media: Media?
}

/// One post on the Posts page.
struct NextHomePost: Hashable, Identifiable, Sendable {
    struct Media: Hashable, Sendable {
        var url: URL
        var isVideo: Bool
        /// "1:08:35".
        var length: String?
        /// Width over height, when known.
        var aspect: CGFloat?
    }

    var card: NextCardItem
    /// "19 Dec", when it was posted.
    var day: String?
    var paragraphs: [String]
    var headline: String?
    var article: String?
    var media: Media?
    /// "Finished" or "Archived", when the page shows those too.
    var state: String?

    var id: String { card.id }

    init?(_ item: NextItem, now: Date = Date()) {
        guard let card = NextCardItem(item.asHomeCard), card.kind == .post else { return nil }
        self.card = card
        let content = item.content
        let facts = content.post ?? Self.facts(of: item)
        day = NextBookmarkText.dayLabel(content.publishedAt, now: now)
        paragraphs = Self.paragraphs(facts.text ?? "")
        headline = facts.headline.map(NextBookmarkText.postText)
        article = headline == nil ? facts.article.map(NextBookmarkText.postText) : nil
        if let shown = facts.media, let url = card.pictureURL {
            let isVideo = shown.kind == "video"
            var aspect: CGFloat?
            if let width = shown.width, let height = shown.height, width > 0, height > 0 {
                aspect = width / height
            }
            media = Media(
                url: url, isVideo: isVideo,
                length: isVideo ? shown.durationSeconds.flatMap { $0 >= 1 ? NextBookmarkText.chapterStamp($0) : nil } : nil,
                aspect: aspect)
        }
        state = NextCardFormat.state(card)
    }

    /// The same facts from what every item carries, for an answer without `content.post`.
    private static func facts(of item: NextItem) -> NextPostFacts {
        let content = item.content
        let stored = NextBookmarkThread.storedPost(
            id: item.id, title: content.title, description: content.description, creator: content.creator?.name,
            creatorURL: content.creator?.url, sourceURL: content.url, creatorImageUrl: content.creatorImageUrl,
            thumbnail: content.thumbnail, publishedAt: content.publishedAt)
        let text = NextBookmarkText.trim(NextBookmarkText.replace(trailingShortLinks, in: stored.text, with: ""))
        let isAddress = stored.headline.map { $0.hasPrefix("https://") && !$0.contains(" ") } ?? false
        let headline = isAddress ? nil : stored.headline
        let seconds = content.durationSeconds.flatMap { $0 > 0 ? $0 : nil }
        let media: NextPostFacts.Media? = stored.pictures.isEmpty || (headline != nil && seconds == nil)
            ? nil : .init(kind: seconds == nil ? "photo" : "video", durationSeconds: seconds)
        return NextPostFacts(text: text.isEmpty ? nil : text, headline: headline, media: media)
    }

    private static let trailingShortLinks = NextBookmarkText.regex(#"(\s*https?://t\.co/\w+)+\s*\z"#)

    /// Blank lines part paragraphs; single line breaks stay inside one, as the author wrote them.
    static func paragraphs(_ text: String) -> [String] {
        NextBookmarkText.postText(text).replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n").map(NextBookmarkText.trim).filter { !$0.isEmpty }
    }

    /// A paragraph and how many lines of it to draw.
    struct Excerpt: Hashable, Sendable {
        var text: String
        var lines: Int
    }

    /// The opening paragraphs that fit in about `lines` lines of `width` characters. When words
    /// are left out, the last one shown says so with an ellipsis.
    static func excerpt(_ paragraphs: [String], lines: Int, width: Int) -> [Excerpt] {
        var out: [Excerpt] = []
        var left = lines
        for (index, text) in paragraphs.enumerated() {
            let needed = drawnLines(text, width: width)
            let isLast = index == paragraphs.count - 1
            if needed < left || (needed == left && isLast) {
                // Room for the whole paragraph, with leeway as the count is an estimate.
                out.append(Excerpt(text: text, lines: needed + 1 + needed / 6))
                left -= needed
            } else {
                out.append(Excerpt(text: isLast || needed > left ? text : text + " …", lines: left))
                break
            }
        }
        return out
    }

    static func drawnLines(_ text: String, width: Int) -> Int {
        text.components(separatedBy: "\n").reduce(0) { $0 + max(1, Int((Double($1.count) / Double(max(width, 1))).rounded(.up))) }
    }
}

/// A headed part of the Posts page.
struct NextPostsSection: Hashable, Identifiable, Sendable {
    enum Kind: String, Hashable, Sendable {
        case latest, watch, longReads, earlier
    }

    var kind: Kind
    var title: String
    var posts: [NextHomePost]
    var id: Kind { kind }
}

enum NextPostsPage {
    /// The front page is made of this many saves, so the next pages, read while scrolling, only
    /// ever add to its end.
    static let frontPage = NextAPIClient.pageSize
    static let latestLimit = 8
    static let watchLimit = 6
    static let longReadsLimit = 8
    /// About how many lines of a post's words are drawn.
    static let textLines = 12
    /// How many posts are laid out together in two columns.
    static let groupSizes = 8...30
    /// How uneven a group's columns may be where it ends.
    static let groupSlack: CGFloat = 20

    /// The saves as the page's sections, each post once and in the order the API sent them.
    static func sections(
        _ saves: [NextItem], options: NextHomeListOptions = .standard, now: Date = Date()
    ) -> [NextPostsSection] {
        let posts = saves.filter(options.keeps).compactMap { NextHomePost($0, now: now) }
        var latest: [NextHomePost] = [], watch: [NextHomePost] = [], long: [NextHomePost] = []
        var rest: [NextHomePost] = []
        for post in posts.prefix(frontPage) {
            if post.media?.isVideo == true, watch.count < watchLimit {
                watch.append(post)
            } else if post.headline != nil, post.media?.isVideo != true, long.count < longReadsLimit {
                long.append(post)
            } else if post.headline == nil, post.media?.isVideo != true, latest.count < latestLimit {
                latest.append(post)
            } else {
                rest.append(post)
            }
        }
        rest += posts.dropFirst(frontPage)
        let oldestFirst = options.sort == .oldest
        return [
            NextPostsSection(kind: .latest, title: oldestFirst ? "Oldest" : "Latest", posts: latest),
            NextPostsSection(kind: .watch, title: "Watch", posts: watch),
            NextPostsSection(kind: .longReads, title: "Long reads", posts: long),
            NextPostsSection(kind: .earlier, title: oldestFirst ? "Later" : "Earlier", posts: rest),
        ].filter { !$0.posts.isEmpty }
    }

    /// Posts split into groups laid out on their own, so a long list is drawn as it is reached.
    /// Each group starts below both columns of the one before, so a group ends where its columns
    /// are nearly level: anywhere else leaves a hole under the shorter one. Whether it ends at a
    /// post depends only on the posts before it, so loading more never moves one already shown.
    static func groups(_ posts: [NextHomePost], width: CGFloat) -> [[NextHomePost]] {
        var groups: [[NextHomePost]] = []
        var group: [NextHomePost] = []
        var heights: [CGFloat] = [0, 0]
        for post in posts {
            group.append(post)
            heights[heights[1] < heights[0] ? 1 : 0] += height(of: post, width: width) + NextPostsLayout.columnPostGap
            let isLevel = abs(heights[0] - heights[1]) <= groupSlack
            if group.count >= groupSizes.lowerBound && isLevel || group.count == groupSizes.upperBound {
                groups.append(group)
                group = []
                heights = [0, 0]
            }
        }
        if !group.isEmpty { groups.append(group) }
        return groups
    }

    /// Two columns filled in order, each post going under the shorter one, so the newest stay at
    /// the top of both and a post never moves when more are added after it.
    static func columns(_ posts: [NextHomePost], width: CGFloat) -> [[NextHomePost]] {
        var columns: [[NextHomePost]] = [[], []]
        var heights: [CGFloat] = [0, 0]
        for post in posts {
            let column = heights[1] < heights[0] ? 1 : 0
            columns[column].append(post)
            heights[column] += height(of: post, width: width) + NextPostsLayout.columnPostGap
        }
        return columns
    }

    /// How tall a post is in one of the two columns, its words wrapped as they are drawn.
    static func height(of post: NextHomePost, width: CGFloat) -> CGFloat {
        let text = width - NextPostsLayout.gutter
        var height: CGFloat = 17
        if let headline = post.headline {
            height += CGFloat(wrappedLines(headline, width: text, size: 13, bold: true)) * 17
        } else {
            let limit = post.media?.isVideo == true ? 3 : textLines
            let shown = NextHomePost.excerpt(
                post.paragraphs, lines: limit, width: NextPostsLayout.characters(width: text, size: 13))
            height += shown.reduce(0) {
                $0 + CGFloat(min($1.lines, wrappedLines($1.text, width: text, size: 13))) * 17.5
            }
            height += CGFloat(max(0, shown.count - 1)) * 6
            if shown.isEmpty, post.media == nil { height += 16 }
            if let article = post.article {
                // Beside its document mark.
                height += 5 + CGFloat(min(2, wrappedLines(article, width: text - 17, size: 12, bold: true))) * 16
            }
        }
        if let media = post.media {
            height += 7 + text / NextPostsLayout.aspect(media)
        }
        return max(height, 32)
    }

    /// The lines `text` wraps to in the system font.
    static func wrappedLines(_ text: String, width: CGFloat, size: CGFloat, bold: Bool = false) -> Int {
        guard width > 0, !text.isEmpty,
              let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
        else { return 1 }
        let words = NSAttributedString(
            string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let typesetter = CTTypesetterCreateWithAttributedString(words)
        var start = 0, lines = 0
        while start < words.length {
            start += max(1, CTTypesetterSuggestLineBreak(typesetter, start, width))
            lines += 1
        }
        return lines
    }
}

/// Where the Posts page's parts sit: one column on a phone and a closed Duo, two on an opened
/// one, each on its own side of the fold.
struct NextPostsLayout: Equatable {
    static let columnGap: CGFloat = 26
    static let columnPostGap: CGFloat = 18
    /// The avatar's width and the space after it, in two columns.
    static let gutter: CGFloat = 32 + 9

    let margin: CGFloat
    /// The two columns, or nil for one.
    var columns: (left: CGFloat, right: CGFloat, gap: CGFloat)?
    let content: CGFloat

    init(_ home: NextHomeLayout) {
        let two = home.twoColumns
        margin = home.pageWidth > 900 ? home.margin : two ? 22 : 20
        content = max(0, home.pageWidth - 2 * margin)
        guard two else { return }
        if home.foldColumns != nil, let fold = home.fold {
            let left = fold.lowerBound - Self.columnGap / 2 - margin
            let right = home.pageWidth - margin - fold.upperBound - Self.columnGap / 2
            columns = (left, right, content - left - right)
        } else {
            let half = max(0, (content - Self.columnGap) / 2)
            columns = (half, half, Self.columnGap)
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.margin == rhs.margin && lhs.content == rhs.content && lhs.columns?.left == rhs.columns?.left
            && lhs.columns?.right == rhs.columns?.right && lhs.columns?.gap == rhs.columns?.gap
    }

    /// About how many characters of the system font fit across `width`.
    static func characters(width: CGFloat, size: CGFloat) -> Int { max(1, Int(width / (size * 0.5))) }

    /// A video is always 16:9; a photo keeps its shape between a tall 4:5 and that.
    static func aspect(_ media: NextHomePost.Media) -> CGFloat {
        let wide: CGFloat = 16 / 9
        let tall: CGFloat = 4 / 5
        return media.isVideo ? wide : min(max(media.aspect ?? wide, tall), wide)
    }
}
