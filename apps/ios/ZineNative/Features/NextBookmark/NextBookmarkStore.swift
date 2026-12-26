import Foundation
import Observation

/// The bookmark page on the new API: one item, its creator's other items, and the bookmark and
/// finished toggles. Mirrors `apps/next-web/src/BookmarkPage.tsx` and the item loading and
/// `quietChange` in `LiveApp.tsx`.
@MainActor
@Observable
final class NextBookmarkStore {
    enum Phase: Equatable {
        case idle, loading, loaded
        case failed(String)
        /// The item no longer exists or is no longer yours (403, 404 or 410).
        case gone
    }

    enum Toggle: Hashable, Sendable { case bookmarked, finished, reading }

    /// One change of the item's state, as its button asks for it.
    private enum Change: Sendable {
        case bookmarked(Bool)
        case finished(Bool)
        /// A book's state; nil takes it off your books.
        case reading(NextReadingState?)

        var key: Toggle {
            switch self {
            case .bookmarked: .bookmarked
            case .finished: .finished
            case .reading: .reading
            }
        }
    }

    private(set) var phase = Phase.idle
    /// The item's id; follows the server when the item has been merged into another.
    private(set) var itemID: String
    private(set) var item: NextItem?
    /// Whether `item` is the whole item (read from the server, or kept from an earlier read)
    /// rather than the preview a Home card hands over, which lacks chapters, people and notes.
    private(set) var hasDetail: Bool
    /// Saves by the same creator on the same service, not finished and not archived.
    private(set) var savedSiblings: [NextItem] = []
    /// What waits in the inbox from the same creator.
    private(set) var feedSiblings: [NextItem] = []
    private(set) var finishedSiblings: [NextItem] = []
    /// Whether the three lists above have an answer (possibly empty). False while loading, and
    /// when the item has no creator or platform to look for.
    private(set) var siblingsLoaded = false
    /// The People tab's people who make the creator or whom the item names, so the people row
    /// opens their pages. Empty until read, and when the read fails.
    private(set) var people: [NextPersonSummary] = []
    /// Who something written is shown as being by, read with `people`.
    private(set) var byline: NextByline?
    /// What `people` was last asked for: the creator and the names.
    @ObservationIgnored private var peopleKey: String?
    /// What the toggles show while their change is on its way; nil once the last one lands.
    private(set) var shownBookmarked: Bool?
    private(set) var shownFinished: Bool?
    /// A book's state while it is on its way; `.some(nil)` while it is being taken off.
    private(set) var shownReading: NextReadingState??
    /// The books this save names, or for a book the saves it came from. Read by `loadBooks`.
    private(set) var books = NextItemBooks()
    /// For a book: the others named by the newest save it came from.
    private(set) var booksBeside: [NextBook] = []
    @ObservationIgnored private var booksKey: String?
    /// Books being added, by catalogue id.
    private(set) var addingBooks: Set<String> = []
    /// The latest change or refresh that failed, in words for the page.
    private(set) var failure: String?
    /// The latest sibling action or note that succeeded, in words for the page.
    private(set) var notice: String?
    private(set) var isSavingNote = false
    /// A sibling action or note is on its way; others wait (the web's `busy` lock).
    private(set) var isWorking = false
    /// The follow of the blog the item is from; nil while it is not followed, or not known yet.
    private(set) var siteFollow: NextCreatorSubscription?
    /// Bumped by each read or change of `siteFollow`, so an answer older than a tap is dropped.
    @ObservationIgnored private var siteFollowTicket = 0

    private let client: NextAPIClient
    /// Where items and lists are kept between visits; nil keeps nothing.
    private let cache: NextItemCache?
    /// Where landed changes are announced (`NextItemChange`).
    private let changes: NotificationCenter
    /// Bumped by each load so only the newest one sets the phase.
    private var generation = 0
    /// Every read of the item takes a ticket; an answer older than one already shown is dropped.
    /// A change that lands takes one too, so no read sent before it can undo it.
    private var fetchTicket = 0
    private var appliedTicket = 0
    private var siblingGeneration = 0
    /// What the sibling lists were last asked for: item id, creator and platform.
    private var siblingKey: String?
    private var waiting: [Toggle: Int] = [:]
    private var queue: Task<Void, Never>?
    /// The item as the server last had it, by a read or a change that landed while this page was
    /// open. A toggle works out its change from it instead of reading the item first.
    @ObservationIgnored private var serverItem: NextItem?
    /// The item's read on its way, which a toggle tapped meanwhile waits for instead of sending
    /// another.
    @ObservationIgnored private var itemRead: Task<Result<NextItem, Error>, Never>?
    /// Bumped by every change of what the layout is made from.
    private var layoutVersion = 0
    @ObservationIgnored private var layoutMemo: (version: Int, layout: NextBookmarkLayout)?

    /// `item`, when given, shows at once; `isPreview` says it is only what a Home card knew. An
    /// item `cache` knows from an earlier visit is shown in preference to a preview, and the
    /// creator's lists it knows show at once too. Everything is read again by `load`.
    init(
        itemID: String, item: NextItem? = nil, isPreview: Bool = false, client: NextAPIClient,
        cache: NextItemCache? = nil, changes: NotificationCenter = .default
    ) {
        self.itemID = itemID
        self.client = client
        self.cache = cache
        self.changes = changes
        if let known = cache?.entry(itemID), known.isComplete || item == nil || isPreview {
            self.item = known.item
            hasDetail = known.isComplete
        } else {
            self.item = item
            hasDetail = item != nil && !isPreview
        }
        if self.item != nil { phase = .loaded }
        if let item = self.item, let creator = item.creatorName, let platform = item.content.platform,
           !platform.isEmpty, let pages = cache?.siblings(creator: creator, platform: platform) {
            setSiblings(Self.matching(pages, creator: creator))
            siblingKey = currentSiblingKey
        }
    }

    var isBookmarked: Bool {
        if let shownReading { return shownReading != nil }
        return shownBookmarked ?? item.map(NextBookmarkChange.isBookmarked) ?? false
    }
    var isFinished: Bool {
        if let shownReading { return shownReading == .read }
        return shownFinished ?? (item?.progress.completedAt != nil)
    }
    var isBook: Bool { item.map { NextBookmarkText.kindOf($0.content.type) == .book } ?? false }
    /// A book's state as the page shows it; nil while it is not one of your books.
    var readingState: NextReadingState? { shownReading ?? item.flatMap(NextReadingState.of) }
    /// Only a save (or something being bookmarked) can be marked finished.
    var canFinish: Bool { item != nil && phase != .gone && (item?.status == "saved" || isBookmarked) }
    var hasPendingChanges: Bool { waiting.values.contains { $0 > 0 } }
    /// The cache this page reads from, for the pages it opens.
    var itemCache: NextItemCache? { cache }

    /// What the page draws from the item and the lists, worked out once per change of either.
    var layout: NextBookmarkLayout? {
        let version = layoutVersion
        guard let item else { return nil }
        if let layoutMemo, layoutMemo.version == version { return layoutMemo.layout }
        let start = NextPerf.isLogging ? NextPerf.now() : 0
        let made = NextBookmarkLayout(
            item: item, isFinished: isFinished, siblingsLoaded: siblingsLoaded, saved: savedSiblings,
            feed: feedSiblings, finished: finishedSiblings, people: people, byline: byline, books: books, booksBeside: booksBeside)
        // `-next-perf-log`: each time the layout is worked out, and what it costs.
        if NextPerf.isLogging {
            NextPerf.event("bookmark.layout", ms: NextPerf.now() - start, detail: "siblings=\(made.everythingCount)")
        }
        layoutMemo = (version, made)
        return made
    }

    // MARK: Loading

    /// Shows what is already known at once, then reads the item and, at the same time when its
    /// creator is known already, its creator's other items.
    func load() async {
        generation += 1
        let ticket = generation
        if item == nil { phase = .loading }
        // A shown item (preview, kept or preloaded) already names its creator, so the lists need
        // not wait for the item.
        let early: Task<Void, Never>? = currentSiblingKey == nil ? nil : Task { await self.loadSiblings() }
        let earlyPeople: Task<Void, Never>? = item == nil ? nil : Task { await self.loadPeople() }
        let result = await fetchItem(itemID)
        await early?.value
        await earlyPeople?.value
        guard ticket == generation else { return }
        switch result {
        case .success:
            phase = .loaded
        case let .failure(error):
            if Self.isGone(error) {
                markGone()
                return
            }
            if item == nil {
                phase = .failed(Self.message(error))
                return
            }
            failure = Self.message(error)
            phase = .loaded
        }
        if siblingKey != currentSiblingKey { await loadSiblings() }
        // The whole item names more people than a preview did.
        await loadPeople()
    }

    /// Reads who in the People tab makes the item's creator or is named by it, unless that was
    /// already asked for. A failure leaves the row as it was: it stands without links.
    func loadPeople() async {
        guard let item else { return }
        let creator = item.creatorName
        let names = (item.content.entities ?? []).filter { $0.kind == "person" }.map(\.name)
        // Something written may be on its author's own site or someone else's: only the API can say.
        let written = NextBookmarkText.kindOf(item.content.type) == .article ? itemID : nil
        let key = ([creator ?? ""] + names).joined(separator: "\u{1F}")
        guard key != peopleKey, creator != nil || !names.isEmpty || written != nil else { return }
        peopleKey = key
        // The row as last seen, until the answer.
        if let kept = client.keptPeople(making: creator, named: names, item: written) {
            people = kept.people
            byline = kept.byline
            layoutVersion += 1
        }
        guard let found = try? await client.people(making: creator, named: names, item: written), peopleKey == key else {
            if peopleKey == key { peopleKey = nil }
            return
        }
        people = found.people
        byline = found.byline
        layoutVersion += 1
    }

    /// Reads the creator's other items again. Skipped without a creator or platform; a failure
    /// leaves the lists empty (or as an earlier visit left them), as the page stands without them.
    func loadSiblings() async {
        siblingGeneration += 1
        let ticket = siblingGeneration
        let key = currentSiblingKey
        siblingKey = key
        guard key != nil, let creator = item?.creatorName, let platform = item?.content.platform else {
            setSiblings(nil)
            return
        }
        let stamp = cache?.beginRead()
        do {
            var pages = try await client.siblings(creator: creator, platform: platform)
            guard ticket == siblingGeneration else { return }
            if let cache, let stamp {
                pages = cache.acceptSiblings(pages, creator: creator, platform: platform, readAt: stamp)
            }
            setSiblings(Self.matching(pages, creator: creator))
        } catch {
            guard ticket == siblingGeneration else { return }
            if !siblingsLoaded { setSiblings(NextSiblingPages(saved: [], feed: [], finished: [])) }
        }
    }

    /// Warms the details of the first rows of "More from", so opening one is instant. Rows that
    /// came with their list are known already, so this usually sends nothing.
    func prefetchSiblings() {
        guard let cache, let layout else { return }
        cache.prefetch(ids: layout.short.flatMap(\.rows).map(\.id), using: client)
    }

    /// An API without the creator filter would return everything; keep only matches.
    private static func matching(_ pages: NextSiblingPages, creator: String) -> NextSiblingPages {
        let matching = { (items: [NextItem]) in items.filter { $0.creatorName == creator } }
        return NextSiblingPages(saved: matching(pages.saved), feed: matching(pages.feed), finished: matching(pages.finished))
    }

    // MARK: Toggles

    /// Turns the bookmark on or off. The toggle shows the new state at once; changes run one at a
    /// time and in order. The returned task finishes when this change has landed or failed.
    @discardableResult
    func setBookmarked(_ on: Bool) -> Task<Void, Never>? {
        if isBook, let item { return setReading(on ? NextReadingState(progress: item.progress) : nil) }
        return perform(.bookmarked(on))
    }

    /// Marks the item finished or not. Only allowed when `canFinish`.
    @discardableResult
    func setFinished(_ on: Bool) -> Task<Void, Never>? {
        guard canFinish else { return nil }
        if isBook { return setReading(on ? .read : .reading) }
        return perform(.finished(on))
    }

    /// Puts a book in one of its three states, saving it first when it was not kept; nil takes it
    /// off your books (it goes to the archive, with its dates).
    @discardableResult
    func setReading(_ state: NextReadingState?) -> Task<Void, Never>? {
        guard isBook else { return nil }
        return perform(.reading(state))
    }

    /// What a tap on one stop of the reading control does: go there, or one step back from it.
    func tapReading(_ stop: NextReadingState) {
        let current = readingState
        setReading(current == stop ? stop.stepBack(wasStarted: item?.progress.startedAt != nil) : stop)
    }

    /// The book was opened in a reading app: one waiting to be read is now being read. A book that
    /// was read, or is not kept, stays as it is.
    func openedToRead() {
        if readingState == .want { setReading(.reading) }
    }

    /// Waits until every toggle change tapped so far has landed or failed.
    func waitForPendingChanges() async {
        await queue?.value
    }

    private func perform(_ change: Change) -> Task<Void, Never>? {
        let key = change.key
        guard let item, phase != .gone else { return nil }
        let id = item.id
        failure = nil
        // `-next-perf-log`: tap to toggle drawn, and tap to the server's confirmation.
        NextPerf.begin("bookmark.toggle.ui", detail: "\(change)")
        NextPerf.begin("bookmark.toggle.server", detail: "\(change)")
        setShown(change)
        NextPerf.endAfterFrame("bookmark.toggle.ui")
        // Kept at once, so a page opened again meanwhile shows the change, and no read already on
        // its way can put the old state back.
        cache?.changeStarted(shownItem(item), isComplete: hasDetail)
        waiting[key, default: 0] += 1
        let previous = queue
        let task = Task {
            await previous?.value
            await self.land(change, id)
        }
        queue = task
        return task
    }

    /// Works out the change from the item as the server last had it (reading it first only when
    /// the page has no such copy, or waiting for the read already on its way), so a toggle tapped
    /// twice quickly acts on what the first change left, and sends it only when it differs. Once
    /// the last queued change has landed the item is read again, quietly. A change that landed is
    /// never reported as failed: if that read fails, the page keeps the change it knows the
    /// server made instead of going back to what was there before.
    private func land(_ change: Change, _ id: String) async {
        let key = change.key
        var problem: String?
        var landed: NextItem?
        do {
            var current = try await baseForChange(id)
            switch change {
            case let .bookmarked(on):
                if let patch = NextBookmarkChange.change(current, on: on) {
                    try await client.patchItem(id: current.id, patch)
                    NextBookmarkChange.apply(patch, to: &current)
                }
            case let .finished(on):
                if (current.progress.completedAt != nil) != on {
                    try await client.setCompleted(itemID: current.id, on)
                    current.progress.completedAt = on ? Self.timestamp() : nil
                }
            case let .reading(state):
                if let patch = NextBookmarkChange.change(current, on: state != nil) {
                    try await client.patchItem(id: current.id, patch)
                    NextBookmarkChange.apply(patch, to: &current)
                    // Known from here on, whatever becomes of the second half.
                    fetchTicket += 1
                    show(current, ticket: fetchTicket)
                }
                if let state, NextReadingState(progress: current.progress) != state {
                    try await client.setReading(itemID: current.id, state)
                    current.progress = state.applied(to: current.progress, at: Self.timestamp())
                }
            }
            landed = current
            fetchTicket += 1
            show(current, ticket: fetchTicket)
        } catch {
            if Self.isGone(error) { markGone() }
            problem = Self.message(error)
        }
        NextPerf.end("bookmark.toggle.server", detail: problem == nil ? "ok" : "failed")
        // A failure resets the count, so changes queued before it may land below zero; clamp.
        waiting[key] = max(0, (waiting[key] ?? 0) - 1)
        if problem != nil { waiting[key] = 0 }
        if (waiting[key] ?? 0) == 0 { clearShown(key) }
        if let problem { failure = problem }
        // The cache now holds what the server has, or (after a failure) what the page shows again.
        cache?.changeFinished(id, item: landed ?? item.map(shownItem), isComplete: hasDetail)
        if let landed {
            // Home drops the card at once if the item is no longer an open save.
            NextItemChange(landed).post(to: changes)
            if !hasPendingChanges { _ = await fetchItem(landed.id, orShow: landed) }
        }
    }

    /// What a change starts from: the page's own copy from the server, else the read already on
    /// its way, else a new read.
    private func baseForChange(_ id: String) async throws -> NextItem {
        if let serverItem { return serverItem }
        if let itemRead, case let .success(value) = await itemRead.value { return serverItem ?? value }
        let value = try await client.item(id: id)
        if serverItem == nil { serverItem = value }
        return serverItem ?? value
    }

    /// The item as the page shows it, toggles on their way included.
    private func shownItem(_ item: NextItem) -> NextItem {
        var shown = item
        if let on = shownBookmarked, let patch = NextBookmarkChange.change(shown, on: on) {
            NextBookmarkChange.apply(patch, to: &shown)
        }
        if let on = shownFinished, (shown.progress.completedAt != nil) != on {
            shown.progress.completedAt = on ? Self.timestamp() : nil
        }
        if let state = shownReading {
            if let patch = NextBookmarkChange.change(shown, on: state != nil) {
                NextBookmarkChange.apply(patch, to: &shown)
            }
            if let state { shown.progress = state.applied(to: shown.progress, at: Self.timestamp()) }
        }
        return shown
    }

    private func setShown(_ change: Change) {
        switch change {
        case let .bookmarked(on): shownBookmarked = on
        case let .finished(on):
            shownFinished = on
            layoutVersion += 1
        case let .reading(state):
            shownReading = .some(state)
            layoutVersion += 1
        }
    }

    private func clearShown(_ key: Toggle) {
        switch key {
        case .bookmarked: shownBookmarked = nil
        case .finished:
            shownFinished = nil
            layoutVersion += 1
        case .reading:
            shownReading = nil
            layoutVersion += 1
        }
    }

    // MARK: Books

    /// Reads the books this save names (or, for a book, where it came from and what was named
    /// beside it), once per item. The page asks after it has shown, since the server may have to
    /// read the save first; a failure or an older server leaves the page without them.
    func loadBooks() async {
        let id = itemID
        guard phase == .loaded, booksKey != id else { return }
        booksKey = id
        guard let found = try? await client.itemBooks(id: id) else {
            if booksKey == id { booksKey = nil }
            return
        }
        guard booksKey == id, phase != .gone else { return }
        books = found
        layoutVersion += 1
        guard isBook, let source = found.from.first,
              let named = try? await client.itemBooks(id: source.itemId), booksKey == id
        else { return }
        booksBeside = named.books.filter { $0.itemId != id }
        layoutVersion += 1
    }

    /// Adds a named book to your books, or moves it, remembering the save that named it.
    @discardableResult
    func addBook(_ book: NextBook, _ state: NextReadingState) async -> Bool {
        guard phase != .gone, addingBooks.insert(book.id).inserted else { return false }
        defer { addingBooks.remove(book.id) }
        failure = nil
        let from = isBook ? books.from.first?.itemId : itemID
        do {
            let saved = try await client.saveBook(id: book.id, state: state, from: from)
            func moved(_ list: [NextBook]) -> [NextBook] {
                list.map {
                    guard $0.id == book.id else { return $0 }
                    var copy = $0
                    copy.itemId = saved.itemId
                    copy.state = saved.state
                    return copy
                }
            }
            books.books = moved(books.books)
            booksBeside = moved(booksBeside)
            layoutVersion += 1
            cache?.invalidate(saved.itemId)
            NextItemChange(
                id: saved.itemId, isOpenSave: saved.state != .read, isWaitingInInbox: false, isSaved: true,
                isFinished: saved.state == .read).post(to: changes)
            return true
        } catch {
            failure = Self.message(error)
            return false
        }
    }

    // MARK: Sibling actions and notes

    /// Saves a sibling from the inbox, then reads the lists again.
    @discardableResult
    func saveSibling(id: String) async -> Bool {
        let client = client
        guard await act({ try await client.setStatusSaved(itemID: id) }, success: "Saved to your Zine.") else {
            return false
        }
        NextItemChange(id: id, isOpenSave: true, isWaitingInInbox: false).post(to: changes)
        cache?.invalidate(id)
        await loadSiblings()
        return true
    }

    /// Marks a saved sibling finished, then reads the lists again.
    @discardableResult
    func finishSibling(id: String) async -> Bool {
        let client = client
        guard await act({ try await client.setCompleted(itemID: id, true) }, success: "Marked as finished.") else {
            return false
        }
        NextItemChange(id: id, isOpenSave: false, isWaitingInInbox: false).post(to: changes)
        cache?.invalidate(id)
        await loadSiblings()
        return true
    }

    /// Adds a note of your own to the item, then reads the item again so the note shows.
    /// Returns false for an empty note or a failure (then `failure` says why). Once the note is
    /// saved, a failed read only delays showing it: it is not reported as failed, so it is not
    /// sent twice.
    @discardableResult
    func addNote(_ text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, item != nil, phase != .gone, !isWorking else { return false }
        let client = client
        let id = itemID
        isSavingNote = true
        defer { isSavingNote = false }
        let saved = await act({
            try await client.addNote(itemID: id, text: text)
            if case let .failure(error) = await self.fetchItem(id), Self.isGone(error) { throw error }
        }, success: "Note saved to Zine.", isPageItem: true)
        return saved
    }

    func clearMessages() {
        failure = nil
        notice = nil
    }

    /// The client the page reads through, for the reader it opens.
    var apiClient: NextAPIClient { client }

    /// Deletes the item for good (`DELETE /v1/items/{id}`), then shows the page as gone and tells
    /// the pages behind it to drop the card. Returns false on a failure (`failure` says why).
    @discardableResult
    func deleteItem() async -> Bool {
        guard item != nil, phase != .gone, !isWorking else { return false }
        let id = itemID
        isWorking = true
        defer { isWorking = false }
        failure = nil
        do {
            try await client.deleteItem(itemID: id)
        } catch where !Self.isGone(error) {
            failure = Self.message(error)
            return false
        } catch {}
        NextItemChange(id: id, isOpenSave: false, isWaitingInInbox: false, isSaved: false).post(to: changes)
        markGone()
        return true
    }

    /// The blog this item's post is from, when it can be followed (`NextBookmarkPage.followableSite`).
    var followableSite: String? {
        guard let content = item?.content else { return nil }
        return NextBookmarkPage.followableSite(platform: content.platform, type: content.type, url: content.url)
    }

    /// Reads whether the blog is followed, for the More menu. A failure or an older server leaves
    /// what is known.
    func loadSiteFollow() async {
        guard followableSite != nil, let url = item?.content.url, !isWorking else { return }
        siteFollowTicket += 1
        let ticket = siteFollowTicket
        do {
            let found = try await client.siteFollow(url: url)
            if ticket == siteFollowTicket { siteFollow = found }
        } catch {}
    }

    /// The More menu's tap: follows the blog, or unfollows it. Returns the line shown for it.
    @discardableResult
    func toggleSiteFollow() async -> String? {
        siteFollow == nil ? await followSite() : await unfollowSite()
    }

    private func unfollowSite() async -> String? {
        guard let follow = siteFollow, let site = followableSite, phase != .gone, !isWorking else { return nil }
        siteFollowTicket += 1
        let client = client
        if await act({ try await client.unsubscribe(id: follow.id) }, success: NextBookmarkPage.unfollowSiteMessage(site)) {
            siteFollow = nil
        }
        return notice ?? failure
    }

    /// Follows the blog the post is from: the server finds its feed from the post's page
    /// (`POST /v1/sources/follow`). Returns the line shown for it, in `notice` or `failure`.
    @discardableResult
    func followSite() async -> String? {
        guard let url = item?.content.url, let site = followableSite, phase != .gone, !isWorking else { return nil }
        siteFollowTicket += 1
        isWorking = true
        defer { isWorking = false }
        failure = nil
        notice = nil
        do {
            let result = try await client.followSources(urls: [url])
            if let outcome = result.results?.first, let id = outcome.subscriptionId {
                siteFollow = NextCreatorSubscription(id: id, sourceId: outcome.sourceId, createdAt: nil)
            }
            let message = NextBookmarkPage.followSiteMessage(result, site: site)
            if result.followed == 0 && result.already == 0 { failure = message } else { notice = message }
            return message
        } catch {
            failure = Self.message(error)
            return failure
        }
    }

    private func act(
        _ operation: () async throws -> Void, success: String, isPageItem: Bool = false
    ) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        failure = nil
        notice = nil
        do {
            try await operation()
            notice = success
            return true
        } catch {
            failure = Self.message(error)
            if isPageItem, Self.isGone(error) { markGone() }
            return false
        }
    }

    // MARK: Helpers

    private var currentSiblingKey: String? {
        guard let item, let creator = item.creatorName, let platform = item.content.platform, !platform.isEmpty
        else { return nil }
        return [item.id, creator, platform].joined(separator: "\u{1F}")
    }

    /// Reads the item and shows it unless a newer read (or a change that landed) has already been
    /// shown. When the read fails (other than gone), `fallback`, if given, is shown in its place:
    /// what the item is known to be after a change that landed.
    @discardableResult
    private func fetchItem(_ id: String, orShow fallback: NextItem? = nil) async -> Result<NextItem, Error> {
        fetchTicket += 1
        let ticket = fetchTicket
        let stamp = cache?.beginRead()
        let client = client
        let read = Task { () -> Result<NextItem, Error> in
            do { return .success(try await client.item(id: id)) } catch { return .failure(error) }
        }
        itemRead = read
        let result = await read.value
        if itemRead == read { itemRead = nil }
        switch result {
        case let .success(value):
            // A change made since the read started keeps its state over the answer.
            let shown = cache.map { $0.accept(value, readAt: stamp ?? 0, asked: id) } ?? value
            show(shown, server: value, ticket: ticket)
        case let .failure(error):
            if let fallback, !Self.isGone(error) { show(fallback, ticket: ticket) }
        }
        return result
    }

    /// `server` is what the server answered, when `value` is shown in its place.
    private func show(_ value: NextItem, server: NextItem? = nil, ticket: Int) {
        guard ticket > appliedTicket, phase != .gone else { return }
        appliedTicket = ticket
        item = value
        serverItem = server ?? value
        hasDetail = true
        layoutVersion += 1
        // An id merged into another item answers with that item: follow it.
        if value.id != itemID { itemID = value.id }
    }

    /// Now, as the API writes times (`2026-12-03T10:00:00.000Z`).
    private static func timestamp() -> String {
        NextBookmarkFormatters.zonedFractional.string(from: Date())
    }

    private func setSiblings(_ pages: NextSiblingPages?) {
        savedSiblings = pages?.saved ?? []
        feedSiblings = pages?.feed ?? []
        finishedSiblings = pages?.finished ?? []
        siblingsLoaded = pages != nil
        layoutVersion += 1
    }

    private func markGone() {
        generation += 1
        siblingGeneration += 1
        phase = .gone
        cache?.remove(itemID)
        item = nil
        serverItem = nil
        setSiblings(nil)
        shownBookmarked = nil
        shownFinished = nil
        shownReading = nil
    }

    static func isGone(_ error: Error) -> Bool {
        if case let NextAPIError.service(status, _, _, _) = error { return [403, 404, 410].contains(status) }
        return false
    }

    /// The words the web uses for a failed request (`message` in `live-api.ts`).
    static func message(_ error: Error) -> String {
        switch error as? NextAPIError {
        case let .service(status, _, message, requestID):
            if status == 401 { return "Your session has ended. Sign out and sign in again." }
            if status == 429 { return "Zine is receiving too many requests. Your saves are safe; try again shortly." }
            return message + (requestID.map { " · Reference \($0)" } ?? "")
        case .missingSession, .token, .invalidResponse:
            return (error as? NextAPIError)?.errorDescription ?? "Changes could not be saved."
        case .transport, nil:
            return "Could not reach Zine. Check your connection and try again."
        }
    }
}
