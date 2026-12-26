import Foundation

// The People tab on the new API (`apps/api/docs/people.md`): your inner circle (people you
// swapped zines with), the people behind your subscriptions (Following) and everyone else behind
// your saves (Network). People are worked out from the library; the owner can merge, rename,
// hide, and link or unlink shows and social profiles.

/// A social profile a person keeps: found in their show notes, the account itself, or added by you.
struct NextPersonLink: Decodable, Hashable, Sendable {
    var platform: String
    var handle: String
    var url: String
    var source: String

    /// The platform's name as people say it.
    var platformName: String {
        switch platform {
        case "x": "X"
        case "instagram": "Instagram"
        case "threads": "Threads"
        case "linkedin": "LinkedIn"
        case "tiktok": "TikTok"
        case "bluesky": "Bluesky"
        case "mastodon": "Mastodon"
        case "blog": "Blog"
        default: platform.capitalized
        }
    }

    /// "@handle" on platforms that write it that way; a blog by its address.
    var shownHandle: String { platform == "linkedin" || platform == "blog" ? handle : "@" + handle }
}

/// A show, channel, blog or account a person makes, as a list shows it.
struct NextPersonMake: Decodable, Hashable, Sendable {
    var creator: String
    /// `maker` (it is them) or `host` (a show they host).
    var role: String
    var platform: String?
    var kind: String?
    var following: Bool
}

struct NextPersonSummary: Decodable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var imageUrl: String?
    var makes: [NextPersonMake]
    var links: [NextPersonLink]
    var following: Bool
    var total: Int
    var newCount: Int
    var latestAt: String?
    /// How many saves name them; missing from older API builds.
    var mentioned: Int? = nil
    /// Followed everywhere (`NextPeopleFollow.swift`); missing from older API builds.
    var followedEverywhere: Bool? = nil

    /// What they make, by name: "The Long Field · Imani Hart"; someone who makes nothing you
    /// saved, by the saves that name them.
    var makesLine: String {
        if makes.isEmpty { return NextPeopleText.namedLine(mentioned ?? 0) }
        return makes.prefix(2).map(\.creator).joined(separator: " · ") + (makes.count > 2 ? " +\(makes.count - 2)" : "")
    }
}

struct NextCircleMember: Decodable, Hashable, Identifiable, Sendable {
    var memberId: String
    var name: String?
    var joinedAt: String
    var received: Int
    var opened: Int
    var lastAt: String

    var id: String { memberId }
    var shownName: String { name?.isEmpty == false ? name! : "A friend" }
}

/// Something that passed between you and someone in your circle.
struct NextCircleActivity: Decodable, Hashable, Identifiable, Sendable {
    /// `received` (they sent you a zine) or `opened` (they opened one of yours).
    var kind: String
    var memberId: String
    var name: String?
    var zineTitle: String
    /// A zine they sent you: its personal link, to open it again.
    var code: String?
    var at: String

    var id: String { "\(kind)-\(memberId)-\(at)" }
}

struct NextPeopleOverview: Decodable, Sendable {
    struct Circle: Decodable, Sendable {
        var members: [NextCircleMember]
        var activity: [NextCircleActivity]
    }

    struct Section: Decodable, Sendable {
        var total: Int
        var people: [NextPersonSummary]
    }

    /// How far Claude has got with your shows and the people in them.
    struct Status: Decodable, Sendable {
        struct Sources: Decodable, Sendable { var total: Int; var resolved: Int; var failing: Int }
        struct People: Decodable, Sendable {
            var total: Int; var lookedUp: Int; var withSocials: Int; var withPhoto: Int; var failing: Int
        }
        struct Today: Decodable, Sendable { var lookups: Int; var cap: Int }
        struct Pictures: Decodable, Sendable {
            var total: Int; var checked: Int; var found: Int; var failing: Int; var lastError: String?
        }
        var sources: Sources
        var people: People
        var today: Today
        var lastActivityAt: String?
        /// Missing from older API builds.
        var pictures: Pictures?
    }

    var circle: Circle
    var following: Section
    var network: Section
    /// Missing from older API builds.
    var status: Status?
}

struct NextPeoplePage: Decodable, Sendable {
    var people: [NextPersonSummary]
    var nextCursor: String?
    /// Asked about an item: who it is shown as being by. Nil when its own creator line stands, and
    /// from an API from before it.
    var byline: NextByline? = nil
}

/// Who a written save is shown as being by, under its title (docs/people.md, "Under the title"):
/// the person on their own site, the site when they wrote it for someone else's.
struct NextByline: Decodable, Hashable, Sendable {
    /// `person` or `site`.
    var kind: String
    var name: String
    var imageUrl: String?
    /// The person's page; nil for a site.
    var personId: String?
}

/// A person's page: what they make (each with its own creator page), their socials and likely
/// duplicates to merge.
struct NextPersonDetail: Decodable, Sendable {
    struct Make: Decodable, Hashable, Identifiable, Sendable {
        struct Other: Decodable, Hashable, Sendable {
            var id: String
            var name: String
        }

        var creator: String
        var role: String
        var platform: String?
        var kind: String?
        var url: String?
        var imageUrl: String?
        var following: Bool
        var total: Int
        var newCount: Int
        /// Who else makes it with them.
        var with: [Other]

        var id: String { creator }

        /// "Podcast", "YouTube channel", "Blog".
        var kindLine: String {
            let base: String
            switch (platform, kind) {
            case ("youtube", _): base = "YouTube channel"
            case ("x", _): base = "X account"
            case ("spotify", _), (_, "show"): base = "Podcast"
            case ("substack", _): base = "Newsletter"
            case (_, "publication"): base = "Blog"
            default: base = "Creator"
            }
            return following ? base + " · Following" : base
        }
    }

    struct Person: Decodable, Sendable {
        var id: String
        var name: String
        var imageUrl: String?
        var makes: [Make]
        var links: [NextPersonLink]
        var following: Bool
        var total: Int
        var newCount: Int
        var latestAt: String?
        /// How many saves name them, and the newest of those saves' ids. Missing from older API
        /// builds.
        var mentioned: Int? = nil
        var mentionedIn: [String]? = nil
        /// Followed everywhere, and what it brings (`NextPeopleFollow.swift`). Missing from older
        /// API builds.
        var followedEverywhere: Bool? = nil
        var followOptions: NextFollowOptions? = nil
    }

    /// Nil once the person is hidden.
    var person: Person?
    var suggestions: [NextPersonSummary]
}

enum NextPeopleSection: String, Hashable, Sendable {
    case following, network

    var title: String { self == .following ? "Following" : "Network" }
}

extension NextAPIClient {
    /// `GET /v1/people`: the tab's three sections.
    func people() async throws -> NextPeopleOverview {
        try await fetchKeeping(.overview, "/v1/people")
    }

    /// One page of Following or Network.
    func people(section: NextPeopleSection, cursor: String? = nil, limit: Int = 50) async throws -> NextPeoplePage {
        var query = [URLQueryItem(name: "section", value: section.rawValue), URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await get("/v1/people", query: query)
    }

    /// The people who make a show or channel (its hosts).
    func people(making creator: String) async throws -> [NextPersonSummary] {
        let page: NextPeoplePage = try await get("/v1/people", query: [URLQueryItem(name: "creator", value: creator)])
        return page.people
    }

    /// The people who make a creator, and the people of these names (as an item names them), for
    /// the bookmark page's people row. An API without `name` answers the creator's people only.
    /// `item` asks as well who that item is shown as being by (`NextPeoplePage.byline`).
    func people(making creator: String?, named names: [String], item: String? = nil) async throws -> NextPeoplePage {
        var query: [URLQueryItem] = creator.map { [URLQueryItem(name: "creator", value: $0)] } ?? []
        query += names.prefix(40).map { URLQueryItem(name: "name", value: $0) }
        if let item { query.append(URLQueryItem(name: "item", value: item)) }
        guard !query.isEmpty else { return NextPeoplePage(people: []) }
        return try await fetchKeeping(.row(Self.peopleRowKey(creator, names, item)), "/v1/people", query: query)
    }

    func person(id: String) async throws -> NextPersonDetail {
        try await fetchKeeping(.person(id), "/v1/people/" + Self.pathSegment(id))
    }

    func renamePerson(id: String, name: String?) async throws -> NextPersonDetail {
        struct Body: Encodable, Sendable { var name: String? }
        return try await send("PATCH", "/v1/people/" + Self.pathSegment(id), body: Body(name: name))
    }

    func hidePerson(id: String) async throws {
        struct Body: Encodable, Sendable { var hidden: Bool }
        try await change("PATCH", "/v1/people/" + Self.pathSegment(id), body: Body(hidden: true))
    }

    /// Makes `other` part of this person.
    func mergePerson(id: String, with other: String) async throws -> NextPersonDetail {
        struct Body: Encodable, Sendable { var personId: String }
        return try await send("POST", "/v1/people/" + Self.pathSegment(id) + "/merge", body: Body(personId: other))
    }

    /// "Not them": never join or suggest the two again.
    func splitPerson(id: String, from other: String) async throws -> NextPersonDetail {
        struct Body: Encodable, Sendable { var personId: String }
        return try await send("POST", "/v1/people/" + Self.pathSegment(id) + "/split", body: Body(personId: other))
    }

    func changePersonCreator(id: String, creator: String, add: Bool) async throws -> NextPersonDetail {
        struct Body: Encodable, Sendable { var creator: String; var action: String }
        return try await send(
            "POST", "/v1/people/" + Self.pathSegment(id) + "/creators",
            body: Body(creator: creator, action: add ? "add" : "remove"))
    }

    /// "Look again": Claude redoes this person and their shows on the next background run.
    func lookAgain(id: String) async throws -> NextPersonDetail {
        try await send("POST", "/v1/people/" + Self.pathSegment(id) + "/refresh")
    }

    func changePersonLink(id: String, url: String, add: Bool) async throws -> NextPersonDetail {
        struct Body: Encodable, Sendable { var url: String; var action: String }
        return try await send(
            "POST", "/v1/people/" + Self.pathSegment(id) + "/links", body: Body(url: url, action: add ? "add" : "remove"))
    }
}

enum NextPeopleText {
    /// "Checked 312 of 340 shows · Looked up 85 of 290 people (41 of 60 today) · 3 to retry · Last update: Today".
    static func progress(_ status: NextPeopleOverview.Status, now: Date = Date()) -> String {
        var parts = [
            "Checked \(status.sources.resolved) of \(status.sources.total) shows",
            "Looked up \(status.people.lookedUp) of \(status.people.total) people (\(status.today.lookups) of \(status.today.cap) today)",
        ]
        if status.people.lookedUp > 0 {
            parts.append("\(status.people.withSocials) with socials, \(status.people.withPhoto) with a photo")
        }
        if let pictures = status.pictures, pictures.total > 0 {
            parts.append("X pictures for \(pictures.found) of \(pictures.total)")
        }
        let failing = status.sources.failing + status.people.failing + (status.pictures?.failing ?? 0)
        if failing > 0 { parts.append("\(failing) to retry") }
        if let last = status.lastActivityAt { parts.append("Last update: " + ago(last, now: now)) }
        return parts.joined(separator: " · ")
    }

    /// "2 days ago", "Last week", for circle activity.
    static func ago(_ iso: String, now: Date = Date()) -> String {
        guard let date = NextPeopleText.date(iso) else { return "" }
        let days = Int(now.timeIntervalSince(date) / 86_400)
        switch days {
        case ..<1: return "Today"
        case 1: return "Yesterday"
        case 2..<7: return "\(days) days ago"
        case 7..<14: return "Last week"
        default:
            let formatter = DateFormatter()
            formatter.setLocalizedDateFormatFromTemplate("d MMM")
            return formatter.string(from: date)
        }
    }

    static func date(_ iso: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }

    /// What a circle member's tile says under their name.
    static func memberLine(_ member: NextCircleMember) -> String {
        if member.received > 0 { return member.received == 1 ? "1 zine to you" : "\(member.received) zines to you" }
        if member.opened > 0 { return member.opened == 1 ? "Opened yours" : "Opened \(member.opened)" }
        return "In your circle"
    }

    /// The circle's activity line, as words before and after the zine's title.
    static func activity(_ row: NextCircleActivity) -> (who: String, verb: String, after: String) {
        let who = row.name?.isEmpty == false ? row.name! : "A friend"
        return row.kind == "received" ? (who, "sent you", "") : (who, "opened", "")
    }

    /// "Named on 3 saves".
    static func namedLine(_ count: Int) -> String {
        count == 1 ? "Named on 1 save" : "Named on \(count) saves"
    }

    /// One letter for a monogram.
    static func initial(_ name: String) -> String {
        name.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "•"
    }
}

// MARK: Lately

/// Where someone in your People tab turned up lately (`GET /v1/people/lately`): a guest spot
/// (`appeared`), their own new thing (`made`) or a summary that names them (`mentioned`), from
/// your own Inbox and saves or public shows anyone follows. `itemId` is your copy, when you have one.
struct NextLatelyEntry: Decodable, Hashable, Identifiable, Sendable {
    struct Person: Decodable, Hashable, Sendable {
        var id: String
        var name: String
        var imageUrl: String?
        var following: Bool
    }

    var id: String
    var kind: String
    var at: String
    var person: Person
    var title: String?
    var creator: String?
    var platform: String?
    var contentType: String?
    var url: String
    var imageUrl: String?
    var durationSeconds: Double?
    var itemId: String?
    /// `saved`, `inbox`, or nil when it is not yours.
    var status: String?
    /// Clips of the same guest spot, other mentions on the same show or more of their own.
    var more: Int
    /// A line they said in it, from your own transcript of a guest spot.
    var quote: String?
    /// Everyone on this thing, `person` first, each with how they turned up (one card per thing).
    var people: [Member]?
    /// Found for you by searching for someone you follow everywhere; missing from older servers.
    var found: Bool? = nil

    struct Member: Decodable, Hashable, Sendable {
        var id: String
        var name: String
        var imageUrl: String?
        var following: Bool
        var kind: String
    }

    /// Everyone on it; an older server sends only `person`.
    var everyone: [Member] {
        if let people, !people.isEmpty { return people }
        return [Member(id: person.id, name: person.name, imageUrl: person.imageUrl, following: person.following, kind: kind)]
    }

    /// The people who turned up the way `person` did: they share the headline.
    var alike: [Member] { everyone.filter { $0.kind == kind } }
    /// The rest, who turned up another way ("also …").
    var others: [Member] { everyone.filter { $0.kind != kind } }
}

struct NextLatelyPage: Decodable, Sendable {
    var entries: [NextLatelyEntry]
    var nextCursor: String?
    /// People making the rounds (`NextPeopleRounds.swift`), first page only; nil from older servers.
    var rounds: [NextLatelyRound]?
}

/// A Home pick: a guest spot, someone several shows talked about (`talked`, with `shows`), or one
/// of their own new things.
struct NextLatelyPick: Decodable, Hashable, Identifiable, Sendable {
    var kind: String
    var shows: [String]
    var entry: NextLatelyEntry
    /// Someone making the rounds: one pick for all their shows (nil from older servers).
    var rounds: NextLatelyPickRounds?

    var id: String { entry.id }
}

struct NextLatelyPicks: Decodable, Sendable {
    var picks: [NextLatelyPick]
}

/// The Lately filter chips.
enum NextLatelyFilter: String, CaseIterable, Hashable, Sendable {
    case all, appeared, made, mentioned, rounds

    var title: String {
        switch self {
        case .all: "All"
        case .appeared: "Appeared"
        case .made: "Made"
        case .mentioned: "In the news"
        case .rounds: "Rounds"
        }
    }
}

extension NextAPIClient {
    /// `GET /v1/people/lately`: newest first, optionally one kind or one person.
    func peopleLately(
        filter: NextLatelyFilter = .all, person: String? = nil, cursor: String? = nil, limit: Int = 50,
        foldsRounds: Bool = true
    ) async throws -> NextLatelyPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if filter != .all { query.append(URLQueryItem(name: "kind", value: filter.rawValue)) }
        if let person { query.append(URLQueryItem(name: "person", value: person)) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        // Where the rounds cards show, their guest spots leave the timeline.
        if foldsRounds { query.append(URLQueryItem(name: "rounds", value: "1")) }
        return try await get("/v1/people/lately", query: query)
    }

    /// The People tab's own Lately rows, unfiltered, kept for its next first frame.
    func peopleLatelyFirst(limit: Int) async throws -> NextLatelyPage {
        try await fetchKeeping(.lately, "/v1/people/lately", query: [
            URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "rounds", value: "1"),
        ])
    }

    /// `GET /v1/people/lately/picks`: at most three for Home.
    func peopleLatelyPicks() async throws -> [NextLatelyPick] {
        let answer: NextLatelyPicks = try await get("/v1/people/lately/picks")
        return answer.picks
    }
}

extension NextPeopleText {
    /// What happened, after their names: "was on" ("were on" for two or more), "posted on",
    /// "came up on".
    static func latelyVerb(_ entry: NextLatelyEntry) -> String {
        switch entry.kind {
        case "appeared": entry.alike.count > 1 ? "were on" : "was on"
        case "made": "posted on"
        // Their own post or writing (`people-posts.ts`): "posted on Bluesky", "wrote on their blog".
        case "posted": entry.platform == "blog" ? "wrote on" : "posted on"
        default: "came up on"
        }
    }

    /// Where it happened, after the verb: the show, or for their own posts the platform.
    static func latelyPlace(_ entry: NextLatelyEntry) -> String {
        guard entry.kind == "posted" else { return entry.creator ?? "a show" }
        switch entry.platform {
        case "blog": return "their blog"
        case "bluesky": return "Bluesky"
        case "mastodon": return "Mastodon"
        default: return entry.creator ?? "their site"
        }
    }

    /// "Robert Krulwich", "Robert Krulwich and Mark Rober", "Robert Krulwich, Mark Rober and 2 more".
    static func latelyNames(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        case 2: "\(names[0]) and \(names[1])"
        case 3: "\(names[0]), \(names[1]) and \(names[2])"
        default: "\(names[0]), \(names[1]) and \(names.count - 2) more"
        }
    }

    /// The quote, in curly quotes, when there is one.
    static func latelyQuote(_ entry: NextLatelyEntry) -> String? {
        guard let quote = entry.quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty else { return nil }
        return "\u{201C}\(quote)\u{201D}"
    }

    /// The people who turned up another way on the same thing: "also Bo Martin".
    static func latelyAlso(_ entry: NextLatelyEntry) -> String? {
        let others = entry.others.map(\.name)
        return others.isEmpty ? nil : "also " + latelyNames(others)
    }

    /// "YouTube · 1 h 14 m · in your Inbox · + 3 clips".
    static func latelyMeta(_ entry: NextLatelyEntry) -> String {
        var parts: [String] = []
        if let platform = platformName(entry.platform, type: entry.contentType) { parts.append(platform) }
        if let seconds = entry.durationSeconds, seconds >= 60 { parts.append(duration(seconds)) }
        switch entry.status {
        case "saved": parts.append("in your library")
        case "inbox": parts.append("in your Inbox")
        default: break
        }
        if entry.more > 0 {
            let noun = entry.kind == "appeared" ? (entry.more == 1 ? "clip" : "clips") : "more"
            parts.append("+ \(entry.more) \(noun)")
        }
        return parts.joined(separator: " · ")
    }

    static func platformName(_ platform: String?, type: String?) -> String? {
        switch (platform, type) {
        case ("youtube", _): "YouTube"
        case ("spotify", _), (_, "podcast_episode"): "Podcast"
        case ("x", _): "X"
        case ("bluesky", _): "Bluesky"
        case ("mastodon", _): "Mastodon"
        case ("blog", _): "Blog"
        case ("substack", _), (_, "article"): "Article"
        case (_, "video"): "Video"
        default: nil
        }
    }

    /// "1 h 14 m", "58 m".
    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) m" : "\(minutes) m"
    }

    /// The day heading over a Lately row: "Today", "Yesterday", "Tuesday", "Dec 3".
    static func latelyDay(_ iso: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date = date(iso) else { return "Earlier" }
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 99
        formatter.setLocalizedDateFormatFromTemplate(days < 7 ? "EEEE" : "MMM d")
        return formatter.string(from: date)
    }

    /// Entries under their day headings; within a day, guest spots lead, then the rest newest first.
    static func latelyDays(_ entries: [NextLatelyEntry], now: Date = Date(), calendar: Calendar = .current)
        -> [(day: String, entries: [NextLatelyEntry])]
    {
        var days: [(day: String, entries: [NextLatelyEntry])] = []
        for entry in entries {
            let day = latelyDay(entry.at, now: now, calendar: calendar)
            if days.last?.day == day { days[days.count - 1].entries.append(entry) } else { days.append((day, [entry])) }
        }
        return days.map { day in
            let guests = day.entries.filter { $0.kind == "appeared" }
            return (day.day, guests + day.entries.filter { $0.kind != "appeared" })
        }
    }

    /// A Home pick's line under the person's name.
    static func pickLine(_ pick: NextLatelyPick) -> String {
        if let rounds = pick.rounds { return "Making the rounds: \(rounds.showCount) shows" }
        switch pick.kind {
        case "talked":
            let shows = pick.shows.prefix(3)
            let list = shows.count <= 1 ? shows.joined() : shows.dropLast().joined(separator: ", ") + " and " + shows.last!
            return "Came up on \(list)"
        case "made": return "New on \(pick.entry.creator ?? "their show")"
        default: return "On \(pick.entry.creator ?? "a show")"
        }
    }
}
