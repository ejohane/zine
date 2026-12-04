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

    var hasPicture: Bool { pictureURL != nil }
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
        let name = trimmed(content.creator?.name) ?? host
        let handle = kind == .post ? Self.handle(of: content.url).map { "@" + $0 } : nil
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
            progress: Self.fraction(card.progress, seconds: seconds)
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
        return path.count >= 3 ? String(path[2]) : nil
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

    static func date(_ value: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

/// One block of Home: a big card and the short list beside it.
struct NextSpread: Hashable, Identifiable, Sendable {
    var hero: NextCardItem
    var rows: [NextCardItem]
    var id: String { hero.id }
}

enum NextHomeFeed {
    /// What Home shows, in order. Under "All", up to four things you have started lead (those with
    /// a picture first), then the open saves as the API ordered them. A format filter shows only
    /// the saves, which the API has already narrowed.
    static func items(home: NextHome?, saves: [NextItem], filter: NextContentFilter) -> [NextCardItem] {
        let open = saves.filter(\.isOpenSave).compactMap { NextCardItem($0.asHomeCard) }
        guard filter == .all else { return open }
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

    /// Old saves never started, resurfaced by the API in its `missed` section, as cards for the
    /// sideways rail, in the API's order. Empty when Home has no such section.
    static func missed(home: NextHome?) -> [NextCardItem] {
        (missedSection(home)?.cards ?? []).compactMap(NextCardItem.init)
    }

    /// The missed rail's heading: the API's title, or "Ones you missed" without one.
    static func missedTitle(home: NextHome?) -> String {
        let title = missedSection(home)?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? "Ones you missed" : title
    }

    private static func missedSection(_ home: NextHome?) -> NextHomeSection? {
        home?.sections.first { $0.kind == "missed" }
    }

    /// Groups of four, in order. The first item with a picture in each group is its big card; the
    /// rest are its rows. A last, shorter group still gets a big card.
    static func spreads(_ items: [NextCardItem]) -> [NextSpread] {
        stride(from: 0, to: items.count, by: 4).map { start in
            let group = Array(items[start..<min(start + 4, items.count)])
            let hero = group.first(where: \.hasPicture) ?? group[0]
            return NextSpread(hero: hero, rows: group.filter { $0.id != hero.id })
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
