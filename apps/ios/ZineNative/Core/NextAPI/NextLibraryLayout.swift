import CoreGraphics
import Foundation

// The Library page's columns and the small decisions its rails and tiles make, kept pure so they
// can be tested headless.

/// The Library page's columns for its width and, on an opened Duo, the fold running top to bottom:
/// one list on a phone or the closed Duo; two side by side when there is room, read across, with a
/// fold in the gap between them.
struct NextLibraryGrid: Equatable, Sendable {
    var width: CGFloat
    var fold: ClosedRange<CGFloat>? = nil

    private var layout: NextHomeLayout { NextHomeLayout(pageWidth: width, fold: fold) }
    var margin: CGFloat { layout.margin }
    var content: CGFloat { layout.content }
    var twoColumns: Bool { layout.foldColumns != nil || content >= 640 }

    /// The lists' widths, and the gap between them.
    var columns: [CGFloat] {
        guard twoColumns else { return [content] }
        if let fold = layout.foldColumns { return [fold.left, fold.right] }
        let half = ((content - 32) / 2).rounded(.down)
        return [half, half]
    }

    /// A row's picture, 16:9 whatever it holds: a little larger on an opened Duo.
    var picture: CGSize { twoColumns ? CGSize(width: 140, height: 79) : CGSize(width: 128, height: 72) }

    var gap: CGFloat { twoColumns ? content - columns.reduce(0, +) : 0 }

    /// Collections (and zines) as tiles: four, three or two across.
    var tileColumns: Int { content >= 640 ? 4 : content >= 500 ? 3 : 2 }
    var tileGap: CGFloat { content >= 640 ? 16 : 14 }
    var tileWidth: CGFloat {
        let columns = CGFloat(tileColumns)
        return max(0, ((content - tileGap * (columns - 1)) / columns).rounded(.down))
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
