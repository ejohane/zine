import CoreGraphics
import Foundation

// The Library page's columns and the small decisions its rails and tiles make, kept pure so they
// can be tested headless (docs/design/creator-library/SPEC.md, "Library page").

/// The page's columns for a width and, on an opened Duo, the fold running top to bottom. Margins
/// follow Home's (`NextHomeLayout.margin`) so the title lines up with the filter pills. Two columns
/// from `NextLibraryMetrics.twoColumns`; with a fold that leaves room either side, the fold falls
/// in the gap between them.
struct NextLibraryColumns: Equatable, Sendable {
    var width: CGFloat
    var fold: ClosedRange<CGFloat>? = nil

    var margin: CGFloat { NextHomeLayout(pageWidth: width).margin }
    var twoColumns: Bool { NextLibraryMetrics(width: width).twoColumns }
    /// The page's content width (full-width sections below the split).
    var content: CGFloat { max(0, width - 2 * margin) }
    var gap: CGFloat { width <= 760 ? 40 : 56 }

    /// The fold's columns, when both sides have room for one.
    private var foldSides: (left: CGFloat, right: CGFloat)? {
        guard twoColumns, let fold else { return nil }
        let left = fold.lowerBound - NextHomeLayout.foldClearance - margin
        let right = width - margin - fold.upperBound - NextHomeLayout.foldClearance
        return left >= NextHomeLayout.foldColumnMin && right >= NextHomeLayout.foldColumnMin ? (left, right) : nil
    }

    /// The left column's width (the only column on a phone).
    var leftWidth: CGFloat {
        guard twoColumns else { return content }
        if let sides = foldSides { return sides.left }
        return max(0, (content - gap) * 0.47)
    }

    /// The space between the columns (across the fold, when there is one).
    var columnGap: CGFloat {
        guard twoColumns else { return 0 }
        if let fold, foldSides != nil { return fold.upperBound - fold.lowerBound + 2 * NextHomeLayout.foldClearance }
        return gap
    }

    var rightWidth: CGFloat {
        guard twoColumns else { return content }
        return max(0, content - leftWidth - columnGap)
    }
}

/// Words and shapes of the Creators rail and list.
enum NextLibraryCreatorText {
    /// Everything of theirs you saved (open, finished or archived): their total less the inbox.
    static func savedCount(_ record: NextCreatorRecord) -> Int {
        max(0, record.counts.total - record.counts.inbox)
    }

    /// "38 saved".
    static func saved(_ record: NextCreatorRecord) -> String { "\(savedCount(record)) saved" }

    /// "See all 96"; "See all" without a count.
    static func seeAll(_ count: Int?) -> String {
        guard let count, count > 0 else { return "See all" }
        return "See all \(count)"
    }

    /// Round avatars for channels and accounts (YouTube, X); rounded squares for show art and
    /// publications. Without a kind, the platform decides; anything else is a rounded square.
    static func isRound(kind: String?, platform: String?) -> Bool {
        switch kind {
        case "channel", "account": return true
        case "show", "publication": return false
        default: return platform == "youtube" || platform == "x"
        }
    }
}

/// A collection's tile: its first members (for the 2x2 mosaic) of the filter's types, and how
/// many there are among those loaded.
struct NextLibraryCollectionTile: Identifiable, Equatable, Sendable {
    var collection: NextCollection
    var items: [NextItem]
    var count: Int
    /// More members exist beyond those read.
    var more: Bool

    var id: String { collection.id }
    var name: String { collection.name }
    /// "12 items", "100+ items".
    var countLabel: String { NextLibraryPage.itemCount(count, more: more) }
    /// The mosaic's pictures: up to four of the members' pictures (posts give their author's).
    var pictures: [String?] { Array(items.prefix(4)).map(NextRowPicture.url) }

    /// The tile for a collection's members as read (`more`: the read stopped at a page), keeping
    /// only the filter's `types` (all when empty).
    static func make(_ collection: NextCollection, members: [NextItem], more: Bool, types: [String]) -> NextLibraryCollectionTile {
        let kept = types.isEmpty ? members : members.filter { types.contains($0.content.type) }
        return NextLibraryCollectionTile(collection: collection, items: kept, count: kept.count, more: more)
    }
}

extension NextLibraryPage {
    /// Rail cards to continue: open saves with a position, in the order given (newest first).
    static let continueCount = 12

    static func continueItems(_ items: [NextItem]) -> [NextItem] {
        var seen = Set<String>()
        return Array(items.filter { NextLibraryShelf.inProgress.keeps($0) && seen.insert($0.id).inserted }
            .prefix(continueCount))
    }

    /// "Recently saved": the first rows after sorting, grouped by day.
    static func recent(
        _ items: [NextItem], sort: NextLibrarySort, now: Date = Date(), timeZone: TimeZone = .current
    ) -> [NextLibraryRowGroup] {
        grouped(Array(sorted(items, by: sort).prefix(recentCount)), now: now, timeZone: timeZone)
    }
}
