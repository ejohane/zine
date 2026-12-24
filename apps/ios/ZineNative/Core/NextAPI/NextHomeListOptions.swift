import Foundation

/// How one of Home's format pages (Videos, Podcasts, Articles, Posts, Books) lists its saves, from the
/// filter button under Settings (Erik, 10 Dec 2026: "filter and sort for a specific category and
/// show archived or completed ones as well"). Each format page keeps its own; "All" has none, as
/// its page is the edition. The default is the page as it always was: open saves, newest first.
struct NextHomeListOptions: Hashable, Sendable {
    enum Sort: String, CaseIterable, Hashable, Sendable {
        case newest, oldest

        var title: String {
            switch self {
            case .newest: "Newest first"
            case .oldest: "Oldest first"
            }
        }

        /// `GET /v1/items?order=`.
        var order: String { rawValue }
    }

    var sort = Sort.newest
    /// Finished saves too.
    var showsFinished = false
    /// Archived saves too.
    var showsArchived = false

    static let standard = NextHomeListOptions()

    var isStandard: Bool { self == .standard }

    /// `GET /v1/items` with these options for a format's saves: `archived` and `completed` are
    /// left out when those are shown, so the API lists both kinds; `order` only when not newest.
    func queryItems(types: [String], limit: Int, cursor: String?) -> [URLQueryItem] {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if !showsArchived { query.append(URLQueryItem(name: "archived", value: "false")) }
        if !showsFinished { query.append(URLQueryItem(name: "completed", value: "false")) }
        if !types.isEmpty { query.append(URLQueryItem(name: "type", value: types.joined(separator: ","))) }
        if sort != .newest { query.append(URLQueryItem(name: "order", value: sort.order)) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return query
    }

    /// Whether a save belongs on a page with these options.
    func keeps(_ item: NextItem) -> Bool {
        item.status == "saved" && (showsArchived || !item.archived)
            && (showsFinished || item.progress.completedAt == nil)
    }

    /// Whether an item that changed on the bookmark page still belongs: with finished or archived
    /// shown, an item that was finished or archived stays where it is.
    func keeps(_ change: NextItemChange) -> Bool {
        change.isOpenSave || (change.isSaved && (showsFinished || showsArchived)
            && (showsArchived || !change.isArchived) && (showsFinished || !change.isFinished))
    }

    /// The button's one-line summary, for VoiceOver: "Oldest first, finished and archived shown".
    var summary: String {
        var shown: [String] = []
        if showsFinished { shown.append("finished") }
        if showsArchived { shown.append("archived") }
        return shown.isEmpty ? sort.title : "\(sort.title), \(shown.joined(separator: " and ")) shown"
    }

    /// The empty page's words.
    var emptyMessage: String {
        isStandard ? "Nothing saved here yet." : "Nothing here with these filters."
    }
}
