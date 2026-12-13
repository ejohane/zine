import SwiftUI

private typealias Ember = ZineNextTokens.Colors

private struct NextAPIClientKey: EnvironmentKey {
    static let defaultValue: NextAPIClient? = nil
}

extension EnvironmentValues {
    /// The new API, set once by the signed-in app so any screen can open the new bookmark page.
    var nextAPIClient: NextAPIClient? {
        get { self[NextAPIClientKey.self] }
        set { self[NextAPIClientKey.self] = newValue }
    }

    /// The signed-in user's bookmark page cache (`NextItemCache`), set with `nextAPIClient`.
    var nextItemCache: NextItemCache? {
        get { self[NextItemCacheKey.self] }
        set { self[NextItemCacheKey.self] = newValue }
    }
}

private struct NextItemCacheKey: EnvironmentKey {
    static let defaultValue: NextItemCache? = nil
}

/// A push of the new bookmark page by `/v1` item id, with the item when it is already known and
/// the Home card it zooms from. `isPreview` marks `item` as only what the card knew
/// (`NextItem(preview:)`), enough for the page's first frame.
struct NextBookmarkRoute: Hashable {
    var id: String
    var item: NextItem?
    var isPreview = false
    var sourceID: NextCardSourceID?
    /// Where the page was opened from, for the opens on it (`nextOpenOrigin`).
    var origin: NextOpenContext?

    init(
        id: String, item: NextItem? = nil, isPreview: Bool = false, sourceID: NextCardSourceID? = nil,
        origin: NextOpenContext? = nil
    ) {
        self.id = id
        self.item = item
        self.isPreview = isPreview
        self.sourceID = sourceID
        self.origin = origin ?? sourceID?.origin
    }

    /// Opening a Home card: the page draws what the card knows at once, and the page colour is
    /// read from the card's avatar (or, without one, its picture) as the push starts.
    @MainActor
    init(card: NextCardItem, sourceID: NextCardSourceID?) {
        self.init(id: card.id, item: card.seed.map { NextItem(preview: $0.card) }, isPreview: true, sourceID: sourceID)
        NextBookmarkTintReader.prewarm(card.creator.avatarURL ?? card.pictureURL)
    }
}

/// Where a previous screen would open its bookmark detail. With the "New bookmark page" switch on
/// it asks the new API for the item behind the link and opens the new page; with the switch off,
/// for a link it cannot look up, for no match or for a failure it shows the previous page.
struct NextBookmarkGate<Legacy: View>: View {
    let url: URL?
    let legacy: Legacy

    @AppStorage(NextBookmarkPreference.key) private var enabled = false
    @Environment(\.nextAPIClient) private var client
    @Environment(\.nextItemCache) private var cache
    @State private var outcome: NextBookmarkGateDecision.Outcome?

    init(url: URL?, @ViewBuilder legacy: () -> Legacy) {
        self.url = url
        self.legacy = legacy()
    }

    var body: some View {
        switch NextBookmarkGateDecision.start(enabled: enabled, hasClient: client != nil, url: url) {
        case .legacy:
            legacy
        case let .resolve(link):
            resolved
                .task(id: link) { await resolve(link) }
        }
    }

    @ViewBuilder private var resolved: some View {
        switch outcome {
        case let .page(item)?:
            if let client {
                NextBookmarkView(itemID: item.id, item: item, client: client, cache: cache)
            } else {
                legacy
            }
        case .legacy?:
            legacy
        case nil:
            // Brief and neutral, so neither page flashes before the answer.
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Ember.canvas.ignoresSafeArea())
                .accessibilityLabel("Opening this save…")
        }
    }

    private func resolve(_ link: String) async {
        guard outcome == nil, let client else { return }
        let result: Result<NextItem?, Error>
        do {
            result = .success(try await client.item(matchingURL: link))
        } catch {
            result = .failure(error)
        }
        guard !Task.isCancelled else { return }
        outcome = NextBookmarkGateDecision.finish(result)
    }
}

extension HomeNavigationRoute.Destination {
    /// The link behind a Home route, for `NextBookmarkGate`.
    var canonicalURL: URL {
        switch self {
        case let .item(item), let .resumeArticle(item): item.canonicalUrl
        case let .bookmark(bookmark): bookmark.canonicalUrl
        }
    }
}
