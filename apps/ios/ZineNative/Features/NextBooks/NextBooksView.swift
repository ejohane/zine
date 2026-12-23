import Observation
import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// Your books, read together and sorted into their three lists. One store serves the Library's
/// shelf and the Books page.
@MainActor
@Observable
final class NextBooksStore {
    private(set) var lists = NextBookLists()
    private(set) var loaded = false
    private(set) var failure: String?
    /// Something changed since the last read; read again when shown.
    private(set) var isStale = false

    @ObservationIgnored let client: NextAPIClient
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var fetchedAt: Date?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(client: NextAPIClient) {
        self.client = client
    }

    func observeChanges() {
        guard observer == nil else { return }
        observer = NextItemChange.observe { [weak self] _ in self?.isStale = true }
    }

    func loadIfNeeded() async {
        if !loaded || isStale || fetchedAt.map({ Date().timeIntervalSince($0) > 300 }) ?? true { await load() }
    }

    func load() async {
        generation += 1
        let ticket = generation
        isStale = false
        do {
            let items = try await client.books()
            guard ticket == generation else { return }
            lists = NextBookLists(items)
            fetchedAt = Date()
            failure = nil
            loaded = true
        } catch is CancellationError {
            if ticket == generation { isStale = true }
        } catch {
            guard ticket == generation else { return }
            failure = NextAPIClient.describe(error)
            loaded = true
        }
    }

    /// Moves a book from its menu; nil puts it away.
    func move(_ book: NextOwnBook, to state: NextReadingState?, cache: NextItemCache?) async {
        let client = client
        let id = book.id
        let change = NextItemChange(
            id: id, isOpenSave: state == .want || state == .reading, isWaitingInInbox: false, isSaved: true,
            isArchived: state == nil, isFinished: state == .read)
        await NextLibraryActions.run(change, cache: cache, confirms: state != .read) {
            if let state {
                try await client.setReading(itemID: id, state)
            } else {
                try await client.setArchived(itemID: id, true)
            }
        }
        await load()
    }
}

/// Library, then Books: what you are reading, what you want to read and what you have read, with
/// + to add one by its title. Every cover on the page is the same size.
struct NextBooksView: View {
    let store: NextBooksStore
    let client: NextAPIClient
    let cache: NextItemCache?

    /// Nil shows all three lists.
    @State private var state: NextReadingState?
    @State private var showsAdd = false
    @State private var isVisible = false
    @State private var haptic = NextHomeSelectionHaptic()

    var body: some View {
        GeometryReader { proxy in
            let grid = NextBookGrid(width: proxy.size.width)
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    pills(grid)
                    content(grid)
                }
                .padding(.top, 8)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .refreshable { await store.load() }
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationTitle("Books")
        .navigationBarTitleDisplayMode(.large)
        .zineTabStackPage()
        .toolbarVisibility(.visible, for: .navigationBar)
        .zinePushedDestinationChrome()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add a book", systemImage: "plus") {
                    ActionRowHaptics.play()
                    showsAdd = true
                }
                .accessibilityIdentifier("books-add")
            }
        }
        .tint(Ember.ink)
        .sheet(isPresented: $showsAdd) { NextBookAddSheet(client: client) }
        .onAppear {
            haptic.prepare()
            isVisible = true
            store.observeChanges()
            Task { await store.loadIfNeeded() }
        }
        .onDisappear { isVisible = false }
        .onChange(of: store.isStale) { _, stale in
            if stale, isVisible { Task { await store.load() } }
        }
        .accessibilityIdentifier("books-page")
        .nextScreen("books")
#if DEBUG
        .task { await debugDrive() }
#endif
    }

    /// The lists as pills, scrolling sideways where they do not fit, as Home's: clipped at the
    /// page's sides so none runs under a Duo's side strip, and the chosen one kept in view.
    private func pills(_ grid: NextBookGrid) -> some View {
        let layout = NextHomeLayout(pageWidth: grid.width)
        return ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    NextFilterPill(symbol: "square.grid.2x2", title: "All", selected: state == nil, layout: layout) {
                        select(nil)
                    }
                    .id(Self.pillID(nil))
                    ForEach(NextReadingState.allCases, id: \.self) { item in
                        NextFilterPill(
                            symbol: item == .read ? "checkmark.circle" : item.symbol(filled: false), title: item.title,
                            selected: state == item, layout: layout
                        ) { select(item) }
                            .accessibilityIdentifier("books-filter-\(item.rawValue)")
                            .id(Self.pillID(item))
                    }
                }
                .padding(.horizontal, grid.margin)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .clipShape(NextHomeSidesOnly())
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onChange(of: state) { _, next in
                withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(Self.pillID(next), anchor: .center) }
            }
        }
    }

    private static func pillID(_ state: NextReadingState?) -> String { state?.rawValue ?? "all" }

    private func select(_ next: NextReadingState?) {
        guard next != state else { return }
        haptic.play()
        withAnimation(.easeOut(duration: 0.2)) { state = next }
    }

    @ViewBuilder
    private func content(_ grid: NextBookGrid) -> some View {
        let lists = store.lists
        if !store.loaded {
            placeholders(grid).padding(.horizontal, grid.margin)
        } else if let failure = store.failure, lists.isEmpty {
            note("Your books didn't load. \(failure)", button: "Try again") { Task { await store.load() } }
                .padding(.horizontal, grid.margin)
        } else if lists.isEmpty {
            note("Nothing here yet. Add a book by its title, save a link to one, or pick one out of something you saved.",
                 button: "Add a book") { showsAdd = true }
                .padding(.horizontal, grid.margin)
        } else {
            VStack(alignment: .leading, spacing: 38) {
                switch state {
                case nil:
                    if !lists.reading.isEmpty { reading(lists.reading, grid, title: NextReadingState.reading.title) }
                    if !lists.want.isEmpty { shelf(.want, lists.want, grid) }
                    if !lists.read.isEmpty { shelf(.read, lists.read, grid) }
                case .reading?:
                    if lists.reading.isEmpty { empty(.reading) } else { reading(lists.reading, grid, title: nil) }
                case .want?:
                    if lists.want.isEmpty { empty(.want) } else { covers(lists.want, grid) }
                case .read?:
                    if lists.read.isEmpty { empty(.read) }
                    ForEach(lists.years) { year in
                        VStack(alignment: .leading, spacing: 16) {
                            NextLibrarySectionHeader(title: String(year.year))
                            covers(year.books, grid)
                        }
                    }
                }
            }
            .padding(.horizontal, grid.margin)
        }
    }

    /// What is being read, the cover beside its words.
    private func reading(_ books: [NextOwnBook], _ grid: NextBookGrid, title: String?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let title { NextLibrarySectionHeader(title: title) }
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: grid.gap * 1.5, alignment: .top), count: grid.readingColumns),
                alignment: .leading, spacing: 22
            ) {
                ForEach(books) { book in
                    NextOwnBookLink(book: book, store: store, client: client, cache: cache) {
                        NextBookReadingLabel(book: book, coverWidth: grid.coverWidth)
                    }
                }
            }
        }
    }

    /// Two rows of a list's covers; the whole list is its pill's page.
    private func shelf(_ list: NextReadingState, _ books: [NextOwnBook], _ grid: NextBookGrid) -> some View {
        let limit = grid.columns * 2
        return VStack(alignment: .leading, spacing: 16) {
            NextLibrarySectionHeader(title: list.title) {
                if books.count > limit {
                    Button { select(list) } label: { NextLibrarySeeAllLabel(text: "See all \(books.count)") }
                        .buttonStyle(.nextBookmark)
                }
            }
            covers(Array(books.prefix(limit)), grid)
        }
    }

    private func covers(_ books: [NextOwnBook], _ grid: NextBookGrid) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(grid.coverWidth), spacing: grid.gap, alignment: .top), count: grid.columns),
            alignment: .leading, spacing: 24
        ) {
            ForEach(books) { book in
                NextOwnBookLink(book: book, store: store, client: client, cache: cache) {
                    NextBookCoverLabel(book: book, coverWidth: grid.coverWidth)
                }
            }
        }
    }

    private func empty(_ list: NextReadingState) -> some View {
        let text = switch list {
        case .want: "Nothing waiting to be read."
        case .reading: "You aren't reading anything right now."
        case .read: "Books you finish are kept here, by year."
        }
        return Text(text).font(.system(size: 16)).foregroundStyle(Ember.muted)
    }

    private func note(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(text)
                .font(.system(size: 16))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
            NextBookmarkOutlineButton(title: button, palette: NextLibraryStyle.palette, action: action)
        }
    }

    private func placeholders(_ grid: NextBookGrid) -> some View {
        let size = NextBookCover.size(grid.coverWidth)
        return HStack(spacing: grid.gap) {
            ForEach(0..<grid.columns, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 4).fill(Ember.bubble).frame(width: size.width, height: size.height)
            }
        }
        .accessibilityHidden(true)
    }

#if DEBUG
    /// Screenshot arguments: `-next-books-state <want|reading|read>`, `-next-books-add`.
    private func debugDrive() async {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-next-books-state"), arguments.indices.contains(index + 1) {
            state = NextReadingState(rawValue: arguments[index + 1])
        }
        if arguments.contains("-next-books-add") {
            try? await Task.sleep(for: .seconds(1))
            showsAdd = true
        }
    }
#endif
}

/// A book being read: its cover beside its words.
struct NextBookReadingLabel: View {
    let book: NextOwnBook
    let coverWidth: CGFloat

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            NextBookCover(
                title: book.title, author: book.author, url: NextBookmarkView.https(book.cover), width: coverWidth)
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(3)
                if let author = book.author {
                    Text(author).font(.system(size: 15)).foregroundStyle(Ember.ink).lineLimit(2)
                }
                if let when = book.when {
                    Text(when).font(.system(size: 14)).foregroundStyle(Ember.muted).padding(.top, 4)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A book in a grid: its cover over its title and author.
struct NextBookCoverLabel: View {
    let book: NextOwnBook
    let coverWidth: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NextBookCover(
                title: book.title, author: book.author, url: NextBookmarkView.https(book.cover), width: coverWidth)
            Text(book.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Ember.ink)
                .lineLimit(1)
                .padding(.top, 11)
            Text(book.author ?? " ")
                .font(.system(size: 13))
                .foregroundStyle(Ember.muted)
                .lineLimit(1)
                .padding(.top, 2)
        }
        .frame(width: coverWidth, alignment: .leading)
    }
}

/// One of your books: opens its page; holding it moves it between the lists.
struct NextOwnBookLink<Label: View>: View {
    let book: NextOwnBook
    let store: NextBooksStore
    let client: NextAPIClient
    let cache: NextItemCache?
    @ViewBuilder let label: () -> Label

    var body: some View {
        NavigationLink {
            NextBookmarkView(
                itemID: book.id, item: book.item, client: client, cache: cache, origin: NextOpenContext(surface: "library", section: "Books"))
                .zineTabStackPage()
        } label: {
            label().contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .contextMenu {
            ForEach(NextReadingState.allCases, id: \.self) { state in
                Button(state.title, systemImage: state.symbol(filled: state == book.state)) {
                    if state == .read { ActionRowHaptics.celebrate() }
                    Task { await store.move(book, to: state, cache: cache) }
                }
                .disabled(state == book.state)
            }
            Button("Remove from books", systemImage: "archivebox", role: .destructive) {
                Task { await store.move(book, to: nil, cache: cache) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("books-book")
    }
}

/// The Library page's Books: one row of covers, what you are reading first, and the way in.
struct NextBookShelf: View {
    let store: NextBooksStore
    let width: CGFloat
    let client: NextAPIClient
    let cache: NextItemCache?
    let open: () -> Void

    var body: some View {
        let grid = NextBookGrid(width: width)
        let books = Array(store.lists.shelf.prefix(grid.columns))
        VStack(alignment: .leading, spacing: 14) {
            Button(action: open) {
                NextLibrarySectionHeader(title: "Books") { NextLibrarySeeAllLabel(text: "See all") }
                    .contentShape(.rect)
            }
            .buttonStyle(.nextBookmark)
            .accessibilityIdentifier("library-books")
            if books.isEmpty {
                Text(store.loaded ? "Books you want to read, are reading and have read live here." : " ")
                    .font(.system(size: 16))
                    .foregroundStyle(Ember.muted)
            } else {
                HStack(alignment: .top, spacing: grid.gap) {
                    ForEach(books) { book in
                        NextOwnBookLink(book: book, store: store, client: client, cache: cache) {
                            VStack(alignment: .leading, spacing: 0) {
                                NextBookCover(
                                    title: book.title, author: book.author, url: NextBookmarkView.https(book.cover),
                                    width: grid.coverWidth)
                                Text(book.title)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Ember.ink)
                                    .lineLimit(1)
                                    .padding(.top, 11)
                                Text(book.state.title)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Ember.muted)
                                    .lineLimit(1)
                                    .padding(.top, 2)
                            }
                            .frame(width: grid.coverWidth, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}

/// Finds a book by title or author and puts it on a list.
struct NextBookAddSheet: View {
    let client: NextAPIClient

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var books: [NextBook] = []
    @State private var searched: String?
    @State private var isSearching = false
    @State private var failure: String?
    @State private var adding: Set<String> = []
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(books) { book in
                        NextBookRow(book: book, palette: NextLibraryStyle.palette, isAdding: adding.contains(book.id)) { state in
                            Task { await add(book, state) }
                        }
                    }
                    if let failure {
                        message(failure)
                    } else if books.isEmpty, isSearching {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else if books.isEmpty, let searched {
                        message("No book found for “\(searched)”.")
                    } else if books.isEmpty {
                        message("Search by title or author. Hold a book to say you are reading it, or have read it.")
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Ember.canvas.ignoresSafeArea())
            .navigationTitle("Add a book")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Title or author")
            .searchFocused($focused)
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(Ember.ink)
        .onAppear {
            focused = true
#if DEBUG
            if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-next-books-search"),
               ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
                text = ProcessInfo.processInfo.arguments[index + 1]
            }
#endif
        }
        .task(id: text) { await search() }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16))
            .foregroundStyle(Ember.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
    }

    private func search() async {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        failure = nil
        guard query.count >= 2 else {
            books = []
            searched = nil
            isSearching = false
            return
        }
        // Waits for a pause in the typing: the next letter cancels this one.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        isSearching = true
        defer { if !Task.isCancelled { isSearching = false } }
        do {
            let found = try await client.searchBooks(query)
            guard !Task.isCancelled else { return }
            books = found
            searched = query
        } catch {
            guard !Task.isCancelled else { return }
            books = []
            failure = "Search didn't work. \(NextAPIClient.describe(error))"
        }
    }

    private func add(_ book: NextBook, _ state: NextReadingState) async {
        guard adding.insert(book.id).inserted else { return }
        defer { adding.remove(book.id) }
        let feedback = UINotificationFeedbackGenerator()
        do {
            let saved = try await client.saveBook(id: book.id, state: state)
            if let index = books.firstIndex(where: { $0.id == book.id }) {
                books[index].itemId = saved.itemId
                books[index].state = saved.state
            }
            if state != .read { feedback.notificationOccurred(.success) }
            NextItemChange(
                id: saved.itemId, isOpenSave: saved.state != .read, isWaitingInInbox: false, isSaved: true,
                isFinished: saved.state == .read).post()
        } catch {
            feedback.notificationOccurred(.warning)
            failure = "That book wasn't added. \(NextAPIClient.describe(error))"
        }
    }
}
