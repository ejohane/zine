import SwiftUI

/// Records that the reader opened an item from the new screens (the bookmark page's Open button,
/// "Open original", Continue reading, a chapter, a "More from" row, a creator or Library row).
///
/// Jump Back In and its home screen widget still read the previous app's API, which knows an
/// item by its own bookmark id. So an open is sent there by link (`POST /api/v1/bookmarks/opened-by-url`)
/// with every link the item is known by, as the older bookmark page sent its opens by id.
struct NextOpenRecorder {
    let record: @MainActor (NextItem) -> Void

    @MainActor func callAsFunction(_ item: NextItem) { record(item) }

    /// Signed out, in previews and in screenshot fixtures nothing is recorded.
    static let none = NextOpenRecorder { _ in }

    /// The links to match the item by, most specific first: each link it was saved from (for an
    /// item brought over from the previous app, that app's own link for it), then its canonical
    /// link. Duplicates and blanks are dropped; the server takes at most eight.
    static func urls(for item: NextItem) -> [String] {
        var seen = Set<String>()
        let all = item.occurrences.compactMap(\.inputUrl) + [item.content.url]
        return Array(all
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .prefix(8))
    }
}

extension JumpBackInWidgetItem {
    /// A recently opened item as the home screen widget draws it. Its id is the `/v1` item id
    /// (`itm_...`), which a widget tap opens on the new bookmark page.
    init(next item: NextItem) {
        let type: ContentType = switch item.content.type {
        case "video": .video
        case "podcast", "podcast_episode": .podcast
        case "post", "thread": .post
        case "book": .book
        default: .article
        }
        self.init(
            id: item.id, title: item.content.title ?? item.content.url, creator: item.creatorName ?? "",
            symbol: type.systemImage, artworkURL: item.content.thumbnail.flatMap(URL.init(string:)))
    }

    /// Whether the id is a `/v1` item's rather than a previous-app bookmark's.
    static func isNextItemID(_ id: String) -> Bool { id.hasPrefix("itm_") }
}

private struct NextOpenRecorderKey: EnvironmentKey {
    static let defaultValue = NextOpenRecorder.none
}

extension EnvironmentValues {
    /// Set once by the signed-in app beside `nextAPIClient`.
    var recordNextOpen: NextOpenRecorder {
        get { self[NextOpenRecorderKey.self] }
        set { self[NextOpenRecorderKey.self] = newValue }
    }
}
