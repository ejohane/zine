import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

// What the Library page opens: your collections and one collection's items, pushed on the Library
// tab's own stack with the system bar; and the sheets that pick a creator or a tag to narrow by.

/// A pushed page's frame: neutral canvas, the system bar with a large title, rows inside the
/// page's margins and no wider than a comfortable reading column.
private struct NextLibraryPushedPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: (NextLibraryMetrics) -> Content

    var body: some View {
        GeometryReader { proxy in
            let margin = NextHomeLayout(pageWidth: proxy.size.width).margin
            // A wide page reads in one centred column; a phone's rows take its own margins.
            let inner = proxy.size.width - 2 * margin
            let column = inner >= 588 ? min(720, inner) : proxy.size.width
            ScrollView {
                content(NextLibraryMetrics(width: column))
                    .frame(width: column)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .zineTabStackPage()
        .toolbarVisibility(.visible, for: .navigationBar)
        .zinePushedDestinationChrome()
    }
}

/// A centred line for an empty or failed list, with Try again when it failed.
struct NextLibraryMessage: View {
    let text: String
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Text(text)
                .font(.system(size: 16))
                .foregroundStyle(Ember.muted)
                .multilineTextAlignment(.center)
            if let retry {
                NextBookmarkOutlineButton(title: "Try again", palette: NextLibraryStyle.palette, action: retry)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

// MARK: Collections

/// Every collection as a tile, with + for a new one.
struct NextLibraryCollectionsView: View {
    let client: NextAPIClient
    let cache: NextItemCache?
    /// Opened to make one: asks for its name at once.
    var startsNew = false

    @State private var tiles: [NextLibraryCollectionTile] = []
    @State private var loaded = false
    @State private var failure: String?
    @State private var hasAsked = false
    @State private var isNaming = false
    @State private var name = ""
    @State private var createFailed = false

    var body: some View {
        GeometryReader { proxy in
            let grid = NextLibraryGrid(width: proxy.size.width)
            ScrollView {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.fixed(grid.tileWidth), spacing: grid.tileGap, alignment: .top),
                        count: grid.tileColumns),
                    alignment: .leading, spacing: 22
                ) {
                    ForEach(tiles) { tile in
                        NextLibraryCollectionCell(tile: tile, side: grid.tileWidth, client: client, cache: cache)
                    }
                }
                .padding(.horizontal, grid.margin)
                .padding(.top, 8)
                .padding(.bottom, 32)
                if !loaded {
                    ProgressView().padding(.vertical, 40)
                } else if let failure, tiles.isEmpty {
                    NextLibraryMessage(text: failure) { Task { await load() } }
                } else if tiles.isEmpty {
                    NextLibraryMessage(text: "No collections yet. Tap + to start one.")
                }
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationTitle("Collections")
        .navigationBarTitleDisplayMode(.large)
        .zineTabStackPage()
        .toolbarVisibility(.visible, for: .navigationBar)
        .zinePushedDestinationChrome()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New collection", systemImage: "plus", action: ask)
                    .accessibilityIdentifier("collections-new")
            }
        }
        .tint(Ember.ink)
        .alert("New collection", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create", action: create)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("Couldn't create the collection", isPresented: $createFailed) {
            Button("OK", role: .cancel) {}
        }
        .task {
            if startsNew, !hasAsked {
                hasAsked = true
                ask()
            }
            await load()
        }
    }

    private func ask() {
        name = ""
        isNaming = true
    }

    private func create() {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task {
            let feedback = UINotificationFeedbackGenerator()
            do {
                _ = try await client.createCollection(name: name)
                feedback.notificationOccurred(.success)
                await load()
            } catch {
                feedback.notificationOccurred(.warning)
                createFailed = true
            }
        }
    }

    /// Every collection, each with its members read for the mosaic and count.
    private func load() async {
        do {
            let list = try await client.collections().collections
            let client = client
            let read = await withTaskGroup(of: (Int, NextLibraryCollectionTile).self) { group in
                for (index, collection) in list.enumerated() {
                    group.addTask {
                        // One that did not load still shows, without its pictures.
                        let members = try? await client.collectionItems(id: collection.id)
                        return (index, NextLibraryCollectionTile.make(
                            collection, members: members?.items ?? [], more: members?.nextCursor != nil, types: []))
                    }
                }
                var tiles: [(Int, NextLibraryCollectionTile)] = []
                for await tile in group { tiles.append(tile) }
                return tiles.sorted { $0.0 < $1.0 }.map(\.1)
            }
            guard !Task.isCancelled else { return }
            tiles = read
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            failure = NextAPIClient.describe(error)
        }
        loaded = true
    }
}

/// A collection's items, in its own order. Pages on as the end comes into view.
struct NextLibraryCollectionView: View {
    let collection: NextCollection
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var items: [NextItem] = []
    @State private var cursor: String?
    @State private var isLoading = false
    @State private var loaded = false
    @State private var failure: String?
    @State private var generation = 0
    @State private var stale = false

    var body: some View {
        NextLibraryPushedPage(title: collection.name) { metrics in
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    NextLibraryItemRow(
                        row: NextLibraryRow(item: item), metrics: metrics, client: client, cache: cache,
                        origin: NextOpenContext(surface: "library", section: collection.name, position: index))
                        .onAppear { if item.id == items.last?.id { Task { await loadMore() } } }
                }
                if isLoading && items.isEmpty {
                    NextLibraryPlaceholderRows(metrics: metrics)
                } else if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                }
                if let failure, items.isEmpty {
                    NextLibraryMessage(text: failure) { Task { await reload() } }
                } else if loaded, items.isEmpty, !isLoading {
                    NextLibraryMessage(text: "Nothing here yet.")
                }
            }
            .padding(.horizontal, metrics.twoColumns ? 0 : NextHomeLayout(pageWidth: metrics.width).margin)
        }
        .refreshable { await reload() }
        .task { if !loaded { await reload() } }
        .onAppear { if stale { Task { await reload() } } }
        .onReceive(NotificationCenter.default.publisher(for: NextItemChange.notification)) { _ in stale = true }
    }

    private func reload() async {
        generation += 1
        stale = false
        cursor = nil
        failure = nil
        let ticket = generation
        isLoading = true
        defer { if ticket == generation { isLoading = false } }
        do {
            let page = try await client.collectionItems(id: collection.id)
            guard ticket == generation else { return }
            items = page.items
            cursor = page.nextCursor
            loaded = true
        } catch {
            guard ticket == generation, !(error is CancellationError) else { return }
            failure = NextAPIClient.describe(error)
            loaded = true
        }
    }

    private func loadMore() async {
        guard let next = cursor, !isLoading else { return }
        let ticket = generation
        isLoading = true
        defer { if ticket == generation { isLoading = false } }
        guard let page = try? await client.collectionItems(id: collection.id, cursor: next), ticket == generation
        else { return }
        var seen = Set(items.map(\.id))
        items += page.items.filter { seen.insert($0.id).inserted }
        cursor = page.nextCursor
    }
}

// MARK: Narrowing by a creator or a tag

/// Everyone you have saves from, to list only theirs: found by name, or ordered by most saved,
/// latest save or name.
struct NextLibraryCreatorPicker: View {
    let client: NextAPIClient
    /// Only those with something of the Library's type.
    let types: [String]
    /// Among the saves the Library's status lists.
    let saves: NextCreatorSaves
    let selected: String?
    let choose: (NextCreatorRecord?) -> Void

    private struct Asked: Hashable {
        var sort = NextCreatorSort.count
        var text = ""
    }

    @Environment(\.dismiss) private var dismiss
    @State private var asked = Asked()
    @State private var creators: [NextCreatorRecord] = []
    @State private var cursor: String?
    @State private var loaded = false
    @State private var isLoadingMore = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                if selected != nil, asked.text.isEmpty {
                    Button { pick(nil) } label: {
                        Label("Every creator", systemImage: "person.2").foregroundStyle(Ember.ink)
                    }
                    .accessibilityIdentifier("creator-picker-all")
                }
                ForEach(creators) { record in
                    Button { pick(record) } label: { row(record) }
                        .accessibilityAddTraits(record.name == selected ? .isSelected : [])
                        .accessibilityIdentifier("creator-picker-row")
                        .onAppear { if record.id == creators.last?.id { Task { await loadMore() } } }
                }
                if !loaded || isLoadingMore {
                    ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
                } else if creators.isEmpty {
                    NextLibraryMessage(
                        text: failure ?? (asked.text.isEmpty ? "No creators yet." : "No creator called “\(asked.text)”."),
                        retry: failure == nil ? nil : { Task { await load() } })
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Creators")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $asked.text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a creator")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort", selection: $asked.sort) {
                            Text("Most saved").tag(NextCreatorSort.count)
                            Text("Latest save").tag(NextCreatorSort.recent)
                            Text("Name").tag(NextCreatorSort.name)
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("Sort creators")
                    .accessibilityIdentifier("creator-picker-sort")
                }
            }
        }
        .tint(Ember.ink)
        .task(id: asked) {
            if !asked.text.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            await load()
        }
    }

    private func row(_ record: NextCreatorRecord) -> some View {
        HStack(spacing: 14) {
            NextLibraryCreatorAvatar(
                name: record.name, imageURL: record.imageUrl,
                round: NextLibraryCreatorText.isRound(kind: record.kind, platform: record.platform), size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.name).font(.system(size: 17)).foregroundStyle(Ember.ink).lineLimit(1)
                Text(NextLibraryCreatorText.saved(record)).font(.system(size: 14)).foregroundStyle(Ember.muted)
            }
            Spacer(minLength: 8)
            if record.name == selected {
                Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Ember.accent)
            }
        }
        .contentShape(.rect)
    }

    private func pick(_ record: NextCreatorRecord?) {
        choose(record)
        dismiss()
    }

    private func load() async {
        let asked = asked
        do {
            let page = try await read(asked, cursor: nil)
            guard !Task.isCancelled, asked == self.asked else { return }
            creators = page.creators
            cursor = page.nextCursor
            failure = nil
        } catch {
            guard !Task.isCancelled, asked == self.asked else { return }
            creators = []
            cursor = nil
            failure = NextAPIClient.describe(error)
        }
        loaded = true
    }

    private func loadMore() async {
        guard let next = cursor, !isLoadingMore else { return }
        let asked = asked
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let page = try? await read(asked, cursor: next), asked == self.asked, cursor == next else { return }
        let known = Set(creators.map(\.id))
        creators += page.creators.filter { !known.contains($0.id) }
        cursor = page.nextCursor
    }

    private func read(_ asked: Asked, cursor: String?) async throws -> NextCreatorList {
        try await client.creators(
            sort: asked.sort, types: types, limit: 100, cursor: cursor, saved: saves,
            startingWith: asked.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Every tag, most used first, to list only what carries it.
struct NextLibraryTagPicker: View {
    let client: NextAPIClient
    let selected: String?
    let choose: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var tags: [NextTag] = []
    @State private var text = ""
    @State private var loaded = false
    @State private var failure: String?

    var body: some View {
        let shown = text.isEmpty ? tags : tags.filter { $0.name.localizedCaseInsensitiveContains(text) }
        NavigationStack {
            List {
                if selected != nil, text.isEmpty {
                    Button { pick(nil) } label: { Label("Any tag", systemImage: "tag").foregroundStyle(Ember.ink) }
                }
                ForEach(shown) { tag in
                    Button { pick(tag.name) } label: {
                        HStack {
                            Text(tag.name).font(.system(size: 17)).foregroundStyle(Ember.ink)
                            Spacer(minLength: 8)
                            if tag.name == selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Ember.accent)
                            }
                            Text("\(tag.count)").font(.system(size: 15)).monospacedDigit().foregroundStyle(Ember.muted)
                        }
                        .contentShape(.rect)
                    }
                    .accessibilityAddTraits(tag.name == selected ? .isSelected : [])
                    .accessibilityIdentifier("tag-picker-row")
                }
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
                } else if shown.isEmpty {
                    NextLibraryMessage(
                        text: failure ?? (text.isEmpty ? "No tags yet." : "No tag called “\(text)”."),
                        retry: failure == nil ? nil : { Task { await load() } })
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a tag")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(Ember.ink)
        .task { await load() }
    }

    private func pick(_ tag: String?) {
        choose(tag)
        dismiss()
    }

    private func load() async {
        do {
            tags = try await client.tags().tags
            failure = nil
        } catch {
            guard !Task.isCancelled else { return }
            failure = NextAPIClient.describe(error)
        }
        loaded = true
    }
}
