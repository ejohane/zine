import Foundation

// What the native bookmark page shows and in which order, ported from apps/next-web
// (`BookmarkPage.tsx`). Foundation only, so the rules are tested headless; the SwiftUI views in
// this folder only draw what these return.

/// The parts of one item's page, worked out from the item and what is known of its creator's
/// other items.
struct NextBookmarkPage: Sendable {
    /// How many rows "More from" lists before "Show all".
    static let shortList = (cap: 5, total: 8)
    /// How many description links show before "Show all N links".
    static let linkLimit = 8

    var kind: NextBookmarkKind
    var host: String
    /// The title, or the host when there is none.
    var title: String
    var creator: String?
    /// What is left of something started ("23 min"), shown in the accent colour.
    var left: String?
    /// Kind, length (unless something is left) and published date.
    var meta: [String]
    var actionLabel: String
    var summary: String?
    /// The prose part of the description; empty for posts and items without one.
    var about: String
    /// The whole description when it says more than `about`, for "Show the full description".
    var fullDescription: String?
    var topics: [String]
    var chapters: [NextChapter]
    var people: [NextEntity]
    var mentioned: [NextEntity]
    var links: [NextEpisodeLink]
    /// Whether "More from {creator}" has, or may still get, rows.
    var expectSiblings: Bool
    var footer: String

    init(item: NextItem, isFinished: Bool, siblingsLoaded: Bool, siblingCount: Int, now: Date = Date()) {
        let content = item.content
        kind = NextBookmarkText.kindOf(content.type)
        host = NextBookmarkText.hostOf(content.url)
        title = Self.trimmed(content.title) ?? host
        creator = item.creatorName
        left = Self.left(item, isFinished: isFinished)
        let length = NextBookmarkText.lengthLabel(content.durationSeconds)
        let published = NextBookmarkText.dayLabel(content.publishedAt, now: now)
        meta = [Self.kindWord(kind), left == nil ? length : nil, published.map { "Published \($0)" }]
            .compactMap { $0 }
        actionLabel = NextBookmarkText.actionLabel(platform: content.platform ?? "", url: content.url)
        summary = Self.trimmed(content.summary)
        about = kind == .post ? "" : NextBookmarkText.aboutText(content.description)
        let description = NextBookmarkText.trim(content.description ?? "")
        fullDescription = !about.isEmpty && description.utf16.count > about.utf16.count + 2 ? description : nil
        topics = content.topics ?? []
        let named = (content.chapters ?? []).filter { !$0.title.isEmpty }
        chapters = named.count > 1 ? named : []
        people = (content.entities ?? []).filter { $0.kind == "person" }
        mentioned = (content.entities ?? []).filter { $0.kind != "person" }
        let found = NextBookmarkText.episodeLinks(content.description)
        links = found.count > 1 ? found : []
        let canLookUp = creator != nil && !(content.platform ?? "").isEmpty
        expectSiblings = siblingCount > 0 || (!siblingsLoaded && canLookUp)
        footer = Self.footer(item, isFinished: isFinished, now: now)
    }

    /// Zine's summary under the buttons, when "More from" takes the column beside them.
    var summaryUnderActions: String? { expectSiblings ? summary : nil }

    /// A post beside a "More from" list already has the summary under its buttons.
    private var summaryShownAbove: Bool { kind == .post && expectSiblings }

    /// Whether the about block (description, or summary, and topics) has anything to show.
    var hasAboutBlock: Bool {
        !about.isEmpty || (summary != nil && !summaryShownAbove) || !topics.isEmpty
    }

    /// The summary the about block shows when there is no description prose.
    var aboutBlockSummary: String? {
        about.isEmpty && !summaryShownAbove ? summary : nil
    }

    /// With nothing else from the creator, the column beside the item holds what it is about:
    /// "At a glance" first when there is both a summary and a description.
    var showsGlanceInSide: Bool { !expectSiblings && summary != nil && !about.isEmpty }

    /// The about block's heading beside the item (no siblings) or in the band below (siblings).
    var aboutHeading: String {
        if !expectSiblings { return about.isEmpty ? "At a glance" : "About" }
        switch kind {
        case .video, .podcast: return "About this episode"
        case .post: return "Topics"
        case .article: return "About"
        }
    }

    // MARK: Words

    static func kindWord(_ kind: NextBookmarkKind) -> String {
        switch kind {
        case .video: "Video"
        case .podcast: "Podcast"
        case .article: "Article"
        case .post: "Post"
        }
    }

    /// What is left of something started and not finished, at least a minute.
    static func left(_ item: NextItem, isFinished: Bool) -> String? {
        guard !isFinished, let position = item.progress.position, position > 0,
              item.progress.unit == "seconds", let duration = item.content.durationSeconds, duration > 0
        else { return nil }
        return NextBookmarkText.lengthLabel(max(60, duration - position))
    }

    /// "Arrived from your X subscription · Saved 23 Nov · Archived · Finished".
    static func footer(_ item: NextItem, isFinished: Bool, now: Date = Date()) -> String {
        let fromSubscription = item.occurrences.contains { $0.route == "subscription" }
        let savedOn = NextBookmarkText.dayLabel(item.savedAt, now: now)
        let state: String? = switch item.status {
        case "saved": savedOn.map { "Saved \($0)" }
        case "received": "In your inbox, not saved"
        default: "Dismissed"
        }
        return [
            fromSubscription ? item.creatorName.map { "Arrived from your \($0) subscription" } : nil,
            state,
            item.archived ? "Archived" : nil,
            isFinished ? "Finished" : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }

    static func bookmarkLabel(_ bookmarked: Bool) -> String {
        bookmarked ? "Saved. Tap to archive" : "Save"
    }

    static func finishedLabel(_ finished: Bool) -> String {
        finished ? "Mark as not finished" : "Mark as finished"
    }

    static func groupTitle(_ key: NextSiblingGroup.Key) -> String? {
        switch key {
        case .saved: nil
        case .feed: "From your feed, not saved"
        case .finished: "Finished"
        }
    }

    /// What a "More from" row is called. Some older posts were stored with the author's name or
    /// the post's address as their title; those show the post's words instead.
    static func siblingLabel(_ sibling: NextItem, creator: String?) -> String {
        let title = trimmed(sibling.content.title)
        if let title, !title.hasPrefix("http://"), !title.hasPrefix("https://"), title != creator {
            return title
        }
        let firstLine = trimmed(sibling.content.description)?
            .components(separatedBy: "\n").first.flatMap { trimmed($0) }
        return firstLine ?? title ?? NextBookmarkText.hostOf(sibling.content.url)
    }

    /// "57 min · Saved 23 Nov".
    static func siblingMeta(_ sibling: NextItem, now: Date = Date()) -> String {
        let when = NextBookmarkText.dayLabel(sibling.savedAt ?? sibling.content.publishedAt, now: now)
        return [
            NextBookmarkText.lengthLabel(sibling.content.durationSeconds),
            when.map { sibling.savedAt != nil ? "Saved \($0)" : $0 },
        ].compactMap { $0 }.joined(separator: " · ")
    }

    /// "@name · 23 Nov" over a post.
    static func postByline(_ post: NextPost, now: Date = Date()) -> String {
        [post.handle, NextBookmarkText.dayLabel(post.date, now: now)].compactMap { $0 }.joined(separator: " · ")
    }

    static func showAllSiblings(_ count: Int, showingAll: Bool) -> String {
        showingAll ? "Show fewer" : "Show all \(count)"
    }

    static func showAllLinks(_ count: Int, showingAll: Bool) -> String {
        showingAll ? "Show fewer" : "Show all \(count) links"
    }

    static func trimmed(_ value: String?) -> String? {
        let text = NextBookmarkText.trim(value ?? "")
        return text.isEmpty ? nil : text
    }
}

/// The page's title sizes. `bookmark-page.css` draws the title at 26px up to 760 wide and 30px
/// beyond. Native starts from the type ramp's `title` (`ZineNextTokens.TypeScale.title`, 21pt)
/// up to 760 points and takes the web's step up (30 / 26) beyond it, rounded: 24 from 21.
enum NextBookmarkTitleScale {
    static let wideFrom: CGFloat = 760
    static let webStep: CGFloat = 30.0 / 26.0

    /// The item's title: `base` (the title token's size) up to 760 points, a step up beyond.
    static func titleSize(base: CGFloat, width: CGFloat) -> CGFloat {
        width <= wideFrom ? base : (base * webStep).rounded()
    }

    /// Tracking at `size` that keeps the token's em value (`baseTracking` points at `base`).
    static func tracking(base: CGFloat, baseTracking: CGFloat, size: CGFloat) -> CGFloat {
        base > 0 ? baseTracking / base * size : 0
    }
}

/// Whether a legacy entry point opens the new bookmark page.
enum NextBookmarkGateDecision: Equatable, Sendable {
    /// Show the previous detail view at once.
    case legacy
    /// Ask the new API for the item behind this link first.
    case resolve(String)

    /// Only a web link can be looked up; anything else, or the switch off, stays on the old page.
    static func start(enabled: Bool, hasClient: Bool, url: URL?) -> NextBookmarkGateDecision {
        guard enabled, hasClient, let url, let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host() != nil
        else { return .legacy }
        return .resolve(url.absoluteString)
    }

    enum Outcome: Equatable, Sendable {
        case legacy
        case page(NextItem)
    }

    /// The new page for an item the new API has; the old page for no match or a failure.
    static func finish(_ result: Result<NextItem?, Error>) -> Outcome {
        if case let .success(item?) = result { return .page(item) }
        return .legacy
    }
}

/// The two colour modes of the page, in plain values; `NextBookmarkPalette` turns them into colours.
enum NextBookmarkPaletteMode: Equatable, Sendable {
    /// The app's own day or night colours.
    case neutral
    /// White on the creator's colour, dark in day and night.
    case tinted(NextPageTint.Color)

    /// With the colour on, the page is near-black until (and unless) the picture gives a colour.
    static func resolve(colourOn: Bool, tint: NextPageTint.Color?) -> NextBookmarkPaletteMode {
        colourOn ? .tinted(tint ?? NextPageTint.neutral) : .neutral
    }
}

enum NextBookmarkPixels {
    /// The side of the square the picture is drawn into, as the web's canvas.
    static let side = 32

    /// Premultiplied RGBA, as Core Graphics draws it, back to the straight alpha a canvas's
    /// `getImageData` returns, rounding as browsers do.
    static func unpremultiplied(_ rgba: [UInt8]) -> [UInt8] {
        var out = rgba
        var i = 0
        while i + 3 < out.count {
            let alpha = Int(out[i + 3])
            if alpha == 0 {
                out[i] = 0; out[i + 1] = 0; out[i + 2] = 0
            } else if alpha < 255 {
                for c in i..<(i + 3) {
                    out[c] = UInt8(min(255, (Int(out[c]) * 255 + alpha / 2) / alpha))
                }
            }
            i += 4
        }
        return out
    }
}
