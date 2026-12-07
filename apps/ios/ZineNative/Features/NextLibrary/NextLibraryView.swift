import SwiftUI

/// The Library tab on the new API (docs/design/creator-library/SPEC.md, "Library page"), shown
/// when the Next preference (`NextHomePreference`) is on. STUB: replaced by the full page. Keep
/// this initializer: the shell and the fixture open it with it. It is the root of the Library
/// tab's own `NavigationStack`; everything it opens is pushed there.
struct NextLibraryView: View {
    let client: NextAPIClient
    let cache: NextItemCache?

    init(client: NextAPIClient, cache: NextItemCache? = nil) {
        self.client = client
        self.cache = cache
    }

    var body: some View {
        Text("Library")
    }
}
