import Foundation

// What the new Home shows, ported from apps/next-web (`spotlight.ts`, `toCardItem` in
// `bentoSections.ts`). Keep the two in step: the web app is where Home is tried first.

enum NextCardKind: String, Hashable, Sendable {
    case video, podcast, article, post
}

/// One saved thing as a card shows it.
struct NextCardItem: Hashable, Identifiable, Sendable {
    struct Creator: Hashable, Sendable {
        var name: String
        var handle: String?
        var avatarURL: URL?
    }

    var id: String
    var kind: NextCardKind
    var url: URL
    /// Posts have none: their words are the card.
    var title: String?
    var creator: Creator
    var description: String?
    var body: String?
    var pictureURL: URL?
    var durationMinutes: Double?
    var savedAt: Date?
    /// 0...1 for something started, nil otherwise.
    var progress: Double?
    /// The card as the API sent it, so the bookmark page opens on what the card already knows.
    var seed: NextCardSeed? = nil
    /// A zine owner's note on the card, after their name ("Erik: Watch this first"). Small grid
    /// cells have no description line, so a zine draws this under them instead.
    var note: String? = nil

    var hasPicture: Bool { pictureURL != nil }
}

/// The API's card behind a `NextCardItem`, handed to the bookmark page when the card is tapped
/// (`NextItem(preview:)`). Compared by the card's state rather than every word, so carrying it
/// costs Home's diffing next to nothing; the page reads the item again anyway.
struct NextCardSeed: Hashable, Sendable {
    var card: NextHomeCard

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.card.id == rhs.card.id && lhs.card.status == rhs.card.status && lhs.card.archived == rhs.card.archived
            && lhs.card.progress == rhs.card.progress
    }

    func hash(into hasher: inout Hasher) { hasher.combine(card.id) }
}

extension NextCardItem {
    /// A Home card or library item as a card. Unsupported types and unreadable URLs give nil.
    init?(_ card: NextHomeCard) {
        let content = card.content
        guard let kind = Self.kind(of: content.type),
              let url = URL(string: content.url), let rawHost = url.host(), url.scheme != nil
        else { return nil }
        let host = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
        let trimmed = { (value: String?) -> String? in
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty
            else { return nil }
            return value
        }
        // A post's creator can be stored as "Ray Dalio (@RayDalio)".
        let parts = kind == .post
            ? NextBookmarkText.splitCreator(content.creator?.name, profileURL: content.creator?.url) : nil
        let name = parts?.name ?? trimmed(content.creator?.name) ?? host
        let handle = kind == .post
            ? content.post?.handle.map { "@" + $0 } ?? parts?.handle ?? Self.handle(of: content.url).map { "@" + $0 }
            : nil
        let title = trimmed(content.title)
        let seconds = content.durationSeconds.flatMap { $0 > 0 ? $0 : nil }
        let summary = trimmed(content.summary) ?? trimmed(content.description)
        self.init(
            id: card.id,
            kind: kind,
            url: url,
            // A post's title is only its first words again, so the card shows the words themselves.
            title: kind == .post ? nil : (title ?? host),
            creator: Creator(name: name, handle: handle, avatarURL: Self.https(content.creatorImageUrl)),
            description: kind == .post ? nil : summary,
            body: kind == .post ? (trimmed(content.preview) ?? title ?? summary) : trimmed(content.preview),
            pictureURL: Self.https(content.thumbnail),
            durationMinutes: kind == .article
                ? content.readMinutes.map(Double.init)
                : seconds.map { $0 / 60 },
            savedAt: card.savedAt.flatMap(Self.date),
            progress: Self.fraction(card.progress, seconds: seconds),
            seed: NextCardSeed(card: card)
        )
    }

    static func kind(of type: String) -> NextCardKind? {
        switch type {
        case "video": .video
        case "podcast_episode": .podcast
        case "post", "thread": .post
        case "article", "book", "unknown": .article
        default: nil
        }
    }

    private static func https(_ value: String?) -> URL? {
        guard let value, value.hasPrefix("https://") else { return nil }
        return URL(string: value)
    }

    private static func handle(of url: String) -> String? {
        let pattern = #"^https://(?:www\.)?(?:x|twitter)\.com/([A-Za-z0-9_]{1,15})/status/"#
        guard let match = url.range(of: pattern, options: .regularExpression) else { return nil }
        let path = url[match].split(separator: "/")
        // `x.com/i/status/…` is X's address for a post whoever wrote it, not someone called "i".
        return path.count >= 3 && path[2] != "i" ? String(path[2]) : nil
    }

    private static func fraction(_ progress: NextProgress, seconds: Double?) -> Double? {
        guard progress.completedAt == nil, let position = progress.position, position > 0 else { return nil }
        // Reading progress arrives as a fraction labelled "seconds"; with no length to divide by,
        // a position under one can only be that fraction.
        let value: Double? = switch progress.unit {
        case "fraction": position
        case "seconds" where seconds != nil: position / seconds!
        case "seconds" where position < 1: position
        default: nil
        }
        return value.map { min(1, max(0, $0)) }
    }

    /// An API timestamp, with or without fractional seconds. The two formatters are made once:
    /// making two per card was most of the cost of laying out a Home page.
    /// (`ISO8601DateFormatter` is safe to share between threads.)
    static func date(_ value: String) -> Date? {
        withFraction.date(from: value) ?? plain.date(from: value)
    }

    nonisolated(unsafe) private static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) private static let plain = ISO8601DateFormatter()
}

/// One block of Home: a big card and the short list beside it.
struct NextSpread: Hashable, Identifiable, Sendable {
    var hero: NextCardItem
    var rows: [NextCardItem]
    var id: String { hero.id }
}

/// A block as placed on a page: `index` counts blocks from the top of the page, so the big card
/// swaps sides from one block to the next across sections. Identity is the block's place in what
/// it belongs to (`slot`), not its big card: a card that leaves, or a fresh copy of the page that
/// moves a card, changes what a block shows, never which block it is, so no block is made again
/// and the page does not jump.
struct NextHomeBlock: Hashable, Identifiable, Sendable {
    /// What the block belongs to (a section's id, or the open saves).
    var group: String
    var spread: NextSpread
    var index: Int
    /// The block's place within its group, from 0.
    var slot: Int

    init(group: String, spread: NextSpread, index: Int, slot: Int? = nil) {
        self.group = group
        self.spread = spread
        self.index = index
        self.slot = slot ?? index
    }

    var id: String { "\(group)-\(slot)" }
}

/// One element of a Home page, top to bottom.
enum NextHomeElement: Hashable, Identifiable, Sendable {
    /// A heading over a sideways rail of tiles: the inbox, Recently opened, The ones that got away.
    case rail(id: String, title: String, cards: [NextCardItem])
    /// A heading over one or more blocks: Just saved, an edition's collection. `more` follows
    /// the blocks as a tight two-column grid of small cards: a zine section's cards past its
    /// big card and three rows (Erik, 19 Dec 2026: zines as tight as Home).
    case section(id: String, title: String, blocks: [NextHomeBlock], more: [NextCardItem] = [])
    /// A heading over a tight grid of small cards, two columns and three rows to a page, in pages
    /// swiped sideways with dots under them: a `grid` collection (Erik, 17 Dec 2026).
    case grid(id: String, title: String, cards: [NextCardItem])
    /// A block of the open saves; `heading` titles the first block of the tail.
    case block(NextHomeBlock, heading: String?)

    var id: String {
        switch self {
        case let .rail(id, _, _), let .section(id, _, _, _), let .grid(id, _, _): id
        case let .block(block, _): block.id
        }
    }

    /// Every card the element shows.
    var cards: [NextCardItem] {
        switch self {
        case let .rail(_, _, cards), let .grid(_, _, cards): cards
        case let .section(_, _, blocks, more): blocks.flatMap { [$0.spread.hero] + $0.spread.rows } + more
        case let .block(block, _): [block.spread.hero] + block.spread.rows
        }
    }
}

enum NextHomeFeed {
    /// The heading over the open saves that follow an edition's sections.
    static let tailTitle = "Everything else"
    /// A rail of waiting or missed things shows once it has this many cards.
    static let railMinimum = 3
    /// Headings for the `resume` and `missed` rails when the API sends no title.
    static let recentlyOpenedTitle = "Recently opened"
    static let missedFallbackTitle = "The ones that got away"

    /// A whole Home page, top to bottom. Pure: the same Home, saves and inbox give the same
    /// elements, order and ids.
    ///
    /// Under "All", when Home has an edition (at least one `collection` section), the page is
    /// (Erik, 3 Dec 2026: sideways lists for the inbox, recently opened and the ones that got away,
    /// edited sections in the Spotlight layout between them, biased towards recency; 5 Dec 2026:
    /// Just saved at the very top): Just saved (the `recent` section); the inbox rail; the rest of
    /// the first half of the Spotlight sections (every section but `resume` and `missed`, Just
    /// saved counted, otherwise in the API's order); the `resume` rail ("Recently opened"); the
    /// rest of the Spotlight sections; the `missed` rail; then "Everything else":
    /// the open saves not shown above, in blocks of four. Absent rails are simply left out.
    /// Without an edition, and under the format filters, it is the open saves in blocks of four as
    /// before, with the inbox rail after the first block and the missed rail after the third.
    ///
    /// `reservesInbox`: the inbox has not answered yet but Home's counts say its rail will show,
    /// so the rail is placed now with no cards (drawn as an empty rail of the same height) and the
    /// page does not move down when the cards arrive.
    static func page(
        home: NextHome?, saves: [NextItem], inbox: [NextCardItem], filter: NextContentFilter,
        reservesInbox: Bool = false, options: NextHomeListOptions = .standard
    ) -> [NextHomeElement] {
        let reservesInbox = reservesInbox && filter == .all && inbox.count < railMinimum
        guard filter == .all, let home, home.sections.contains(where: { $0.kind == "collection" }) else {
            return feedPage(home: filter == .all ? home : nil, saves: saves,
                            inbox: filter == .all ? inbox : [], filter: filter, reservesInbox: reservesInbox,
                            options: options)
        }
        var used = Set<String>()
        var ids = Set<String>()
        var blockIndex = 0
        var recentlyOpened: [NextHomeElement] = []
        var gotAway: [NextHomeElement] = []
        var spotlight: [NextHomeElement] = []
        var leadsWithJustSaved = false
        // Just saved leads the page, ahead of an edition's lead collection too, so it is read
        // first. Otherwise cards are claimed in the API's order, so a card the server (wrongly)
        // sent twice stays in the section the API put first; the page then shows each card once.
        var sections = home.sections
        if let recent = sections.firstIndex(where: { $0.kind == "recent" }) {
            sections.insert(sections.remove(at: recent), at: 0)
        }
        for section in sections {
            // The server never repeats a card across sections; should it, the first one wins.
            var seen = Set<String>()
            let cards = section.cards.compactMap(NextCardItem.init)
                .filter { !used.contains($0.id) && seen.insert($0.id).inserted }
            // A collection needs two cards, as the API has it; one can fall to a single card
            // here when the other was just finished and Home has not been read again yet. Its
            // last card then stays free for the tail.
            guard !cards.isEmpty, section.kind != "collection" || cards.count >= 2 else { continue }
            if section.kind == "missed", cards.count < railMinimum { continue }
            // A Spotlight section's cards past its block are claimed too: they wait as its
            // backlog, not in the tail, so finishing a shown card moves the next one up in place.
            used.formUnion(cards.map(\.id))
            let title = section.title.trimmingCharacters(in: .whitespacesAndNewlines)
            // The section's own id, not its first card's: finishing that card must not make the
            // whole section a new one.
            var id = "\(section.kind)-\(section.id)"
            while ids.contains(id) { id += "+" }
            ids.insert(id)
            switch section.kind {
            case "resume":
                recentlyOpened.append(.rail(id: id, title: title.isEmpty ? recentlyOpenedTitle : title, cards: cards))
            case "missed":
                gotAway.append(.rail(id: id, title: title.isEmpty ? missedFallbackTitle : title, cards: cards))
            case "collection" where section.layout == "grid":
                spotlight.append(.grid(id: id, title: title, cards: Array(cards.prefix(gridCardLimit))))
            default:
                // `recent`, `collection`, and any kind this app does not know yet. Blocks are
                // numbered in page order (rails have none), so sides alternate down the page.
                let blocks = sectionBlocks(cards).enumerated().map { slot, spread in
                    defer { blockIndex += 1 }
                    return NextHomeBlock(group: id, spread: spread, index: blockIndex, slot: slot)
                }
                if section.kind == "recent", spotlight.isEmpty { leadsWithJustSaved = true }
                spotlight.append(.section(id: id, title: title, blocks: blocks))
            }
        }
        let firstRun = (spotlight.count + 1) / 2
        var elements: [NextHomeElement] = leadsWithJustSaved ? [spotlight[0]] : []
        let waiting = inbox.filter { !used.contains($0.id) }
        if waiting.count >= railMinimum {
            elements.append(.rail(id: "inbox", title: "Inbox", cards: waiting))
            used.formUnion(waiting.map(\.id))
        } else if reservesInbox {
            elements.append(.rail(id: "inbox", title: "Inbox", cards: []))
        }
        elements += spotlight.prefix(firstRun).dropFirst(leadsWithJustSaved ? 1 : 0)
        elements += recentlyOpened
        elements += spotlight.dropFirst(firstRun)
        elements += gotAway
        let rest = saves.filter(\.isOpenSave).compactMap { NextCardItem($0.asHomeCard) }
            .filter { !used.contains($0.id) }
        for (offset, spread) in spreads(rest).enumerated() {
            elements.append(.block(NextHomeBlock(group: "tail", spread: spread, index: blockIndex + offset, slot: offset),
                                   heading: offset == 0 ? tailTitle : nil))
        }
        return elements
    }

    /// The page before editions: the feed in blocks of four, the inbox rail after the first block
    /// and the missed rail after the third (or the last, when there are fewer).
    private static func feedPage(
        home: NextHome?, saves: [NextItem], inbox: [NextCardItem], filter: NextContentFilter,
        reservesInbox: Bool, options: NextHomeListOptions
    ) -> [NextHomeElement] {
        let spreads = spreads(items(home: home, saves: saves, filter: filter, options: options))
        let missed = missed(home: home)
        let missedAfter = min(2, spreads.count - 1)
        var elements: [NextHomeElement] = []
        for (index, spread) in spreads.enumerated() {
            elements.append(.block(NextHomeBlock(group: "feed", spread: spread, index: index), heading: nil))
            if index == 0, inbox.count >= railMinimum {
                elements.append(.rail(id: "inbox", title: "Inbox", cards: inbox))
            } else if index == 0, reservesInbox {
                elements.append(.rail(id: "inbox", title: "Inbox", cards: []))
            }
            if index == missedAfter, missed.count >= railMinimum {
                elements.append(.rail(id: "missed", title: missedTitle(home: home), cards: missed))
            }
        }
        return elements
    }

    /// The most cards a Spotlight section shows: its big card and a list of three (Erik, 4 Dec
    /// 2026: "a spotlight card with list of 3 next to it, not 4"), on every layout.
    static let sectionCardLimit = 4
    /// The most cards a `grid` collection shows: two pages of six (the API sends at most this).
    static let gridCardLimit = 12
    /// Cards on one page of a grid: two columns, three rows.
    static let gridPage = 6

    /// A section's one block: a big card and up to three rows, from its first
    /// `sectionCardLimit` cards. The section's later cards are its backlog: they are not drawn
    /// here nor in the tail, and move up when a shown card is finished, archived or removed.
    static func sectionBlocks(_ cards: [NextCardItem]) -> [NextSpread] {
        guard !cards.isEmpty else { return [] }
        return [spread(Array(cards.prefix(sectionCardLimit)))]
    }

    private static func spread(_ group: [NextCardItem]) -> NextSpread {
        let hero = group.first(where: \.hasPicture) ?? group[0]
        return NextSpread(hero: hero, rows: group.filter { $0.id != hero.id })
    }

    /// What Home shows, in order. Under "All", up to four things you have started lead (those with
    /// a picture first), then the open saves as the API ordered them. A format filter shows only
    /// the saves, which the API has already narrowed and ordered: open ones, or with `options`
    /// finished or archived ones too.
    static func items(
        home: NextHome?, saves: [NextItem], filter: NextContentFilter, options: NextHomeListOptions = .standard
    ) -> [NextCardItem] {
        guard filter == .all else { return saves.filter(options.keeps).compactMap { NextCardItem($0.asHomeCard) } }
        let open = saves.filter(\.isOpenSave).compactMap { NextCardItem($0.asHomeCard) }
        let resume = (home?.sections.first { $0.kind == "resume" }?.cards ?? [])
            .compactMap(NextCardItem.init).prefix(4)
        let opening = resume.filter(\.hasPicture) + resume.filter { !$0.hasPicture }
        let used = Set(opening.map(\.id))
        return opening + open.filter { !used.contains($0.id) }
    }

    /// Inbox items as cards for the sideways rail.
    static func inbox(_ items: [NextItem]) -> [NextCardItem] {
        items.filter(\.isWaitingInInbox).compactMap { NextCardItem($0.asHomeCard) }
    }

    /// The most cards the inbox rail shows.
    static let inboxRailLimit = 16

    /// The inbox rail's cards from the inbox's items.
    static func inboxRail(_ items: [NextItem]) -> [NextCardItem] {
        Array(inbox(items).prefix(inboxRailLimit))
    }

    /// Old saves never started, resurfaced by the API in its `missed` section, as cards for the
    /// sideways rail, in the API's order. Empty when Home has no such section.
    static func missed(home: NextHome?) -> [NextCardItem] {
        (missedSection(home)?.cards ?? []).compactMap(NextCardItem.init)
    }

    /// The missed rail's heading: the API's title, or "The ones that got away" without one.
    static func missedTitle(home: NextHome?) -> String {
        let title = missedSection(home)?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? missedFallbackTitle : title
    }

    private static func missedSection(_ home: NextHome?) -> NextHomeSection? {
        home?.sections.first { $0.kind == "missed" }
    }

    /// Groups of four, in order. The first item with a picture in each group is its big card; the
    /// rest are its rows. A last, shorter group still gets a big card.
    static func spreads(_ items: [NextCardItem]) -> [NextSpread] {
        stride(from: 0, to: items.count, by: 4).map { start in
            spread(Array(items[start..<min(start + 4, items.count)]))
        }
    }
}

/// Footer text, as `packages/next-ui/src/format.ts` writes it.
enum NextCardFormat {
    /// 13 -> "13 min", 87 -> "1 h 27 min", 120 -> "2 h".
    static func duration(_ minutes: Double) -> String {
        let whole = max(1, Int(minutes.rounded()))
        if whole < 60 { return "\(whole) min" }
        let rest = whole % 60
        return rest > 0 ? "\(whole / 60) h \(rest) min" : "\(whole / 60) h"
    }

    /// "Saved 2d ago". Units: m, h, d, w, mo, y.
    static func saved(_ date: Date, now: Date = Date()) -> String {
        var value = max(0, Int(floor(now.timeIntervalSince(date) / 60)))
        var unit = "m"
        for (size, label) in [(60.0, "m"), (24, "h"), (7, "d"), (4.35, "w"), (12, "mo")] {
            unit = label
            if Double(value) < size { break }
            value = Int(floor(Double(value) / size))
            unit = "y"
        }
        return value == 0 ? "Saved just now" : "Saved \(value)\(unit) ago"
    }

    /// "8 min left" for something started and not finished; "In progress" without a length.
    static func left(_ item: NextCardItem) -> String? {
        guard let done = item.progress, done > 0, done < 1 else { return nil }
        guard let minutes = item.durationMinutes, minutes > 0 else { return "In progress" }
        return "\(duration(minutes * (1 - done))) left"
    }

    /// "Finished" or "Archived" for a save that is no longer open, shown on Home's format pages
    /// when their filter button lets those in; nil for an open one.
    static func state(_ item: NextCardItem) -> String? {
        guard let card = item.seed?.card else { return nil }
        if card.progress.completedAt != nil { return "Finished" }
        if card.archived == true { return "Archived" }
        return nil
    }

    /// "39 min", "9 min read"; nil for a post or without a length.
    static func length(_ item: NextCardItem) -> String? {
        guard item.kind != .post, let minutes = item.durationMinutes, minutes > 0 else { return nil }
        return item.kind == .article ? "\(duration(minutes)) read" : duration(minutes)
    }

    /// The rest of the footer after `left`: length, then when it was saved.
    static func rest(_ item: NextCardItem, now: Date = Date()) -> String {
        var parts: [String] = []
        if left(item) == nil, item.kind != .post, let minutes = item.durationMinutes, minutes > 0 {
            parts.append(item.kind == .article ? "\(duration(minutes)) read" : duration(minutes))
        }
        if let savedAt = item.savedAt { parts.append(saved(savedAt, now: now)) }
        return parts.joined(separator: " · ")
    }
}
