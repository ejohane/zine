import SwiftUI

// The creator page after the hero: the list (New, Saved, Finished, rows by kind) beside or below
// it, then full width: Topics, Information and "More on <topic> in your library". Rows are generous,
// on faint hairlines that start where their words start; the only badges are the orange dot for
// something new and a thin bar on a started video's picture.

// MARK: - The list

struct NextCreatorItemList: View {
    let store: NextCreatorStore
    let page: NextCreatorPage
    let client: NextAPIClient
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NextCreatorHeading(text: page.listHeading)
                .padding(.bottom, 6)
            if !store.listsLoaded {
                NextBookmarkPlaceholderRows(palette: palette, metrics: metrics, count: 3, heading: false)
                    .padding(.top, 12)
                    .transition(.opacity)
            } else if store.rows.isEmpty {
                Text("Nothing of theirs is waiting or saved right now.")
                    .font(.system(size: 15))
                    .foregroundStyle(palette.muted)
                    .padding(.top, 12)
            }
            ForEach(store.shownGroups) { group in
                Text(group.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.muted)
                    .padding(.top, 26)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                    NextCreatorRowView(
                        row: row, isLast: index == group.rows.count - 1, store: store, client: client,
                        palette: palette, metrics: metrics)
                        .nextItemShown(row.item.id, origin: NextOpenContext(surface: "creator", section: group.title, position: index))
                }
            }
            if store.listsLoaded && store.hasMore {
                Button {
                    store.toggleShowAll()
                } label: {
                    HStack(spacing: 8) {
                        Text(store.showingAll ? "Show fewer" : "Show all \(store.totalCount)")
                            .font(.system(size: 15, weight: .medium))
                        if store.isPaging {
                            ProgressView().controlSize(.mini).tint(palette.ink)
                        }
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 18)
                    .frame(height: 38)
                    .background(palette.bubble, in: .capsule)
                    .frame(minHeight: 44)
                    .contentShape(.capsule)
                }
                .buttonStyle(.nextBookmark)
                .padding(.top, 22)
                .accessibilityIdentifier("next-creator-show-all")
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.2), value: store.listsLoaded)
    }
}

/// One row, drawn by its kind: a video with its 16:9 picture, a podcast episode as a show lists
/// them, an article with its preview (and its picture on the right when it has one), or a post's
/// words. The row opens the bookmark page; "•••" holds the bookmark actions.
struct NextCreatorRowView: View {
    let row: NextCreatorRow
    let isLast: Bool
    let store: NextCreatorStore
    let client: NextAPIClient
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics

    @Environment(\.openURL) private var openURL
    @Environment(\.recordNextOpen) private var recordOpen
    @Environment(\.nextOpenOrigin) private var origin

    private var videoSize: CGSize {
        let width: CGFloat = metrics.isPhone ? 128 : 132
        return CGSize(width: width, height: (width * 9 / 16).rounded())
    }

    private var articleSide: CGFloat { metrics.isPhone ? 76 : 84 }

    var body: some View {
        Group {
            switch row.kind {
            case .video: video
            case .podcast: episode
            case .article, .book: article
            case .post: post
            }
        }
        .overlay(alignment: .bottom) {
            if !isLast {
                NextBookmarkRule(palette: palette)
                    .padding(.leading, row.kind == .video ? videoSize.width + 16 : 0)
            }
        }
        .contextMenu { NextCreatorRowActions(row: row, store: store) }
    }

    private func open<Label: View>(@ViewBuilder _ label: () -> Label) -> some View {
        NavigationLink {
            NextBookmarkView(itemID: row.item.id, item: row.item, client: client, cache: store.itemCache, origin: origin)
                .zineTabStackPage()
        } label: {
            label().contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
    }

    private var menu: some View {
        Menu {
            NextCreatorRowActions(row: row, store: store)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(palette.muted)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(ActionRowHapticButtonStyle())
        .accessibilityLabel("More for \(row.title)")
    }

    private func meta(_ text: String, dot: Bool) -> some View {
        HStack(spacing: 7) {
            if dot { NextCreatorDot(palette: palette) }
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(palette.muted)
                .lineLimit(1)
        }
    }

    private func title(_ lines: Int, weight: Font.Weight = .regular) -> some View {
        Text(row.title)
            .font(.system(size: 17, weight: weight))
            .foregroundStyle(palette.ink)
            .lineLimit(lines)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Kinds

    private var video: some View {
        HStack(alignment: .center, spacing: 8) {
            open {
                HStack(alignment: .center, spacing: 16) {
                    NextBookmarkThumbnail(
                        url: NextBookmarkView.https(row.item.content.thumbnail), size: videoSize, palette: palette)
                        .overlay(alignment: .bottom) {
                            if let progress = row.progress {
                                NextCreatorProgressBar(fraction: progress)
                                    .padding(.horizontal, 8)
                                    .padding(.bottom, 7)
                            }
                        }
                    VStack(alignment: .leading, spacing: 5) {
                        title(3)
                        if !row.meta.isEmpty { meta(row.meta, dot: row.isNew) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            menu
        }
        .padding(.vertical, 13)
    }

    private var episode: some View {
        VStack(alignment: .leading, spacing: 12) {
            open {
                VStack(alignment: .leading, spacing: 5) {
                    if !row.when.isEmpty { meta(row.when, dot: row.isNew) }
                    title(2, weight: .medium)
                    if let blurb = row.blurb {
                        Text(blurb)
                            .font(.system(size: 15))
                            .foregroundStyle(palette.muted)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 12) {
                Button {
                    if let url = URL(string: row.item.content.url) {
                        recordOpen(row.item, origin.to(.platform))
                        openURL(url)
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "play.fill").font(.system(size: 11, weight: .medium))
                        Text(row.play ?? "Play").font(.system(size: 15, weight: .medium)).monospacedDigit()
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 15)
                    .frame(height: 34)
                    .background(palette.bubble, in: .capsule)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.nextBookmark)
                .accessibilityLabel("Play \(row.title)" + (row.play.map { ", \($0)" } ?? ""))
                Spacer(minLength: 0)
                menu
            }
        }
        .padding(.vertical, 14)
    }

    private var article: some View {
        let picture = NextBookmarkView.https(row.item.content.thumbnail)
        // No "•••": its actions are a long press away, as the mockups draw article rows.
        return HStack(alignment: .center, spacing: 8) {
            open {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        title(2)
                        if let blurb = row.blurb {
                            Text(blurb)
                                .font(.system(size: 15))
                                .foregroundStyle(palette.muted)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !row.meta.isEmpty {
                            meta(row.meta, dot: row.isNew).padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let picture {
                        NextBookmarkThumbnail(
                            url: picture, size: CGSize(width: articleSide, height: articleSide), palette: palette)
                    }
                }
            }
        }
        .padding(.vertical, 14)
    }

    private var post: some View {
        HStack(alignment: .center, spacing: 8) {
            open {
                VStack(alignment: .leading, spacing: 5) {
                    title(3)
                    if !row.meta.isEmpty { meta(row.meta, dot: row.isNew) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            menu
        }
        .padding(.vertical, 14)
    }
}

/// A row's actions: open it where it lives, save it from the inbox, mark it finished (or not),
/// archive it, share it.
struct NextCreatorRowActions: View {
    let row: NextCreatorRow
    let store: NextCreatorStore

    @Environment(\.openURL) private var openURL
    @Environment(\.recordNextOpen) private var recordOpen
    @Environment(\.nextOpenOrigin) private var origin

    var body: some View {
        let item = row.item
        let url = URL(string: item.content.url)
        if let url {
            Button {
                ActionRowHaptics.play()
                recordOpen(item, (origin.surface == nil ? NextOpenContext(surface: "creator") : origin).toLink(platform: item.content.platform))
                openURL(url)
            } label: {
                Label(
                    NextBookmarkText.actionLabel(platform: item.content.platform ?? "", url: item.content.url),
                    systemImage: "arrow.up.right")
            }
        }
        switch row.group {
        case .feed:
            Button {
                ActionRowHaptics.play(style: .heavy)
                Task { await store.save(item) }
            } label: {
                Label("Save", systemImage: "bookmark")
            }
        case .saved:
            Button {
                ActionRowHaptics.play(style: .heavy)
                Task { await store.setFinished(item, true) }
            } label: {
                Label("Mark as finished", systemImage: "checkmark")
            }
            Button {
                ActionRowHaptics.play(style: .heavy)
                Task { await store.archive(item) }
            } label: {
                Label("Archive", systemImage: "archivebox")
            }
        case .finished:
            Button {
                ActionRowHaptics.play(style: .heavy)
                Task { await store.setFinished(item, false) }
            } label: {
                Label("Mark as not finished", systemImage: "arrow.uturn.backward")
            }
            Button {
                ActionRowHaptics.play(style: .heavy)
                Task { await store.archive(item) }
            } label: {
                Label("Archive", systemImage: "archivebox")
            }
        }
        if let url {
            ShareLink(item: url) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
    }
}

/// The orange dot: new in the inbox.
struct NextCreatorDot: View {
    let palette: NextBookmarkPalette

    var body: some View {
        Circle().fill(palette.accent).frame(width: 7, height: 7)
            .accessibilityLabel("New")
    }
}

/// A thin bar on a started video's picture.
struct NextCreatorProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.35))
                Capsule().fill(Color.white).frame(width: proxy.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// A section's heading on the creator page: semibold, a step under the name.
struct NextCreatorHeading: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 22, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Below the split

struct NextCreatorLower: View {
    let store: NextCreatorStore
    let page: NextCreatorPage
    let client: NextAPIClient
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.twoColumns ? 52 : 40) {
            if !store.topics.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    NextCreatorHeading(text: "Topics")
                    NextBookmarkFlow(spacing: 10) {
                        ForEach(store.topics, id: \.self) { topic in
                            Text(topic)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(palette.ink)
                                .padding(.horizontal, 15)
                                .frame(height: 34)
                                .background(palette.bubble, in: .capsule)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Topics: " + store.topics.joined(separator: ", "))
                }
                .padding(.leading, metrics.leading)
                .padding(.trailing, metrics.trailing)
            }
            information
                .padding(.leading, metrics.leading)
                .padding(.trailing, metrics.trailing)
            if let topic = store.relatedTopic, !store.related.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    NextCreatorHeading(text: "More on \(topic) in your library")
                        .padding(.leading, metrics.leading)
                        .padding(.trailing, metrics.trailing)
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: metrics.isPhone ? 14 : 20) {
                            ForEach(store.related) { record in
                                NextCreatorRailItem(record: record, client: client, palette: palette, metrics: metrics)
                            }
                        }
                        .padding(.leading, metrics.leading)
                        .padding(.trailing, metrics.trailing)
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: store.related.count)
        .task(id: store.topics.first) { await store.loadRelated() }
    }

    private var information: some View {
        let facts = page.information(items: store.allItems)
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 24, alignment: .topLeading), count: metrics.twoColumns ? 4 : 2)
        return VStack(alignment: .leading, spacing: 16) {
            NextCreatorHeading(text: "Information")
            LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                ForEach(facts, id: \.self) { fact in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(fact.label)
                            .font(.system(size: 14))
                            .foregroundStyle(palette.muted)
                        Text(fact.value)
                            .font(.system(size: 17))
                            .foregroundStyle(palette.ink)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// A creator in "More on <topic>": their picture, name and how many of theirs you saved; it
/// opens their page.
struct NextCreatorRailItem: View {
    let record: NextCreatorRecord
    let client: NextAPIClient
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics

    var body: some View {
        let side: CGFloat = metrics.isPhone ? 76 : 84
        let page = NextCreatorPage(record: record)
        NextCreatorLink(name: record.name, seed: record, client: client) {
            VStack(spacing: 6) {
                NextCreatorAvatar(
                    name: record.name, url: NextBookmarkView.https(record.imageUrl), side: side,
                    round: page.kind.roundAvatar, palette: palette)
                    .padding(.bottom, 4)
                Text(record.name)
                    .font(.system(size: 15))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                Text("\(page.savedTotal) saved")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
                    .lineLimit(1)
            }
            .frame(width: side + 22)
            .contentShape(.rect)
        }
    }
}

// MARK: - Search

/// Searches the creator's saves (X's left circle, and the "more" menus).
struct NextCreatorSearchSheet: View {
    let store: NextCreatorStore
    let client: NextAPIClient

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var results: [NextItem] = []
    @State private var failure: String?
    @State private var searched = false

    var body: some View {
        NavigationStack {
            List {
                if let failure {
                    Text(failure).foregroundStyle(.secondary)
                } else if searched && results.isEmpty {
                    Text("Nothing from \(store.name) matches.").foregroundStyle(.secondary)
                }
                ForEach(results) { item in
                    NavigationLink {
                        NextBookmarkView(
                            itemID: item.id, item: item, client: client, cache: store.itemCache,
                            origin: NextOpenContext(surface: "creator", section: "Search"))
                            .zineTabStackPage()
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(NextLibraryText.title(item)).lineLimit(2)
                            Text(NextLibraryText.libraryMeta(item))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Search \(store.name)")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Your saves from \(store.name)")
            .task(id: text) {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                do {
                    results = try await store.search(text)
                    failure = nil
                    searched = !text.trimmingCharacters(in: .whitespaces).isEmpty
                } catch is CancellationError {
                } catch {
                    failure = NextBookmarkStore.message(error)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
