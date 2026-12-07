import Observation
import SwiftUI

struct RssSubscriptionsClient {
    var load: () async throws -> RssSubscriptionsResponse
    var add: (String) async throws -> Void
    var update: (String, String) async throws -> Void
    var remove: (String) async throws -> Void
    var sync: (String) async throws -> SubscriptionSyncResponse

    static func live(_ apiClient: APIClient) -> Self {
        Self(
            load: { try await apiClient.listRssFeeds() },
            add: { try await apiClient.addRssFeed(url: $0) },
            update: { try await apiClient.updateRssFeed(id: $0, action: $1) },
            remove: { try await apiClient.removeRssFeed(id: $0) },
            sync: { try await apiClient.syncRssFeed(id: $0) }
        )
    }
}

@MainActor
@Observable
final class RssSubscriptionsStore {
    private(set) var response: RssSubscriptionsResponse?
    private(set) var isLoading = false
    private(set) var isAdding = false
    private(set) var pendingFeedIDs = Set<String>()
    private(set) var errorMessage: String?
    private(set) var actionMessage: String?

    private let client: RssSubscriptionsClient

    init(client: APIClient) {
        self.client = .live(client)
    }

    init(client: RssSubscriptionsClient) {
        self.client = client
    }

    func reload() async {
        isLoading = response == nil
        errorMessage = nil
        defer { isLoading = false }
        do {
            response = try await client.load()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func add(url: String) async -> Bool {
        let value = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let candidate = URL(string: value),
              let scheme = candidate.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              candidate.host != nil else {
            actionMessage = "Enter a complete http or https feed URL."
            return false
        }

        isAdding = true
        defer { isAdding = false }
        do {
            try await client.add(value)
            await reloadAfterMutation()
            return true
        } catch {
            actionMessage = "The RSS feed couldn’t be added. \(error.localizedDescription)"
            return false
        }
    }

    func setPaused(_ feed: RssFeed, isPaused: Bool) async {
        await perform(feed) {
            try await client.update(feed.id, isPaused ? "pause" : "resume")
        }
    }

    func remove(_ feed: RssFeed) async {
        await perform(feed) { try await client.remove(feed.id) }
    }

    func setAutoBookmark(_ feed: RssFeed, enabled: Bool) async {
        await perform(feed) {
            try await client.update(feed.id, enabled ? "auto_bookmark_on" : "auto_bookmark_off")
        }
    }

    func sync(_ feed: RssFeed) async {
        pendingFeedIDs.insert(feed.id)
        defer { pendingFeedIDs.remove(feed.id) }
        do {
            let result = try await client.sync(feed.id)
            actionMessage = result.itemsFound == 1
                ? "Fetched 1 new item from \(feed.title)."
                : "Fetched \(result.itemsFound) new items from \(feed.title)."
            await reloadAfterMutation()
        } catch {
            actionMessage = "The RSS feed couldn’t be synced. \(error.localizedDescription)"
        }
    }

    func dismissMessage() { actionMessage = nil }

    private func perform(_ feed: RssFeed, action: () async throws -> Void) async {
        pendingFeedIDs.insert(feed.id)
        defer { pendingFeedIDs.remove(feed.id) }
        do {
            try await action()
            await reloadAfterMutation()
        } catch {
            actionMessage = "\(feed.title) couldn’t be updated. \(error.localizedDescription)"
        }
    }

    private func reloadAfterMutation() async {
        do {
            response = try await client.load()
            errorMessage = nil
        } catch {
            actionMessage = "The change was saved, but the feed list couldn’t be refreshed."
        }
    }
}

struct RssSubscriptionsView: View {
    @State private var store: RssSubscriptionsStore
    @State private var searchText = ""
    @State private var feedURL = ""
    @State private var pendingRemoval: RssFeed?

    init(client: APIClient) {
        _store = State(initialValue: RssSubscriptionsStore(client: client))
    }

    private var filteredFeeds: [RssFeed] {
        let items = store.response?.items.filter { $0.status != .unsubscribed } ?? []
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return items }
        return items.filter {
            $0.title.localizedStandardContains(query)
                || $0.feedUrl.absoluteString.localizedStandardContains(query)
        }
    }

    var body: some View {
        Group {
            if store.isLoading && store.response == nil {
                ZineLoadingView(label: "Loading RSS feeds…")
            } else if let error = store.errorMessage, store.response == nil {
                ContentUnavailableView {
                    Label("RSS unavailable", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try again") { Task { await store.reload() } }
                }
            } else {
                feedList
            }
        }
        .navigationTitle("RSS")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Search feeds")
        .task { await store.reload() }
        .alert("RSS", isPresented: messageBinding) {
            Button("OK", role: .cancel) { ActionRowHaptics.play(); store.dismissMessage() }
        } message: {
            Text(store.actionMessage ?? "Please try again.")
        }
        .confirmationDialog(
            "Remove \(pendingRemoval?.title ?? "this feed")?",
            isPresented: removalBinding,
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { feed in
            Button("Remove Feed", role: .destructive) { Task { await store.remove(feed) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("New articles will stop arriving. Existing bookmarks are kept.")
        }
    }

    private var feedList: some View {
        List {
            Section {
                SourceDetailHero(
                    source: .rss,
                    title: "RSS Feeds",
                    detail: SubscriptionSource.rss.connectedDescription,
                    status: rssStatus
                )
                .sourceHeroRow()
            }

            Section {
                HStack {
                    TextField("https://example.com/feed.xml", text: $feedURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("RSS feed URL")
                    if store.isAdding {
                        ProgressView()
                    } else {
                        Button("Add") {
                            ActionRowHaptics.play()
                            Task {
                                if await store.add(url: feedURL) { feedURL = "" }
                            }
                        }
                        .disabled(feedURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } header: {
                Text("Add a Feed")
            } footer: {
                Text("RSS connects directly—no external account is required.")
            }
            .sourceManagementRow()

            if filteredFeeds.isEmpty {
                Section {
                    ContentUnavailableView(
                        searchText.isEmpty ? "No RSS feeds" : "No matching feeds",
                        systemImage: searchText.isEmpty ? SubscriptionSource.rss.systemImage : "magnifyingglass",
                        description: Text(
                            searchText.isEmpty
                                ? "Paste a feed URL above to start syncing articles or podcast episodes."
                                : "Try another title or URL."
                        )
                    )
                }
                .sourceManagementRow()
            } else {
                Section("Feeds") {
                    ForEach(filteredFeeds) { feed in feedRow(feed) }
                }
                .sourceManagementRow()
            }
        }
        .sourceManagementListStyle()
        .refreshable { await store.reload() }
    }

    private func feedRow(_ feed: RssFeed) -> some View {
        HStack(spacing: 12) {
            CachedRemoteImage(url: feed.imageUrl, targetSize: CGSize(width: 44, height: 44)) {
                Image(systemName: feed.feedType == "PODCAST" ? "waveform" : "dot.radiowaves.left.and.right")
                    .resizable()
                    .scaledToFit()
                    .padding(10)
                    .foregroundStyle(ZineTheme.tertiaryText)
            }
            .frame(width: 44, height: 44)
            .clipShape(.circle)

            VStack(alignment: .leading, spacing: 3) {
                Text(feed.title)
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .lineLimit(2)
                Text(feed.status.title)
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(
                        feed.status == .active ? ZineTheme.secondaryText : ZineTheme.brandAccent
                    )
                if feed.feedType == "PODCAST" {
                    Text("Podcast")
                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                        .foregroundStyle(ZineTheme.secondaryText)
                }
            }

            Spacer()
            if store.pendingFeedIDs.contains(feed.id) {
                ProgressView()
            } else {
                Menu {
                    Button { Task { await store.sync(feed) } } label: {
                        Label("Sync Now", systemImage: "arrow.clockwise")
                    }
                    if feed.status == .active {
                        Button { Task { await store.setPaused(feed, isPaused: true) } } label: {
                            Label("Pause", systemImage: "pause.circle")
                        }
                    } else {
                        Button { Task { await store.setPaused(feed, isPaused: false) } } label: {
                            Label("Resume", systemImage: "play.circle")
                        }
                    }
                    Button {
                        ActionRowHaptics.play()
                        Task { await store.setAutoBookmark(feed, enabled: !feed.autoBookmark) }
                    } label: {
                        Label(
                            feed.autoBookmark ? "Stop Auto-bookmarking" : "Auto-bookmark New Items",
                            systemImage: feed.autoBookmark ? "bookmark.slash" : "bookmark"
                        )
                    }
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        ActionRowHaptics.play()
                        pendingRemoval = feed
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private var rssStatus: String {
        let active = store.response?.stats.active ?? 0
        return active == 1 ? "1 active feed" : "\(active) active feeds"
    }

    private var messageBinding: Binding<Bool> {
        Binding(
            get: { store.actionMessage != nil },
            set: { if !$0 { store.dismissMessage() } }
        )
    }

    private var removalBinding: Binding<Bool> {
        Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        )
    }
}
