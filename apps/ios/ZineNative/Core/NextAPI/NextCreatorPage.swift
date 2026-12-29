import Foundation

// The creator page's words and decisions (docs/design/creator-library/SPEC.md, "Creator page"),
// worked out once per change of the creator record or their lists, never on every draw.

/// What a creator is, which decides the avatar's shape, the words and the rows.
enum NextCreatorKind: String, Hashable, Sendable {
    /// A YouTube (or other video) channel: round avatar, video rows.
    case channel
    /// A podcast or Spotify show: rounded-square art, episode rows.
    case show
    /// A site, newsletter or writer: rounded-square art, article rows.
    case publication
    /// An X account: round avatar, post rows; Zine cannot follow it.
    case account

    /// From the API's `kind`, else the platform, else their commonest content type.
    static func of(_ record: NextCreatorRecord) -> NextCreatorKind {
        if let kind = record.kind.flatMap(NextCreatorKind.init(rawValue:)) { return kind }
        let type = NextLibraryDerivation.commonest(
            record.types.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key))
        return NextLibraryDerivation.kind(platform: record.platform, type: type)
            .flatMap(NextCreatorKind.init(rawValue:)) ?? .publication
    }

    /// Channels and accounts are people or brands with round avatars; shows and publications have
    /// square art.
    var roundAvatar: Bool { self == .channel || self == .account }

    var rowKind: NextBookmarkKind {
        switch self {
        case .channel: .video
        case .show: .podcast
        case .publication: .article
        case .account: .post
        }
    }
}

/// The hero's three controls. The left and right are quiet glass circles; the middle is the loud pill.
struct NextCreatorControls: Equatable, Sendable {
    enum Side: Equatable, Sendable {
        /// Follow (plus) or Following (check).
        case follow(following: Bool)
        /// Search this creator's saves.
        case search
        /// Open the profile in the provider's app or the browser.
        case profile
        /// A menu (X: open profile, share).
        case more
    }

    enum Pill: Equatable, Sendable {
        /// Opens the newest item.
        case latest
        /// Opens the profile (X, where Zine does not follow).
        case profile
    }

    var leading: Side
    var pill: Pill
    var pillTitle: String
    /// The SF Symbol before the pill's title, if any.
    var pillSymbol: String?
    var trailing: Side
}

struct NextCreatorPage: Sendable {
    var record: NextCreatorRecord
    var kind: NextCreatorKind

    init(record: NextCreatorRecord) {
        self.record = record
        kind = NextCreatorKind.of(record)
    }

    var name: String { record.name }
    var isFollowing: Bool { record.subscription != nil }
    /// Only creators the API says can be followed get a Follow button. X never can.
    var canFollow: Bool { record.followable && kind != .account }

    /// The address to follow them by.
    var followAddress: String? { record.followUrl ?? record.url }
    /// The site a follow on the open web takes in ("arslan.io"): one site can have many writers.
    var followSite: String? {
        guard record.platform == "web" || record.platform == "rss", kind == .publication else { return nil }
        return followAddress.map(NextBookmarkText.hostOf).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Why a follow didn't take: a site without a feed won't have one on a second try.
    func followFailure(_ error: Error) -> String {
        if case let NextAPIError.service(_, code, _, _) = error, code == "no_delivery_route" || code == "no_route" {
            return "Zine couldn’t find a feed for \(followSite ?? name)."
        }
        return "Couldn't follow \(name). Try again."
    }

    // MARK: Hero words

    /// The service's name: "YouTube", "Spotify", "Substack", "X", or nil for a plain site.
    var service: String? {
        switch record.platform {
        case "youtube": "YouTube"
        case "spotify": "Spotify"
        case "substack": "Substack"
        case "x": "X"
        case "apple_podcasts", "apple": "Apple Podcasts"
        default: nil
        }
    }

    /// The mark beside the kind line.
    var mark: NextBookmarkSourceMark {
        if record.platform == nil || record.platform == "web" || record.platform == "rss" {
            switch kind {
            case .show: return .symbol("dot.radiowaves.left.and.right")
            case .publication: return .symbol("doc.text")
            case .channel: return .symbol("play.rectangle")
            case .account: return .symbol("person")
            }
        }
        if kind == .show && record.platform != "spotify" { return .symbol("dot.radiowaves.left.and.right") }
        if kind == .publication && record.platform != "substack" { return .symbol("doc.text") }
        return NextBookmarkText.sourceMark(platform: record.platform ?? "", url: record.url ?? "")
    }

    /// "@kestrel_dev" from an X profile address.
    var handle: String? {
        guard let url = record.url, let parsed = URL(string: url) else { return nil }
        let host = NextBookmarkText.hostOf(url)
        guard host == "x.com" || host == "twitter.com" || host == "mobile.twitter.com" else { return nil }
        let first = parsed.pathComponents.first { $0 != "/" }
        guard let first, !first.isEmpty, first != "i" else { return nil }
        return "@" + first
    }

    /// "YouTube channel", "Podcast · Spotify", "Writer at Margins · Substack", "@handle on X".
    /// `publication` is the publication the writer's items come from, when it differs from them.
    func kindLine(publication: String? = nil) -> String {
        switch kind {
        case .channel:
            return service.map { "\($0) channel" } ?? "Channel"
        case .show:
            return ["Podcast", service].compactMap { $0 }.joined(separator: " · ")
        case .publication:
            if let publication, publication.caseInsensitiveCompare(name) != .orderedSame {
                return ["Writer at \(publication)", service].compactMap { $0 }.joined(separator: " · ")
            }
            let host = record.url.map(NextBookmarkText.hostOf).flatMap { $0.isEmpty ? nil : $0 }
            return ["Publication", service ?? host].compactMap { $0 }.joined(separator: " · ")
        case .account:
            return handle.map { "\($0) on X" } ?? "On X"
        }
    }

    /// Everything of theirs you saved: open, finished and archived saves. From the total less the
    /// inbox, since `finished` and `archived` overlap (a finished save can be archived); the sum
    /// only for a record without a total.
    var savedTotal: Int {
        let counts = record.counts
        if counts.total > 0 { return max(0, counts.total - counts.inbox) }
        return counts.saved + counts.finished + counts.archived
    }

    /// "38 saved · 12 finished · 3 new"; X: "17 saved posts · 4 threads".
    var countsLine: String {
        let counts = record.counts
        if kind == .account {
            let threads = record.types["thread"] ?? 0
            return [
                "\(savedTotal) saved \(savedTotal == 1 ? "post" : "posts")",
                threads > 0 ? "\(threads) \(threads == 1 ? "thread" : "threads")" : nil,
            ].compactMap { $0 }.joined(separator: " · ")
        }
        return [
            "\(savedTotal) saved",
            counts.finished > 0 ? "\(counts.finished) finished" : nil,
            counts.inbox > 0 ? "\(counts.inbox) new" : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }

    var controls: NextCreatorControls {
        switch kind {
        case .account:
            return NextCreatorControls(
                leading: .search, pill: .profile, pillTitle: "Open on X", pillSymbol: nil, trailing: .more)
        case .channel, .show, .publication:
            let title: String
            let symbol: String
            switch kind {
            case .channel: (title, symbol) = ("Latest video", "play.fill")
            case .show: (title, symbol) = ("Latest episode", "play.fill")
            default: (title, symbol) = ("Read latest", "doc.text")
            }
            return NextCreatorControls(
                leading: canFollow ? .follow(following: isFollowing) : .search, pill: .latest, pillTitle: title,
                pillSymbol: symbol, trailing: .profile)
        }
    }

    /// What arrives where, under the controls.
    func followNote(publication: String? = nil, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        if kind == .account { return "Saved from your X bookmarks. Zine doesn't follow X accounts." }
        let things: String = switch kind {
        case .channel: "videos"
        case .show: "episodes"
        default: "posts"
        }
        if let subscription = record.subscription {
            let since = Self.month(subscription.createdAt, now: now, timeZone: timeZone)
            let lead = since.map { "Following since \($0)." } ?? "Following."
            return "\(lead) New \(things) arrive in your Inbox."
        }
        guard canFollow else { return "Saved to your library. Zine can't follow this creator yet." }
        if let site = followSite {
            return "Not following. Follow to get new posts from \(site) in your Inbox."
        }
        if kind == .publication, let publication, publication.caseInsensitiveCompare(name) != .orderedSame {
            return "Not following. Follow to get new posts from the \(publication) feed in your Inbox."
        }
        return "Not following. Follow to get new \(things) in your Inbox."
    }

    /// "March", or "March 2025" outside this year.
    static func month(_ iso: String?, now: Date = Date(), timeZone: TimeZone = .current) -> String? {
        guard let iso, let date = NextBookmarkText.parseDate(iso, timeZone: timeZone) else { return nil }
        let calendar = NextBookmarkFormatters.calendar(timeZone)
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = sameYear ? "LLLL" : "LLLL yyyy"
        return formatter.string(from: date)
    }

    /// The list's heading.
    var listHeading: String {
        let kinds = Set(record.types.keys.map(NextBookmarkText.kindOf))
        if kinds.count > 1 { return "Saved items" }
        switch kind {
        case .channel: return "Videos"
        case .show: return "Episodes"
        case .publication: return "Articles"
        case .account: return "Posts"
        }
    }

    /// The word for their items in Information: "38 videos".
    var libraryWord: String {
        let one: String, many: String
        switch kind {
        case .channel: (one, many) = ("video", "videos")
        case .show: (one, many) = ("episode", "episodes")
        case .publication: (one, many) = ("article", "articles")
        case .account: (one, many) = ("post", "posts")
        }
        return "\(savedTotal) \(savedTotal == 1 ? one : many)"
    }

    // MARK: Lower sections

    /// Information: Platform, Following since, In your library, Time saved.
    func information(items: [NextItem], now: Date = Date(), timeZone: TimeZone = .current) -> [NextBookmarkFact] {
        var facts: [NextBookmarkFact] = []
        let platform = service ?? record.url.map(NextBookmarkText.hostOf).flatMap { $0.isEmpty ? nil : $0 }
        if let platform { facts.append(NextBookmarkFact(label: "Platform", value: platform)) }
        if let since = record.subscription?.createdAt,
           let day = NextBookmarkText.parseDate(since, timeZone: timeZone) {
            let formatter = NextBookmarkFormatters.day(timeZone, withYear: true)
            facts.append(NextBookmarkFact(label: "Following since", value: formatter.string(from: day)))
        }
        facts.append(NextBookmarkFact(label: "In your library", value: libraryWord))
        if let time = Self.timeSaved(items) {
            facts.append(NextBookmarkFact(label: "Time saved", value: time))
        }
        return facts
    }

    /// The total length of their saves: durations for audio and video, reading time for articles.
    static func timeSaved(_ items: [NextItem]) -> String? {
        var seen = Set<String>()
        var minutes = 0.0
        for item in items where item.status == "saved" && seen.insert(item.id).inserted {
            if let seconds = item.content.durationSeconds, seconds > 0 {
                minutes += seconds / 60
            } else if let read = item.content.readMinutes {
                minutes += Double(read)
            }
        }
        return NextLibraryText.totalTime(minutes: Int(minutes.rounded()))
    }

    /// Topics across their items, commonest first (ties by first appearance), up to `limit`.
    static func topics(_ items: [NextItem], limit: Int = 8) -> [String] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        var shown: [String: String] = [:]
        var seen = Set<String>()
        for item in items where seen.insert(item.id).inserted {
            for topic in item.content.topics ?? [] {
                let trimmed = NextBookmarkText.trim(topic)
                guard !trimmed.isEmpty else { continue }
                let key = trimmed.lowercased()
                if counts[key] == nil {
                    order.append(key)
                    shown[key] = trimmed
                }
                counts[key, default: 0] += 1
            }
        }
        let ranked = order.enumerated().sorted { a, b in
            let ca = counts[a.element]!, cb = counts[b.element]!
            return ca != cb ? ca > cb : a.offset < b.offset
        }
        return ranked.prefix(limit).map { shown[$0.element]! }
    }

    /// Other creators whose items share `topic`, most items on it first, then by their name.
    static func related(topic: String, items: [NextItem], excluding name: String, limit: Int = 12) -> [String] {
        let key = topic.lowercased()
        var counts: [String: Int] = [:]
        var seen = Set<String>()
        for item in items where seen.insert(item.id).inserted {
            guard let creator = item.creatorName, creator != name,
                  (item.content.topics ?? []).contains(where: { $0.lowercased() == key })
            else { continue }
            counts[creator, default: 0] += 1
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit).map(\.key)
    }

    /// The publication their articles come from, when one name is commonest and differs from theirs.
    static func publication(_ items: [NextItem], creator: String) -> String? {
        let names = items.compactMap { NextBookmarkPage.trimmed($0.content.source?.name) }
            .filter { $0.caseInsensitiveCompare(creator) != .orderedSame }
        return NextLibraryDerivation.commonest(names)
    }

    /// The item the loud pill opens: the newest of what is new or saved, else of what is finished.
    static func latest(new: [NextItem], saved: [NextItem], finished: [NextItem]) -> NextItem? {
        func newest(_ list: [NextItem]) -> NextItem? {
            list.max { (date($0) ?? .distantPast) < (date($1) ?? .distantPast) }
        }
        return newest(new + saved) ?? newest(finished)
    }

    /// When an item came out, else when it was saved.
    static func date(_ item: NextItem) -> Date? {
        (item.content.publishedAt ?? item.savedAt).flatMap { NextBookmarkText.parseDate($0) }
    }
}

/// One row of the creator page's list, worked out once per list.
struct NextCreatorRow: Identifiable, Equatable, Sendable {
    var item: NextItem
    var group: NextSiblingGroup.Key
    var kind: NextBookmarkKind
    var title: String
    /// Video, article and post rows' muted line ("18 min · Today", "8 min read · Saved 3 Dec",
    /// "Thread · 12 posts · 4 Dec").
    var meta: String
    /// An episode's date line ("Today", "30 Nov").
    var when: String
    /// An episode's play pill ("58 min", "23 min left").
    var play: String?
    /// An article's or episode's two muted lines.
    var blurb: String?
    var progress: Double?
    /// New in the inbox: the orange dot.
    var isNew: Bool { group == .feed }
    var id: String { item.id }

    init(item: NextItem, group: NextSiblingGroup.Key, now: Date = Date()) {
        self.item = item
        self.group = group
        let content = item.content
        let kind = NextBookmarkText.kindOf(content.type)
        let title = NextLibraryText.title(item)
        self.kind = kind
        self.title = title
        progress = NextLibraryText.progressFraction(item)
        when = NextLibraryText.dayWord(content.publishedAt ?? item.savedAt, now: now) ?? ""
        let blurbText = NextBookmarkPage.blurb(item) ?? NextBookmarkPage.trimmed(content.preview)
        blurb = (kind == .article || kind == .podcast || kind == .book) ? blurbText.flatMap { $0 == title ? nil : $0 } : nil
        play = NextLibraryText.left(item) ?? NextBookmarkText.lengthLabel(content.durationSeconds)
        meta = Self.meta(item, group: group, kind: kind, now: now)
    }

    static func meta(_ item: NextItem, group: NextSiblingGroup.Key, kind: NextBookmarkKind, now: Date = Date()) -> String {
        let content = item.content
        if kind == .post {
            let posts = content.threadPosts ?? 0
            let day = NextBookmarkText.dayLabel(content.publishedAt ?? item.savedAt, now: now)
            return [
                posts > 1 || content.type == "thread" ? "Thread" : "Post",
                posts > 1 ? "\(posts) posts" : nil,
                day,
            ].compactMap { $0 }.joined(separator: " · ")
        }
        let length = NextLibraryText.left(item) ?? NextLibraryText.length(item)
        let when: String?
        switch group {
        case .feed:
            when = NextLibraryText.dayWord(content.publishedAt ?? item.savedAt, now: now)
        case .saved:
            when = NextBookmarkText.dayLabel(item.savedAt, now: now).map { "Saved \($0)" }
        case .finished:
            when = NextBookmarkText.dayLabel(item.progress.completedAt ?? item.savedAt, now: now)
                .map { "Finished \($0)" }
        }
        return [length, when].compactMap { $0 }.joined(separator: " · ")
    }
}

struct NextCreatorRowGroup: Identifiable, Equatable, Sendable {
    var key: NextSiblingGroup.Key
    var rows: [NextCreatorRow]
    var id: NextSiblingGroup.Key { key }

    /// "New", "Saved", "Finished".
    var title: String {
        switch key {
        case .feed: "New"
        case .saved: "Saved"
        case .finished: "Finished"
        }
    }
}

/// The creator page's list, as drawn: New, then Saved, then Finished, empty groups hidden, with
/// the same de-duplication as "More from this creator" on the bookmark page.
struct NextCreatorRows: Equatable, Sendable {
    /// Rows before "Show all N".
    static let shortCount = 8

    var everything: [NextCreatorRowGroup]
    var short: [NextCreatorRowGroup]
    var count: Int
    var shortCount: Int

    init(new: [NextItem], saved: [NextItem], finished: [NextItem], now: Date = Date()) {
        // Inbox items that were saved or archived since do not count as new.
        let feed = new.filter(\.isWaitingInInbox)
        let open = saved.filter { $0.status == "saved" && !$0.archived && $0.progress.completedAt == nil }
        let done = finished.filter { $0.progress.completedAt != nil }
        let all = NextBookmarkSiblings.orderSiblings(
            saved: open, feed: feed, finished: done, currentId: "", newFirst: true)
        var rows: [String: NextCreatorRow] = [:]
        func groups(_ list: [NextSiblingGroup]) -> [NextCreatorRowGroup] {
            list.map { group in
                NextCreatorRowGroup(key: group.key, rows: group.items.map { item in
                    if let known = rows[item.id], known.group == group.key { return known }
                    let row = NextCreatorRow(item: item, group: group.key, now: now)
                    rows[item.id] = row
                    return row
                })
            }
        }
        everything = groups(all)
        count = all.reduce(0) { $0 + $1.items.count }
        var room = Self.shortCount
        var cut: [NextCreatorRowGroup] = []
        for group in everything where room > 0 {
            let taken = Array(group.rows.prefix(room))
            room -= taken.count
            cut.append(NextCreatorRowGroup(key: group.key, rows: taken))
        }
        short = cut
        shortCount = Self.shortCount - room
    }

    var isEmpty: Bool { count == 0 }
}
