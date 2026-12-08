#if DEBUG
import SwiftUI

/// `-screenshot-next-library-fixture`: the Library tab on the new API inside the same shell as the
/// app (a tab view whose Library tab holds its own navigation stack, bars hidden as `AppRootView`
/// hides them), reading from `NextLibraryFixtureServer`. No network, no sign-in.
/// `-next-creator-open <name>` opens that creator's page at launch (pushed on the Library tab's
/// stack), `-next-creator-scroll <points>` and `-next-library-scroll <points>` scroll the page shown
/// for screenshots, and `-next-library-tab home` starts on the Home tab (a plain placeholder).
struct ScreenshotNextLibraryShell: View {
    @State private var tab = ProcessInfo.processInfo.arguments.contains("-next-library-tab-home") ? 0 : 1
    @State private var path = NavigationPath()

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house", value: 0) {
                Text("Home")
            }
            Tab("Library", systemImage: "books.vertical", value: 1) {
                NavigationStack(path: $path) {
                    NextLibraryView(client: NextLibraryFixtureServer.client)
                        .toolbarVisibility(.hidden, for: .navigationBar)
                        .navigationDestination(for: ScreenshotCreatorRoute.self) { route in
                            NextCreatorView(name: route.name, client: NextLibraryFixtureServer.client)
                                .zinePushedDestinationChrome()
                        }
                }
            }
            Tab("Inbox", systemImage: "tray", value: 2) {
                Text("Inbox")
            }
        }
        .zineTabShellChrome()
        .environment(\.nextAPIClient, NextLibraryFixtureServer.client)
        .task {
            guard let name = Self.argument("-next-creator-open") else { return }
            try? await Task.sleep(for: .seconds(0.6))
            path.append(ScreenshotCreatorRoute(name: name))
        }
    }

    static func argument(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}

private struct ScreenshotCreatorRoute: Hashable {
    var name: String
}
#endif
