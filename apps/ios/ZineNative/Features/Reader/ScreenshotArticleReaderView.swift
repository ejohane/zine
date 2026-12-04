import SwiftUI

struct ScreenshotArticleReaderView: View {
    private enum Destination: Hashable {
        case reader
    }

    let unavailable: Bool

    @State private var isImmersive = false
    /// The fixture opens on Library, though Home is the first tab as in the app.
    @State private var shellTab = "library"
    @State private var path: [Destination] = [.reader]

    private let metadata = ArticleReaderMetadata(
        bookmarkID: "fixture-reader",
        title: "Designing Calm Software in a Noisy World",
        creator: "Mina Park",
        creatorImageURL: URL(string: "https://avatars.githubusercontent.com/u/7396?v=4"),
        canonicalURL: URL(string: "https://example.com/calm-software")!,
        readingTimeMinutes: 7,
        initialProgress: BookmarkProgress(position: 0.18, duration: 1, percent: 18),
        isFinished: false,
        tags: [BookmarkTag(id: "fixture-tag", name: "Design")]
    )

    private let client = APIClient(
        baseURL: URL(string: "https://api.myzine.app")!,
        tokenProvider: { "fixture-token" }
    )

    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-screenshot-reader-tab-shell") {
            NavigationStack {
                TabView(selection: $shellTab) {
                    Tab("Home", systemImage: "house", value: "home") { Text("Home") }
                    Tab("Library", systemImage: "books.vertical", value: "library") {
                        NavigationSplitView(columnVisibility: .constant(.detailOnly), preferredCompactColumn: .constant(.detail)) {
                            Text("Library")
                        } detail: {
                            readerNavigation
                        }
                        .toolbarVisibility(isImmersive ? .hidden : .visible, for: .tabBar)
                    }
                    Tab("Home Lab", systemImage: "flask", value: "homeLab") { Text("Home Lab") }
                    Tab("Search", systemImage: "magnifyingglass", value: "search") { Text("Search") }
                    Tab("Inbox", systemImage: "tray", value: "inbox") { Text("Inbox") }
                }
                .toolbarVisibility(isImmersive ? .hidden : .visible, for: .navigationBar)
                .environment(\.articleReaderImmersion, ArticleReaderImmersionAction { _, immersive in
                    isImmersive = immersive
                })
            }
        } else {
            readerNavigation
        }
    }

    private var readerNavigation: some View {
        NavigationStack(path: $path) {
            Text("Reader fixture root")
                .accessibilityIdentifier("article-reader-fixture-root")
                .navigationDestination(for: Destination.self) { destination in
                    switch destination {
                    case .reader:
                        ArticleReaderView(
                            metadata: metadata,
                            client: client,
                            initialPhase: unavailable ? .unavailable(
                                "This page doesn’t contain a dependable article body, so Zine won’t show an incomplete version."
                            ) : .ready(document),
                            loadsOnAppear: false
                        )
                    }
                }
        }
    }

    private var document: ArticleReaderDocument {
        ArticleReaderDocument(
            metadata: metadata,
            response: ArticleContentResponse(
                content: """
                <p>Good reading software should feel less like another feed and more like a quiet room.</p>
                <h2>Start with the reader’s intent</h2>
                <p>The interface can recede when hierarchy, spacing, and typography do their jobs. A calm product does not remove useful controls; it places them where they are needed and nowhere else.</p>
                <blockquote><p>Clarity is not the absence of detail. It is detail arranged around a purpose.</p></blockquote>
                <p>That principle applies to the system behind the page too. Reliable state, explicit failure, and a safe path back to the original source make the reading surface trustworthy.</p>
                """ + (ProcessInfo.processInfo.arguments.contains("-screenshot-reader-tab-shell")
                    ? String(repeating: "<p>The interface can recede when hierarchy, spacing, and typography do their jobs. A calm product does not remove useful controls; it places them where they are needed.</p>", count: 24)
                    : ""),
                articleBody: ArticleBodyStatus(
                    availability: .available,
                    pipelineStatus: .available,
                    schemaVersion: 1,
                    extractorVersion: 1,
                    sourceKind: "PUBLIC_WEB",
                    contentHash: "fixture-content-hash",
                    wordCount: 1460,
                    readingTimeMinutes: 7,
                    qualityScore: 0.98,
                    qualityWarnings: [],
                    lastErrorCode: nil,
                    updatedAt: "2026-07-24T12:00:00Z"
                ),
                request: nil,
                requestId: "fixture-request",
                traceId: "fixture-trace"
            )
        )
    }
}

#Preview("Article reader") {
    ScreenshotArticleReaderView(unavailable: false)
}

#Preview("Article unavailable") {
    ScreenshotArticleReaderView(unavailable: true)
}
