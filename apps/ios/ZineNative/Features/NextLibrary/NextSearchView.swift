import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

extension EnvironmentValues {
    /// Where the signed-in reader's recent searches are kept.
    @Entry var nextSearchHistoryKey = "zine.search.history"
}

/// Search over your saves, on the new API: the Search tab's root.
///
/// Empty, it holds your recent searches and what you opened last. As you type: the people and
/// creators with that name, then the saves with every word, then, when those are few, saves about
/// the same thing. A save found by its text rather than its title says where, with the words bold.
struct NextSearchView: View {
    let client: NextAPIClient
    let cache: NextItemCache?
    var tabReselection = 0

    @State private var text: String
    @State private var filter: NextContentFilter
    @State private var store: NextSearchStore
    @State private var opened: [NextItem] = []
    @State private var history: [String] = []
    @State private var changes = 0
    @State private var hasFocused = false
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var isVisible = false
    @State private var haptic = NextHomeSelectionHaptic()
    @FocusState private var isFocused: Bool
    /// The search's `search_run`, sent once (see `NextSearchActivity`); never its words.
    @State private var activityState: NextSearchActivity
    @Environment(\.nextActivity) private var activity
    @Environment(\.nextSearchHistoryKey) private var historyKey
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        client: NextAPIClient, cache: NextItemCache?, tabReselection: Int = 0
    ) {
        self.client = client
        self.cache = cache
        self.tabReselection = tabReselection
        _text = State(initialValue: "")
        _filter = State(initialValue: .all)
        _store = State(initialValue: NextSearchStore(client: client))
        _activityState = State(initialValue: NextSearchActivity(mode: "tab"))
    }

    private struct Request: Equatable {
        var query: String
        var filter: NextContentFilter
        var changes: Int
    }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        GeometryReader { proxy in
            let margin = NextHomeLayout(pageWidth: proxy.size.width).margin
            // A wide page reads in one centred column, as the Library's lists.
            let inner = proxy.size.width - 2 * margin
            let column = inner >= 588 ? min(720, inner) : inner
            let metrics = NextLibraryMetrics(width: column >= 588 ? column : proxy.size.width)
            VStack(spacing: 0) {
                header(column: column)
                    .padding(.top, proxy.safeAreaInsets.top >= NextHomeLayout.statusBarMin ? 8 : 24)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if query.isEmpty {
                            landing(metrics)
                        } else {
                            results(metrics)
                        }
                    }
                    .frame(width: column)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 32)
                }
                .id(query.isEmpty)
                .scrollPosition($scroll)
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.immediately)
                .modifier(NextHomeNoTopEdgeEffect())
            }
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationDestination(for: NextPersonRoute.self) { route in
            NextPersonView(id: route.id, name: route.name, client: client, cache: cache)
                .zineTabStackPage()
        }
        .nextScreen("search")
        .onAppear {
            isVisible = true
            haptic.prepare()
            history = NextSearchText.history(UserDefaults.standard.data(forKey: historyKey) ?? Data())
            Task { await loadOpened() }
            if !hasFocused {
                hasFocused = true
                isFocused = query.isEmpty
            }
        }
        .onDisappear {
            isVisible = false
            send(activityState.finish())
        }
        // A tap on Search goes to the field: always when it is the page showing, else only when
        // there are no results to come back to.
        .onChange(of: tabReselection) { if isVisible || query.isEmpty { isFocused = true } }
        // Another search's results start at their top.
        .onChange(of: store.searched) { scroll.scrollTo(edge: .top) }
        .onChange(of: store.searchedFilter) { scroll.scrollTo(edge: .top) }
        // The chips leave with the words, so a filter does not wait unseen for the next search.
        .onChange(of: query.isEmpty) { if query.isEmpty { filter = .all } }
        .onReceive(NotificationCenter.default.publisher(for: NextItemChange.notification)) { _ in changes += 1 }
        .task(id: Request(query: query, filter: filter, changes: changes)) {
            await store.run(query, filter: filter)
            guard !Task.isCancelled else { return }
            if query.isEmpty {
                send(activityState.finish())
            } else if store.searched == query {
                send(activityState.searched(results: store.hits.count, filter: filter == .all ? nil : filter.rawValue))
            }
        }
    }

    // MARK: The field

    private func header(column: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // The title makes room for results while there is a search.
            if query.isEmpty {
                Text("Search")
                    .font(NextLibraryStyle.pageTitle)
                    .foregroundStyle(Ember.ink)
                    .accessibilityAddTraits(.isHeader)
                    .frame(minHeight: NextHomeLayout.tabHeight)
                    .padding(.bottom, 8)
                    .transition(.opacity)
            }
            field
            if !query.isEmpty {
                NextSearchTypeChips(filter: filter) { next in
                    guard next != filter else { return }
                    haptic.play()
                    filter = next
                }
                .modifier(NextSearchRailFade())
                .padding(.top, 8)
                .transition(.opacity)
            }
        }
        .frame(width: column, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 8)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: query.isEmpty)
    }

    private var field: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Ember.muted)
                    .accessibilityHidden(true)
                TextField("", text: $text, prompt: Text("Search your library").foregroundStyle(Ember.muted))
                    .font(.system(size: 17))
                    .foregroundStyle(Ember.ink)
                    .tint(Ember.accent)
                    .focused($isFocused)
                    .submitLabel(.search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(remember)
                    .accessibilityLabel("Search your library")
                    .accessibilityIdentifier("next-search-field")
                if !text.isEmpty {
                    Button {
                        text = ""
                        isFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(Ember.muted)
                            .frame(width: 44, height: NextHomeLayout.tabHeight)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.nextBookmark)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, text.isEmpty ? 16 : 2)
            .frame(height: NextHomeLayout.tabHeight)
            .background(Ember.bubble, in: .capsule)
            .contentShape(.capsule)
            .onTapGesture { isFocused = true }
            if isFocused {
                // The keyboard covers the tab bar: this gives it back.
                Button("Cancel") {
                    text = ""
                    isFocused = false
                }
                .font(.system(size: 17))
                .foregroundStyle(Ember.ink)
                .frame(minHeight: 44)
                .buttonStyle(.nextBookmark)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isFocused)
    }

    // MARK: Before a search

    @ViewBuilder
    private func landing(_ metrics: NextLibraryMetrics) -> some View {
        if !history.isEmpty {
            NextLibrarySectionHeader(title: "Recent searches") {
                Button {
                    UserDefaults.standard.removeObject(forKey: historyKey)
                    history = []
                } label: {
                    Text("Clear").font(.system(size: 16)).foregroundStyle(Ember.muted)
                        .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.nextBookmark)
                .accessibilityLabel("Clear recent searches")
            }
            .padding(.top, 8)
            ForEach(history, id: \.self) { term in
                Button {
                    text = term
                    remember()
                    isFocused = false
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "clock")
                            .font(.system(size: 17))
                            .foregroundStyle(Ember.accentText)
                            .frame(width: 24)
                        Text(term).font(.system(size: 17)).foregroundStyle(Ember.ink).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 48)
                    .contentShape(.rect)
                }
                .buttonStyle(.nextBookmark)
                .overlay(alignment: .bottom) {
                    if term != history.last {
                        NextBookmarkRule(palette: NextLibraryStyle.palette).padding(.leading, 38)
                    }
                }
            }
        }
        if !opened.isEmpty {
            NextLibrarySectionHeader(title: "Recently opened")
                .padding(.top, history.isEmpty ? 16 : 28)
            ForEach(Array(opened.enumerated()), id: \.element.id) { index, item in
                NextLibraryItemRow(
                    row: NextLibraryRow(item: item), metrics: metrics, client: client, cache: cache,
                    showsRule: item.id != opened.last?.id,
                    origin: NextOpenContext(surface: "search", section: "Recently opened", position: index))
            }
        }
        if history.isEmpty && opened.isEmpty {
            NextLibraryMessage(text: "Find anything you've saved: by title, by who made it, or by words inside it.")
        }
    }

    private func loadOpened() async {
        if let items = try? await client.recentlyOpened(limit: 5) { opened = items }
    }

    // MARK: Results

    @ViewBuilder
    private func results(_ metrics: NextLibraryMetrics) -> some View {
        let shown = store.searched ?? query
        if !store.names.isEmpty {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(store.names) { NextSearchNameCell(name: $0, client: client, opened: { opened(nil) }) }
                }
            }
            .scrollIndicators(.hidden)
            .modifier(NextSearchRailFade())
            .padding(.top, 12)
            .padding(.bottom, 8)
            .accessibilityIdentifier("next-search-names")
        }
        ForEach(Array(store.hits.enumerated()), id: \.element.id) { index, hit in
            row(hit, note: NextSearchText.note(hit, query: shown), query: shown, section: "Results", index: index, metrics)
                .onAppear { if hit.id == store.hits.last?.id { Task { await store.loadMore() } } }
        }
        if let failure = store.failure {
            NextLibraryMessage(text: "Search didn't work just now. \(failure)") { changes += 1 }
        } else if store.searched == nil {
            NextLibraryPlaceholderRows(metrics: metrics)
        } else if !store.related.isEmpty {
            if store.hits.isEmpty { nothing(shown).padding(.top, 20) }
            NextLibrarySectionHeader(title: "Related")
                .padding(.top, 28)
            ForEach(Array(store.related.enumerated()), id: \.element.id) { index, hit in
                row(hit, note: nil, query: shown, section: "Related", index: store.hits.count + index, metrics)
            }
        } else if store.isRelating {
            if store.hits.isEmpty {
                NextLibraryPlaceholderRows(metrics: metrics, count: 3)
            }
        } else if store.hits.isEmpty, !store.isSearching {
            nothing(shown)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.vertical, 48)
        }
    }

    private func nothing(_ query: String) -> some View {
        Text(filter == .all ? "None of your saves say “\(query)”." : "None of your \(filter.title.lowercased()) say “\(query)”.")
            .font(.system(size: 16))
            .foregroundStyle(Ember.muted)
            .accessibilityIdentifier("next-search-nothing")
    }

    private func row(
        _ hit: NextSearchHit, note: String?, query: String, section: String, index: Int, _ metrics: NextLibraryMetrics
    ) -> some View {
        NextLibraryItemRow(
            row: NextLibraryRow(item: hit.item), metrics: metrics, client: client, cache: cache,
            origin: NextOpenContext(surface: "search", section: section, position: index),
            note: note.map { Self.highlighted($0, query: query) })
            .simultaneousGesture(TapGesture().onEnded { opened(index) })
    }

    /// A note with the searched words picked out; Library's search shows them the same way.
    static func highlighted(_ note: String, query: String) -> AttributedString {
        var line = AttributedString(note)
        for range in NextSearchText.highlights(note, query: query) {
            if let place = Range(range, in: line) {
                line[place].font = .system(size: 14, weight: .semibold)
                line[place].foregroundColor = Ember.ink
            }
        }
        return line
    }

    /// Something found was opened: the search was worth remembering.
    private func opened(_ position: Int?) {
        isFocused = false
        remember()
        if let position { send(activityState.opened(position: position)) }
    }

    private func remember() {
        let data = NextSearchText.remember(query, in: UserDefaults.standard.data(forKey: historyKey) ?? Data())
        UserDefaults.standard.set(data, forKey: historyKey)
        history = NextSearchText.history(data)
    }

    private func send(_ event: NextActivityEvent?) {
        if let event { activity.record(event) }
    }
}

/// Lets a sideways row end softly at the column's edge, short of an iPhone Duo's status bar and
/// tab bar beside it.
private struct NextSearchRailFade: ViewModifier {
    func body(content: Content) -> some View {
        content.mask {
            HStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 20)
            }
        }
    }
}

/// A person or creator found by name: picture and name, opening their page.
private struct NextSearchNameCell: View {
    let name: NextSearchName
    let client: NextAPIClient
    let opened: () -> Void

    private static let side: CGFloat = 68

    var body: some View {
        Group {
            switch name {
            case let .person(person):
                NavigationLink(value: NextPersonRoute(id: person.id, name: person.name)) {
                    cell { NextPersonAvatar(name: person.name, imageURL: person.imageUrl, side: Self.side) }
                }
                .buttonStyle(.nextBookmark)
                .accessibilityHint("Opens \(person.name)'s page")
            case let .creator(creator):
                NextCreatorLink(name: creator.name, seed: creator, imageURL: creator.imageUrl, client: client) {
                    cell {
                        NextLibraryCreatorAvatar(
                            name: creator.name, imageURL: creator.imageUrl,
                            round: NextLibraryCreatorText.isRound(kind: creator.kind, platform: creator.platform),
                            size: Self.side)
                    }
                }
            }
        }
        .simultaneousGesture(TapGesture().onEnded(opened))
    }

    private func cell<Picture: View>(@ViewBuilder picture: () -> Picture) -> some View {
        VStack(spacing: 7) {
            picture()
            Text(name.name)
                .font(.system(size: 14))
                .foregroundStyle(Ember.ink)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .frame(width: Self.side + 14)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The type filter as small chips: the chosen one ink, the rest on the bubble colour.
private struct NextSearchTypeChips: View {
    let filter: NextContentFilter
    let select: (NextContentFilter) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(NextContentFilter.allCases, id: \.self) { item in
                        let selected = item == filter
                        Button {
                            select(item)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(selected ? Ember.accent : Ember.accentText)
                                Text(item.title)
                                    .font(.system(size: 14, weight: .medium))
                            }
                            .padding(.horizontal, 13)
                            .frame(height: 34)
                            .foregroundStyle(selected ? Ember.canvas : Ember.ink)
                            .background(selected ? Ember.ink : Ember.bubble, in: .capsule)
                            .frame(minHeight: 44)
                            .contentShape(.capsule)
                        }
                        .buttonStyle(NextHomePillStyle())
                        .id(item)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("library-filter-\(item.rawValue)")
                    }
                }
                .padding(.horizontal, 2)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .fixedSize(horizontal: false, vertical: true)
            // Clearing the filters goes back to All, which may be scrolled out of view.
            .onChange(of: filter) { _, chosen in
                withAnimation(reduceMotion ? nil : .smooth) { reader.scrollTo(chosen) }
            }
        }
    }
}
