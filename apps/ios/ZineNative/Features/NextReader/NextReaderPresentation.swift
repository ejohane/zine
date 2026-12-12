import SwiftUI

/// An article open in the full-screen reader, with the bookmark page's store it archives and
/// deletes through.
struct NextReading: Identifiable {
    let item: NextItem
    let page: NextBookmarkStore

    var id: String { item.id }
}

/// Opens the full-screen reader from the signed-in app's shell rather than from the bookmark
/// page's hero. The hero is laid out in a different place when the window changes size (as iOS
/// does while it takes the app switcher's pictures on the way to the background, and when an
/// opened Duo folds), and a cover presented from the hero closed with it. The shell's cover stays
/// open while the app is away, and the shell reopens it after iOS has stopped the app
/// (`NextReaderPresenter`).
struct NextReaderOpenAction {
    let open: @MainActor (NextReading) -> Void

    @MainActor func callAsFunction(_ reading: NextReading) { open(reading) }
}

private struct NextReaderOpenActionKey: EnvironmentKey {
    static let defaultValue: NextReaderOpenAction? = nil
}

extension EnvironmentValues {
    /// Set by the signed-in app. Without it (screenshot fixtures, previews) the hero presents the
    /// reader itself.
    var openNextReader: NextReaderOpenAction? {
        get { self[NextReaderOpenActionKey.self] }
        set { self[NextReaderOpenActionKey.self] = newValue }
    }
}

/// The reader over the whole signed-in app. The open article's id is kept with the scene, so when
/// iOS stops Zine in the background the relaunched app opens the same article again; the reader
/// sends its position as the app leaves the foreground, so it reopens where you were.
struct NextReaderPresenter: ViewModifier {
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var reading: NextReading?
    /// Where the article opens instead once the reader closes, when it had no reader version.
    @State private var webFallback: URL?
    /// The open article's id, or empty. Restored by iOS with the scene after the app was stopped.
    @SceneStorage("nextReader.openItemID") private var openItemID = ""

    func body(content: Content) -> some View {
        content
            .environment(\.openNextReader, NextReaderOpenAction { reading = $0 })
            .fullScreenCover(item: $reading, onDismiss: {
                guard let url = webFallback else { return }
                webFallback = nil
                InAppBrowser.open(url, reader: true)
            }) { reading in
                NextReaderView(item: reading.item, page: reading.page) { url in
                    webFallback = url
                }
            }
            .onChange(of: reading?.id) { _, id in openItemID = id ?? "" }
            .task { await restore() }
    }

    /// Reopens the article that was open when the app was stopped (or when the signed-in app was
    /// laid out again), reading it again from the server for its latest position.
    private func restore() async {
        let itemID = openItemID
        guard reading == nil, !itemID.isEmpty else { return }
        let page = NextBookmarkStore(itemID: itemID, client: client, cache: cache)
        await page.load()
        guard reading == nil, openItemID == itemID else { return }
        guard let item = page.item, page.phase != .gone, Self.opensInReader(item) else {
            openItemID = ""
            return
        }
        reading = NextReading(item: item, page: page)
    }

    /// The articles the bookmark page opens in Zine's own reader.
    static func opensInReader(_ item: NextItem) -> Bool {
        NextBookmarkText.kindOf(item.content.type) == .article
            && (item.content.platform == nil || item.content.platform == "web")
    }
}
