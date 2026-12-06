import Foundation

/// Where the bookmark page's two preview switches are kept (`UserDefaults`/`@AppStorage`).
enum NextBookmarkPreference {
    /// Open saves on the new bookmark page (backed by `/v1`) instead of the previous detail view.
    static let key = "zine.nextBookmark.enabled"
    /// Colour the bookmark page from its artwork. On unless turned off (Erik, 6 Dec 2026: the page
    /// takes its colour from its artwork, as Apple Music and Podcasts do).
    static let pageColourKey = "zine.nextBookmark.pageColour"
    static let pageColourDefault = true

    /// The page colour only counts while the page itself is on.
    static func usesPageColour(pageEnabled: Bool, colourEnabled: Bool) -> Bool {
        pageEnabled && colourEnabled
    }
}
