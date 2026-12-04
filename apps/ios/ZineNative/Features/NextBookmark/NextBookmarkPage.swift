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
    /// The main button's one word; its mark says where it opens.
    static let openTitle = "Open"

    var kind: NextBookmarkKind
    var host: String
    /// The title, or the host when there is none.
    var title: String
    var creator: String?
    /// What is left of something started ("23 min"), shown in the accent colour.
    var left: String?
    /// Kind, length (unless something is left) and published date.
    var meta: [String]
    /// What VoiceOver reads for the main button: "Open in YouTube", "Open example.com".
    var actionLabel: String
    /// The platform's mark the main button shows before its one word, "Open".
    var sourceMark: NextBookmarkSourceMark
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
        sourceMark = NextBookmarkText.sourceMark(platform: content.platform ?? "", url: content.url)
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

    // MARK: Layout

    /// The description under the hero's buttons, from one source so the page never says the same
    /// thing twice: the creator's description prose when there is some, else Zine's summary.
    var heroDescription: NextBookmarkDescription? {
        if !about.isEmpty { return NextBookmarkDescription(short: about, full: fullDescription, isSummary: false) }
        if let summary { return NextBookmarkDescription(short: summary, full: nil, isSummary: true) }
        return nil
    }

    /// Zine's summary as "At a glance", only when the hero shows the creator's description.
    var glance: String? { heroDescription?.isSummary == false ? summary : nil }

    /// The list beside the hero (below it on a narrow page): chapters when the item has them,
    /// else the creator's other items.
    var sideList: NextBookmarkSideList {
        if !chapters.isEmpty { return .chapters }
        return expectSiblings ? .siblings : .none
    }

    /// What sits beside the hero, in order: the list, the description's links, then the small
    /// facts. With neither a list nor links, the glance and topics move up beside the hero.
    var sideSections: [NextBookmarkSection] {
        var sections: [NextBookmarkSection] = []
        switch sideList {
        case .chapters: sections.append(.chapters)
        case .siblings: sections.append(.siblings)
        case .none: break
        }
        if !links.isEmpty { sections.append(.links) }
        if sections.isEmpty {
            if glance != nil { sections.append(.glance) }
            if !topics.isEmpty { sections.append(.topics) }
        }
        sections.append(.facts)
        return sections
    }

    /// The full-width band below, in order. "More from" shows there as cards only when chapters
    /// took the list beside the hero. Your notes always end it.
    var bandSections: [NextBookmarkSection] {
        let side = sideSections
        var sections: [NextBookmarkSection] = []
        if !people.isEmpty || !mentioned.isEmpty { sections.append(.people) }
        if sideList == .chapters, expectSiblings { sections.append(.siblingCards) }
        if glance != nil, !side.contains(.glance) { sections.append(.glance) }
        if !topics.isEmpty, !side.contains(.topics) { sections.append(.topics) }
        sections.append(.notes)
        return sections
    }

    /// The people and things mentioned, people first, each with the line under its avatar. The
    /// item's own creator is marked, so their circle can show the creator's picture; entities
    /// carry no picture of their own, so everyone else keeps initials.
    var mentions: [NextBookmarkMention] {
        (people + mentioned).map { entity in
            NextBookmarkMention(
                name: entity.name, initials: NextBookmarkText.initials(entity.name),
                role: Self.role(entity, creator: creator, kind: kind),
                isCreator: Self.isCreator(entity, creator: creator))
        }
    }

    /// A person named as the item's creator, ignoring case and accents.
    static func isCreator(_ entity: NextEntity, creator: String?) -> Bool {
        guard trimmed(entity.kind)?.lowercased() == "person", let creator else { return false }
        return creator.compare(entity.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    var mentionsHeading: String {
        switch (people.isEmpty, mentioned.isEmpty) {
        case (false, true): "People"
        case (true, false): "Mentioned"
        default: "People and things mentioned"
        }
    }

    /// The line under an avatar: the item's own creator by what they do on it, anyone else as
    /// mentioned, a thing by its kind ("Company").
    static func role(_ entity: NextEntity, creator: String?, kind: NextBookmarkKind) -> String {
        let entityKind = trimmed(entity.kind)?.lowercased()
        if entityKind == "person" {
            guard isCreator(entity, creator: creator) else { return "Mentioned" }
            switch kind {
            case .podcast: return "Host"
            case .video: return "Creator"
            case .article, .post: return "Author"
            }
        }
        guard let entityKind else { return "Mentioned" }
        let words = entityKind.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The "more" menu offers Archive only for a save that is not archived yet; it does what the
    /// bookmark toggle's off does.
    static func canArchive(status: String?, isBookmarked: Bool) -> Bool {
        status == "saved" && isBookmarked
    }

    /// The inline words that open and close the hero's description.
    static let moreLabel = "MORE"
    static let lessLabel = "LESS"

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

/// One "More from" row as drawn: its words worked out once per list, not on every draw.
struct NextSiblingRow: Identifiable, Equatable, Sendable {
    var item: NextItem
    var key: NextSiblingGroup.Key
    var kind: NextBookmarkKind
    var label: String
    /// "57 min · Saved 23 Nov"; empty when there is nothing to say.
    var meta: String
    var id: String { item.id }
}

struct NextSiblingRowGroup: Identifiable, Equatable, Sendable {
    var key: NextSiblingGroup.Key
    var rows: [NextSiblingRow]
    var id: NextSiblingGroup.Key { key }
}

/// Everything the page draws from its item and lists, worked out together once per change of
/// either (the store keeps it), instead of on every draw of the page and of each row.
struct NextBookmarkLayout: Sendable {
    var page: NextBookmarkPage
    /// "More from" whole, and cut to `NextBookmarkPage.shortList`.
    var everything: [NextSiblingRowGroup]
    var short: [NextSiblingRowGroup]
    var everythingCount: Int
    var shortCount: Int

    init(
        item: NextItem, isFinished: Bool, siblingsLoaded: Bool, saved: [NextItem], feed: [NextItem],
        finished: [NextItem], now: Date = Date()
    ) {
        let all = NextBookmarkSiblings.orderSiblings(saved: saved, feed: feed, finished: finished, currentId: item.id)
        let cut = NextBookmarkSiblings.orderSiblings(
            saved: saved, feed: feed, finished: finished, currentId: item.id, limits: NextBookmarkPage.shortList)
        let count = all.reduce(0) { $0 + $1.items.count }
        page = NextBookmarkPage(item: item, isFinished: isFinished, siblingsLoaded: siblingsLoaded, siblingCount: count, now: now)
        let creator = page.creator
        var rows: [String: NextSiblingRow] = [:]
        func groups(_ list: [NextSiblingGroup]) -> [NextSiblingRowGroup] {
            list.map { group in
                NextSiblingRowGroup(key: group.key, rows: group.items.map { sibling in
                    if let known = rows[sibling.id], known.key == group.key { return known }
                    let row = NextSiblingRow(
                        item: sibling, key: group.key, kind: NextBookmarkText.kindOf(sibling.content.type),
                        label: NextBookmarkPage.siblingLabel(sibling, creator: creator),
                        meta: NextBookmarkPage.siblingMeta(sibling, now: now))
                    rows[sibling.id] = row
                    return row
                })
            }
        }
        everything = groups(all)
        short = groups(cut)
        everythingCount = count
        shortCount = cut.reduce(0) { $0 + $1.items.count }
    }
}

/// The hero's description: `short` cut to two lines, `full` (when longer) shown on MORE.
struct NextBookmarkDescription: Equatable, Sendable {
    var short: String
    var full: String?
    /// Zine's summary standing in for a missing description.
    var isSummary: Bool

    /// What the description shows open.
    var expandedText: String { full ?? short }
}

enum NextBookmarkSideList: Equatable, Sendable {
    case chapters, siblings, none
}

/// The sections of the page after the hero, beside it or in the band below.
enum NextBookmarkSection: Equatable, Sendable {
    case chapters, siblings, links, glance, topics, facts, people, siblingCards, notes
}

/// One avatar in the people row.
struct NextBookmarkMention: Equatable, Sendable {
    var name: String
    var initials: String
    var role: String
    /// The item's own creator, whose circle shows the creator's picture when there is one.
    var isCreator = false
}

/// The hero's type, modest beside the artwork as on an album or show page. One size at every
/// width, phone or the opened Duo's columns: the title at the ramp's `reading` size (17pt) in the
/// title token's bold, with the title token's -0.03em tracking; the creator under it at the
/// ramp's `body` size (15pt), regular, with their picture to its left.
enum NextBookmarkTitleScale {
    /// The item's title, and a post's headline in its place (`ZineNextTokens.TypeScale.reading`).
    static let titleSize: CGFloat = 17
    /// The creator's name under the title (`ZineNextTokens.TypeScale.body`).
    static let creatorSize: CGFloat = 15
    /// The creator's picture to the left of their name.
    static let creatorAvatarSize: CGFloat = 26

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
