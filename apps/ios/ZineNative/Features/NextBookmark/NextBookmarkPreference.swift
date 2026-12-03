import Foundation

/// Where the bookmark page's two preview switches are kept (`UserDefaults`/`@AppStorage`).
enum NextBookmarkPreference {
    /// Open saves on the new bookmark page (backed by `/v1`) instead of the previous detail view.
    static let key = "zine.nextBookmark.enabled"
    /// Colour the bookmark page from the creator's avatar. Off unless turned on, as on the web.
    static let pageColourKey = "zine.nextBookmark.pageColour"

    /// The page colour only counts while the page itself is on.
    static func usesPageColour(pageEnabled: Bool, colourEnabled: Bool) -> Bool {
        pageEnabled && colourEnabled
    }
}
