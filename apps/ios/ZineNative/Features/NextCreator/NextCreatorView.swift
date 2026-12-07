import SwiftUI

/// The creator page (docs/design/creator-library/SPEC.md, "Creator page"). STUB: replaced by the
/// full page. Keep this initializer: the shell, the bookmark page and Library open it with it.
struct NextCreatorView: View {
    let name: String
    let seed: NextCreatorRecord?
    let imageURL: String?
    let client: NextAPIClient
    let cache: NextItemCache?

    /// `seed`: the record when the opener already has it (Library's Creators rail); `imageURL`: the
    /// creator's picture when the opener knows only that (the bookmark page's creator line), so
    /// the hero and page colour show at the first frame.
    init(name: String, seed: NextCreatorRecord? = nil, imageURL: String? = nil, client: NextAPIClient, cache: NextItemCache? = nil) {
        self.name = name
        self.seed = seed
        self.imageURL = imageURL
        self.client = client
        self.cache = cache
    }

    var body: some View {
        Text(name)
    }
}

/// Opens the creator page from anywhere a creator is shown, with the app's new API client (from
/// the environment unless given).
struct NextCreatorLink<Label: View>: View {
    let name: String
    var seed: NextCreatorRecord? = nil
    var imageURL: String? = nil
    var client: NextAPIClient? = nil
    @ViewBuilder let label: () -> Label

    @Environment(\.nextAPIClient) private var environmentClient
    @Environment(\.nextItemCache) private var cache

    var body: some View {
        if let client = client ?? environmentClient {
            NavigationLink {
                NextCreatorView(name: name, seed: seed, imageURL: imageURL, client: client, cache: cache)
            } label: {
                label()
            }
            .buttonStyle(.nextBookmark)
            .accessibilityHint("Opens \(name)'s page")
        } else {
            label()
        }
    }
}
