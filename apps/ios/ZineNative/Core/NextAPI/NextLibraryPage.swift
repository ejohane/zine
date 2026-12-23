import Foundation

// The Library page's words and decisions (docs/design/creator-library/SPEC.md, "Library page"):
// shelves, date groups, sort, row lines and the layout's columns.

/// A shelf: a list that opens in full.
enum NextLibraryShelf: String, CaseIterable, Hashable, Sendable {
    case inProgress, saved, finished, archived, creators, tags

    var title: String {
        switch self {
        case .inProgress: "In progress"
        case .saved: "Saved"
        case .finished: "Finished"
        case .archived: "Archived"
        case .creators: "Creators"
        case .tags: "Tags"
        }
    }

    /// The accent-tinted glyph.
    var symbol: String {
        switch self {
        case .inProgress: "clock"
        case .saved: "bookmark.fill"
        case .finished: "checkmark.circle"
        case .archived: "archivebox"
        case .creators: "person.2"
        case .tags: "tag"
        }
    }

    func count(_ counts: NextLibraryCounts) -> Int {
        switch self {
        case .inProgress: counts.inProgress
        case .saved: counts.saved
        case .finished: counts.finished
        case .archived: counts.archived
        case .creators: counts.creators
        case .tags: counts.tags
        }
    }

    /// The `GET /v1/items` query behind an item shelf; nil for creators and tags.
    func query(types: [String]) -> NextItemQuery? {
        switch self {
        case .inProgress, .saved: NextItemQuery(archived: false, completed: false, types: types)
        case .finished: NextItemQuery(completed: true, types: types)
        case .archived: NextItemQuery(archived: true, types: types)
        case .creators, .tags: nil
        }
    }

    /// In progress has no filter of its own: open saves with a position.
    func keeps(_ item: NextItem) -> Bool {
        switch self {
        case .inProgress: item.isOpenSave && (item.progress.position ?? 0) > 0
        case .saved: item.isOpenSave
        case .finished: item.progress.completedAt != nil
        case .archived: item.archived
        case .creators, .tags: false
        }
    }

    /// "214", or "100+" for a count worked out from one full page.
    static func countLabel(_ count: Int, exact: Bool) -> String {
        exact || count < NextAPIClient.maxPageSize ? "\(count)" : "\(count)+"
    }
}

/// Newest or oldest first.
enum NextLibrarySort: String, CaseIterable, Hashable, Sendable {
    case newest, oldest

    var title: String {
        switch self {
        case .newest: "Newest"
        case .oldest: "Oldest"
        }
    }
}

/// A date group of "Recently saved".
enum NextLibraryDateGroup: String, CaseIterable, Hashable, Sendable {
    case today, yesterday, thisWeek, earlier

    var title: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .thisWeek: "This week"
        case .earlier: "Earlier"
        }
    }

    /// Which group a save from `iso` falls in, by calendar day: within the last seven days is
    /// "This week".
    static func of(_ iso: String?, now: Date = Date(), timeZone: TimeZone = .current) -> NextLibraryDateGroup {
        guard let iso, let date = NextBookmarkText.parseDate(iso, timeZone: timeZone) else { return .earlier }
        let calendar = NextBookmarkFormatters.calendar(timeZone)
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return .today
        case 1: return .yesterday
        case 2..<7: return .thisWeek
        default: return .earlier
        }
    }
}

/// One row of a Library list, worked out once per list.
struct NextLibraryRow: Identifiable, Equatable, Sendable {
    var item: NextItem
    var title: String
    var creator: String?
    var meta: String
    var shape: NextThumbnailShape
    var picture: String?
    var progress: Double?
    var id: String { item.id }

    init(item: NextItem) {
        self.item = item
        title = NextLibraryText.title(item)
        creator = NextLibraryText.creatorLine(item)
        meta = NextLibraryText.libraryMeta(item)
        shape = NextThumbnailShape.of(item.content.type)
        picture = NextRowPicture.url(item)
        progress = NextLibraryText.progressFraction(item)
    }
}

struct NextLibraryRowGroup: Identifiable, Equatable, Sendable {
    var group: NextLibraryDateGroup
    var rows: [NextLibraryRow]
    var id: NextLibraryDateGroup { group }
    var title: String { group.title }
}

enum NextLibraryPage {
    /// Rows of "Recently saved" before "Show all".
    static let recentCount = 8
    /// Creators in the rail before "See all".
    static let railCount = 12
    /// Tags shown before the "All N" chip.
    static let tagCount = 10
    /// Collections in the 2x2 grid.
    static let collectionCount = 4

    /// Items in the asked order, by when they were saved (an item without a time goes last).
    static func sorted(_ items: [NextItem], by sort: NextLibrarySort) -> [NextItem] {
        let keyed = items.enumerated().map { (offset: $0.offset, item: $0.element, date: NextLibraryDerivation.time($0.element)) }
        return keyed.sorted { a, b in
            switch (a.date, b.date) {
            case let (x?, y?) where x != y: return sort == .newest ? x > y : x < y
            case (nil, _?): return false
            case (_?, nil): return true
            default: return a.offset < b.offset
            }
        }.map(\.item)
    }

    /// Rows in date groups, in the order the items come (already sorted), empty groups left out.
    /// Newest first runs Today to Earlier; oldest first the other way.
    static func grouped(_ items: [NextItem], now: Date = Date(), timeZone: TimeZone = .current) -> [NextLibraryRowGroup] {
        var groups: [NextLibraryRowGroup] = []
        var seen = Set<String>()
        for item in items where seen.insert(item.id).inserted {
            let group = NextLibraryDateGroup.of(item.savedAt, now: now, timeZone: timeZone)
            if groups.last?.group == group {
                groups[groups.count - 1].rows.append(NextLibraryRow(item: item))
            } else if let index = groups.firstIndex(where: { $0.group == group }) {
                groups[index].rows.append(NextLibraryRow(item: item))
            } else {
                groups.append(NextLibraryRowGroup(group: group, rows: [NextLibraryRow(item: item)]))
            }
        }
        return groups
    }

    /// "12 items".
    static func itemCount(_ count: Int, more: Bool = false) -> String {
        "\(count)\(more ? "+" : "") \(count == 1 && !more ? "item" : "items")"
    }

    /// "Show all 214".
    static func showAll(_ count: Int) -> String { "Show all \(count)" }

    /// The filter's content types for `GET /v1/library` and lists.
    static func types(_ filter: NextContentFilter) -> [String] { filter.types }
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

