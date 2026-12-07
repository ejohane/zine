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
