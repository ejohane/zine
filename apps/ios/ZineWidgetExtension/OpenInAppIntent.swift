import AppIntents

/// A tap on an item that lives in another app: opens it there without showing Zine.
///
/// iOS only opens https links this way, handing each to the app that claims it (YouTube, Spotify,
/// Substack), else the browser. A custom scheme such as Kindle's is refused, so those taps are
/// `Link`s that pass through Zine (`JumpBackInWidgetLink.opensLink`).
///
/// This runs in the widget extension, which has no sign-in: the open waits in `WidgetOpenOutbox`
/// and Zine sends it, with its time, when it next runs.
struct OpenInAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Open bookmark"
    static let isDiscoverable = false

    @Parameter(title: "Bookmark") var bookmarkID: String
    @Parameter(title: "Link") var url: URL

    init() {}

    init(bookmarkID: String, url: URL) {
        self.bookmarkID = bookmarkID
        self.url = url
    }

    func perform() async throws -> some IntentResult & OpensIntent {
        let storage = JumpBackInWidgetStorage()
        if var snapshot = storage.load(), snapshot.items.contains(where: { $0.id == bookmarkID }) {
            WidgetOpenOutbox().add(WidgetOpen(scope: snapshot.scope, bookmarkID: bookmarkID, link: url))
            // The widget lists what was opened last first; it draws again once this returns.
            snapshot.promote(bookmarkID)
            try? storage.save(snapshot)
        }
        return .result(opensIntent: OpenURLIntent(url))
    }
}
