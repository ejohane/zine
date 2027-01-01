import Foundation

// The Library page's words and decisions: what narrows and orders its one list, its headings, and
// a row's lines.

/// Which saves the Library lists. `all` is everything still kept, finished or not; what was put
/// away (the bookmark turned off) is only under `archived`.
enum NextLibraryStatus: String, CaseIterable, Hashable, Sendable {
    case all, unfinished, inProgress, finished, archived

    var title: String {
        switch self {
        case .all: "Everything"
        case .unfinished: "Unfinished"
        case .inProgress: "In progress"
        case .finished: "Finished"
        case .archived: "Archived"
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.stack"
        case .unfinished: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .finished: "checkmark.circle"
        case .archived: "archivebox"
        }
    }

    var archived: Bool { self == .archived }

    var completed: Bool? {
        switch self {
        case .all, .archived: nil
        case .unfinished, .inProgress: false
        case .finished: true
        }
    }

    var started: Bool? { self == .inProgress ? true : nil }

    func keeps(_ item: NextItem) -> Bool {
        item.status == "saved" && item.archived == archived
            && (completed.map { $0 == (item.progress.completedAt != nil) } ?? true)
            && (started.map { $0 == item.progress.isStarted } ?? true)
    }
}

/// How the Library orders its list: a field, either way round.
struct NextLibrarySort: Hashable, Sendable {
    /// `GET /v1/items?sort=`.
    enum Field: String, CaseIterable, Hashable, Sendable {
        case saved, opened, published, finished, title, creator, length

        var title: String {
            switch self {
            case .saved: "Date saved"
            case .opened: "Last opened"
            case .published: "Date published"
            case .finished: "Date finished"
            case .title: "Title"
            case .creator: "Creator"
            case .length: "Length"
            }
        }

        /// The way round it starts: newest first, A to Z, shortest first.
        var startsAscending: Bool {
            switch self {
            case .saved, .opened, .published, .finished: false
            case .title, .creator, .length: true
            }
        }
    }

    var field: Field
    var ascending: Bool

    init(_ field: Field, ascending: Bool? = nil) {
        self.field = field
        self.ascending = ascending ?? field.startsAscending
    }

    static let standard = NextLibrarySort(.saved)

    /// "Newest first", "Z to A".
    static func direction(_ field: Field, ascending: Bool) -> String {
        switch field {
        case .saved, .published, .finished: ascending ? "Oldest first" : "Newest first"
        case .opened: ascending ? "Longest ago first" : "Most recent first"
        case .title, .creator: ascending ? "A to Z" : "Z to A"
        case .length: ascending ? "Shortest first" : "Longest first"
        }
    }

    /// The button's words: the direction says it for when things were saved.
    var label: String {
        field == .saved ? Self.direction(field, ascending: ascending) : field.title
    }

    /// The button's word beside the filters: "Newest", "Oldest", "Published".
    var word: String {
        switch field {
        case .saved: ascending ? "Oldest" : "Newest"
        case .opened: "Opened"
        case .published: "Published"
        case .finished: "Finished"
        case .title, .creator, .length: field.title
        }
    }

    var summary: String { "\(field.title), \(Self.direction(field, ascending: ascending).lowercased())" }

    /// `GET /v1/items?order=`.
    var order: String { ascending ? "oldest" : "newest" }

    /// As it is remembered between launches: "title.ascending".
    var stored: String { "\(field.rawValue).\(ascending ? "ascending" : "descending")" }

    init(stored: String) {
        let parts = stored.split(separator: ".")
        guard parts.count == 2, let field = Field(rawValue: String(parts[0])) else {
            self = .standard
            return
        }
        self.init(field, ascending: parts[1] == "ascending")
    }
}

/// What the Library shows: the words searched for, what narrows the list, and its order.
struct NextLibraryRequest: Hashable, Sendable {
    var text = ""
    var type = NextContentFilter.all
    var status = NextLibraryStatus.all
    var creator: String?
    var tag: String?
    var sort = NextLibrarySort.standard

    var isSearch: Bool { !text.isEmpty }
    /// Whether a status's count is of the whole library, as the status menu shows it.
    var countsEverything: Bool { type == .all && creator == nil && tag == nil && !isSearch }
    /// The filter line's own choices, which a search keeps in view.
    var isPicked: Bool { status != .all || creator != nil || tag != nil }
    var isNarrowed: Bool { type != .all || status != .all || creator != nil || tag != nil }

    /// The same words and order over everything.
    var widened: NextLibraryRequest { NextLibraryRequest(text: text, sort: sort) }

    func query(limit: Int, cursor: String? = nil) -> NextItemQuery {
        var query = NextItemQuery(
            archived: status.archived, completed: status.completed, types: type.types, tag: tag, creator: creator,
            limit: limit, cursor: cursor)
        query.started = status.started
        query.sort = sort
        query.countsAll = cursor == nil
        return query
    }

    var searchFilters: NextSearchFilters {
        NextSearchFilters(
            archived: status.archived, types: type.types.isEmpty ? nil : type.types, tags: tag.map { [$0] },
            creator: creator, completed: status.completed, started: status.started)
    }

    /// Whether an item that changed still belongs. Tags are not on the item, so they are taken as kept.
    func keeps(_ item: NextItem) -> Bool {
        status.keeps(item) && (type.types.isEmpty || type.types.contains(item.content.type))
            && (creator == nil || item.creatorName == creator)
    }

    /// The line over the list: "1,616 saves", "1 save".
    static func count(_ total: Int, locale: Locale = .current) -> String {
        "\(total.formatted(.number.locale(locale))) \(total == 1 ? "save" : "saves")"
    }

    /// What an empty list says.
    var emptyMessage: String {
        if isSearch { return isNarrowed ? "Nothing here says “\(text)” with these filters." : "None of your saves say “\(text)”." }
        return isNarrowed ? "Nothing here with these filters." : "Nothing saved yet. Saves land here."
    }
}

/// One row of a Library list, worked out once per list.
struct NextLibraryRow: Identifiable, Equatable, Sendable {
    var item: NextItem
    var title: String
    var creator: String?
    var meta: String
    /// Under a Library row's title: who made it, then its length or what is left.
    var lineName: String?
    var lineDetail: String?
    /// The detail says how far along it is, which is set in the accent colour.
    var isUnderWay: Bool
    /// Whether the detail leads with a check.
    var isFinished: Bool
    /// The creator's own picture, beside their name.
    var face: String?
    /// What a save without a picture says under its title.
    var words: String?
    var shape: NextThumbnailShape
    var picture: String?
    var progress: Double?
    var id: String { item.id }
    var line: String { [lineName, lineDetail].compactMap { $0 }.joined(separator: " · ") }

    init(item: NextItem) {
        self.item = item
        title = NextLibraryText.title(item)
        creator = NextLibraryText.creatorLine(item)
        meta = NextLibraryText.libraryMeta(item)
        (lineName, lineDetail) = NextLibraryText.denseLine(item)
        isUnderWay = NextLibraryText.isUnderWay(item)
        isFinished = item.progress.completedAt != nil
        face = item.content.creatorImageUrl
        words = NextBookmarkPage.trimmed(item.content.summary) ?? NextBookmarkPage.trimmed(item.content.description)
        shape = NextThumbnailShape.of(item.content.type)
        picture = NextRowPicture.url(item)
        progress = NextLibraryText.progressFraction(item)
    }
}

/// Rows under one heading; no heading when the order is not by a date the row carries.
struct NextLibrarySection: Identifiable, Equatable, Sendable {
    var title: String?
    var rows: [NextLibraryRow]
    var id: String { rows.first?.id ?? "" }
}

enum NextLibraryPage {
    /// Rows in the order they came, a new section wherever the heading changes.
    static func sections(
        _ rows: [NextLibraryRow], by field: NextLibrarySort.Field, now: Date = Date(), timeZone: TimeZone = .current
    ) -> [NextLibrarySection] {
        let date: (NextItem) -> String?
        switch field {
        case .saved: date = { $0.savedAt }
        case .published: date = { $0.content.publishedAt }
        case .finished: date = { $0.progress.completedAt }
        case .opened, .title, .creator, .length:
            return rows.isEmpty ? [] : [NextLibrarySection(title: nil, rows: rows)]
        }
        var sections: [NextLibrarySection] = []
        for row in rows {
            let title = heading(date(row.item), now: now, timeZone: timeZone)
                ?? (field == .finished ? "Not finished" : "No date")
            if sections.last?.title == title {
                sections[sections.count - 1].rows.append(row)
            } else {
                sections.append(NextLibrarySection(title: title, rows: [row]))
            }
        }
        return sections
    }

    /// "Today", "Yesterday", "This week" (the last seven days), then the month: "November", with
    /// its year outside this one.
    static func heading(_ iso: String?, now: Date = Date(), timeZone: TimeZone = .current) -> String? {
        guard let iso, let date = NextBookmarkText.parseDate(iso, timeZone: timeZone) else { return nil }
        let calendar = NextBookmarkFormatters.calendar(timeZone)
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "Today"
        case 1: return "Yesterday"
        case 2..<7: return "This week"
        default:
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            return NextBookmarkFormatters.plain(sameYear ? "LLLL" : "LLLL yyyy", timeZone).string(from: date)
        }
    }

    /// "12 items".
    static func itemCount(_ count: Int, more: Bool = false) -> String {
        "\(count)\(more ? "+" : "") \(count == 1 && !more ? "item" : "items")"
    }
}

/// Columns by page width, as the bookmark page: two from about 588 points (the opened Duo),
/// one on a phone or the closed Duo.
struct NextLibraryMetrics: Equatable, Sendable {
    var width: CGFloat

    var twoColumns: Bool { width >= 588 }
    var leading: CGFloat { twoColumns ? 24 : 20 }
    var trailing: CGFloat { twoColumns ? (width <= 760 ? 24 : 48) : 20 }
    var columnGap: CGFloat { width <= 760 ? 40 : 56 }

    /// One column's width.
    var columnWidth: CGFloat {
        let inner = max(0, width - leading - trailing)
        return twoColumns ? max(0, (inner - columnGap) / 2) : inner
    }

    /// A Library row's picture: 16:9 for video and articles, square for shows, a tile for posts.
    func thumbnail(_ shape: NextThumbnailShape) -> CGSize {
        let height: CGFloat = twoColumns ? 66 : 64
        let wide = (height * 16 / 9).rounded()
        switch shape {
        case .wide, .avatarTile: return CGSize(width: wide, height: height)
        case .square: return CGSize(width: height, height: height)
        case .cover: return CGSize(width: (height * 2 / 3).rounded(), height: height)
        }
    }
}

