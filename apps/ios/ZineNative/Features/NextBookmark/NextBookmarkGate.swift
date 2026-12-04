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
}

/// A push of the new bookmark page by `/v1` item id, with the item when it is already known and
/// the Home card it zooms from.
struct NextBookmarkRoute: Hashable {
    var id: String
    var item: NextItem?
    var sourceID: NextCardSourceID?
}

/// Where a previous screen would open its bookmark detail. With the "New bookmark page" switch on
/// it asks the new API for the item behind the link and opens the new page; with the switch off,
/// for a link it cannot look up, for no match or for a failure it shows the previous page.
struct NextBookmarkGate<Legacy: View>: View {
    let url: URL?
    let legacy: Legacy

    @AppStorage(NextBookmarkPreference.key) private var enabled = false
    @Environment(\.nextAPIClient) private var client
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
                NextBookmarkView(itemID: item.id, item: item, client: client)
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
