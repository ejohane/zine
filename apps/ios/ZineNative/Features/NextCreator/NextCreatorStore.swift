import Foundation
import Observation

/// The creator page on the new API (docs/design/creator-library/SPEC.md, "Creator page"): the
/// creator's record, their three lists (new in the inbox, open saves, finished), follow and
/// unfollow, the rows' actions, and the creators sharing their top topic. Words and ordering come
/// from `NextCreatorPage` and `NextCreatorRows`.
@MainActor
@Observable
final class NextCreatorStore {
    enum Phase: Equatable {
        case idle, loading, loaded
        case failed(String)
        /// Nothing of theirs is left in your Zine.
        case gone
    }

    enum List: Hashable, CaseIterable, Sendable { case new, saved, finished }

    let name: String
    private(set) var phase = Phase.idle
    private(set) var record: NextCreatorRecord?
    /// What the hero and the list draw from the record, worked out once per change of it.
    private(set) var page: NextCreatorPage?
    private(set) var new: [NextItem] = []
    private(set) var saved: [NextItem] = []
    private(set) var finished: [NextItem] = []
    /// The list as drawn, worked out once per change of the three lists.
    private(set) var rows = NextCreatorRows(new: [], saved: [], finished: [])
    /// Whether the three lists have an answer (possibly empty).
    private(set) var listsLoaded = false
    /// "Show all N" was tapped: every row shows, and further pages are read.
    private(set) var showingAll = false
    private(set) var isPaging = false
    /// The publication their articles come from, when it differs from them ("Margins").
    private(set) var publication: String?
    private(set) var topics: [String] = []
    /// What the follow button shows while its change is on its way.
    private(set) var isFollowBusy = false
    /// The latest action that failed, in words for the page.
    private(set) var failure: String?
    /// The latest row action that succeeded.
    private(set) var notice: String?
    /// Other creators sharing the top topic, once read (`loadRelated`).
    private(set) var related: [NextCreatorRecord] = []
    private(set) var relatedTopic: String?
    private var relatedLoaded = false

    private let client: NextAPIClient
    private let cache: NextItemCache?
    private let changes: NotificationCenter
    private var cursors: [List: String] = [:]
    private var generation = 0
    @ObservationIgnored private var observer: NextCreatorObserver?
    /// True while this page posts a change, so it does not react to its own.
    @ObservationIgnored private var posting = false
    @ObservationIgnored private var reload: Task<Void, Never>?

    /// The first page of each list.
    static let firstPage = 30

    init(
        name: String, seed: NextCreatorRecord? = nil, imageURL: String? = nil, client: NextAPIClient,
        cache: NextItemCache? = nil, changes: NotificationCenter = .default
    ) {
        self.name = name
        self.client = client
        self.cache = cache
        self.changes = changes
        if let seed {
            setRecord(seed)
        } else if let imageURL {
            // Only the picture is known: enough for the hero's first frame.
            setRecord(NextCreatorRecord(name: name, imageUrl: imageURL), provisional: true)
        }
        let token = NextItemChange.observe(changes) { [weak self] change in
            self?.received(change)
        }
        observer = NextCreatorObserver(center: changes, token: token)
    }

    /// The cache the pages this page opens read from.
    var itemCache: NextItemCache? { cache }

    /// How many rows "Show all" shows: everything of theirs in the inbox, open or finished.
    var totalCount: Int {
        guard let record else { return rows.count }
        let counts = record.counts
        return max(rows.count, counts.inbox + counts.saved + counts.finished)
    }

    var hasMore: Bool { totalCount > rows.shortCount }

    /// The groups the list draws.
    var shownGroups: [NextCreatorRowGroup] { showingAll ? rows.everything : rows.short }

    /// The item the loud pill opens.
    var latest: NextItem? { NextCreatorPage.latest(new: new, saved: saved, finished: finished) }

    /// Every item the page has, for topics, Information and search.
    var allItems: [NextItem] { new + saved + finished }

    @ObservationIgnored private var provisional = false

    // MARK: Loading

    /// Reads the record and the three lists at the same time.
    func load() async {
        generation += 1
        let ticket = generation
        if record == nil || provisional { phase = .loading }
        failure = nil
        let client = client
        let name = name
        async let lists = readLists(limit: Self.firstPage)
        async let fetched = Result { try await client.creatorOrDerived(named: name) }
        let (listResult, recordResult) = await (lists, fetched)
        guard ticket == generation else { return }
        switch listResult {
        case let .success(value):
            apply(value)
        case let .failure(error):
            if !listsLoaded {
                phase = .failed(NextBookmarkStore.message(error))
                return
            }
            failure = NextBookmarkStore.message(error)
        }
        switch recordResult {
        case let .success(found?):
            setRecord(found)
        case .success(nil):
            // No record: work one out from the lists, else nothing of theirs remains.
            if let derived = NextLibraryDerivation.creator(named: name, from: allItems) {
                setRecord(derived)
            } else {
                phase = .gone
                return
            }
        case let .failure(error):
            if record == nil || provisional {
                if let derived = NextLibraryDerivation.creator(named: name, from: allItems) {
                    var derived = derived
                    derived.imageUrl = derived.imageUrl ?? record?.imageUrl
                    setRecord(derived)
                } else {
                    phase = .failed(NextBookmarkStore.message(error))
                    return
                }
            } else {
                failure = NextBookmarkStore.message(error)
            }
        }
        phase = .loaded
    }

    private struct Lists {
        var new: NextItemPage
        var saved: NextItemPage
        var finished: NextItemPage
    }

    private func readLists(limit: Int) async -> Result<Lists, Error> {
        let client = client
        let name = name
        do {
            async let new = client.items(NextItemQuery(status: "received", archived: false, creator: name, limit: limit))
            async let saved = client.items(NextItemQuery(archived: false, completed: false, creator: name, limit: limit))
            async let finished = client.items(NextItemQuery(completed: true, creator: name, limit: limit))
            return .success(try await Lists(new: new, saved: saved, finished: finished))
        } catch {
            return .failure(error)
        }
    }

    private func apply(_ lists: Lists) {
        // An API without the creator filter would return everything; keep only theirs.
        let mine = { (items: [NextItem]) in items.filter { $0.creatorName == self.name } }
        new = mine(lists.new.items)
        saved = mine(lists.saved.items)
        finished = mine(lists.finished.items)
        cursors = [:]
        cursors[.new] = lists.new.nextCursor
        cursors[.saved] = lists.saved.nextCursor
        cursors[.finished] = lists.finished.nextCursor
        listsLoaded = true
        listsChanged()
        if showingAll { Task { await pageRest() } }
    }

    /// "Show all N": shows every row and reads the rest of each list. Tapped again, the short list.
    func toggleShowAll() {
        showingAll.toggle()
        if showingAll { Task { await pageRest() } }
    }

    /// Reads the remaining pages of each list (up to a few hundred items).
    private func pageRest() async {
        guard !isPaging else { return }
        isPaging = true
        defer { isPaging = false }
        let ticket = generation
        let base: [List: NextItemQuery] = [
            .new: NextItemQuery(status: "received", archived: false, creator: name, limit: NextAPIClient.maxPageSize),
            .saved: NextItemQuery(archived: false, completed: false, creator: name, limit: NextAPIClient.maxPageSize),
            .finished: NextItemQuery(completed: true, creator: name, limit: NextAPIClient.maxPageSize),
        ]
        for list in List.allCases {
            var rounds = 0
            while let cursor = cursors[list], rounds < 5 {
                rounds += 1
                guard let page = try? await client.items(base[list]!.next(cursor)), ticket == generation else { return }
                let more = page.items.filter { $0.creatorName == name }
                switch list {
                case .new: new += more
                case .saved: saved += more
                case .finished: finished += more
                }
                cursors[list] = page.items.isEmpty ? nil : page.nextCursor
                listsChanged()
            }
        }
    }

    private func listsChanged() {
        rows = NextCreatorRows(new: new, saved: saved, finished: finished)
        topics = NextCreatorPage.topics(allItems)
        if publication == nil || page?.kind == .publication {
            publication = NextCreatorPage.publication(allItems, creator: name)
        }
    }

    private func setRecord(_ value: NextCreatorRecord, provisional: Bool = false) {
        var value = value
        // A record without a picture keeps the one the opener knew.
        if value.imageUrl == nil { value.imageUrl = record?.imageUrl }
        record = value
        page = NextCreatorPage(record: value)
        self.provisional = provisional
    }

    // MARK: Following

    /// Follows or unfollows at once (with the opener's haptic), rolling back and saying so if the
    /// server refuses.
    func toggleFollow() async {
        guard let record, let page, page.canFollow, !isFollowBusy else { return }
        failure = nil
        isFollowBusy = true
        defer { isFollowBusy = false }
        let before = record
        if let subscription = record.subscription {
            var changed = record
            changed.subscription = nil
            setRecord(changed)
            do {
                try await client.unsubscribe(id: subscription.id)
            } catch {
                rollBack(to: before, "Couldn't unfollow \(name). Try again.")
            }
        } else {
            guard let url = record.url else { return }
            var changed = record
            changed.subscription = NextCreatorSubscription(
                id: "", sourceId: nil, createdAt: NextBookmarkFormatters.zonedFractional.string(from: Date()))
            setRecord(changed)
            do {
                let created = try await client.follow(profileURL: url)
                guard var now = self.record, now.subscription != nil else { return }
                now.subscription = NextCreatorSubscription(
                    id: created.id, sourceId: created.sourceId,
                    createdAt: created.createdAt ?? now.subscription?.createdAt)
                setRecord(now)
            } catch {
                rollBack(to: before, "Couldn't follow \(name). Try again.")
            }
        }
    }

    private func rollBack(to record: NextCreatorRecord, _ message: String) {
        setRecord(record)
        failure = message
        ActionRowHaptics.play(style: .light)
    }

    // MARK: Row actions

    /// Saves an item from the inbox: it moves from New to Saved.
    func save(_ item: NextItem) async {
        let client = client
        await act(item, "Saved to your Zine.", { try await client.setStatusSaved(itemID: item.id) }) { item in
            item.status = "saved"
            item.archived = false
            item.savedAt = item.savedAt ?? NextBookmarkFormatters.zonedFractional.string(from: Date())
        }
    }

    /// Marks a save finished, or not: it moves between Saved and Finished.
    func setFinished(_ item: NextItem, _ on: Bool) async {
        let client = client
        await act(item, on ? "Marked as finished." : "Back in your saves.", {
            try await client.setCompleted(itemID: item.id, on)
        }) { item in
            item.progress.completedAt = on ? NextBookmarkFormatters.zonedFractional.string(from: Date()) : nil
        }
    }

    /// Archives an item: it leaves the list.
    func archive(_ item: NextItem) async {
        let client = client
        await act(item, "Archived.", { try await client.setArchived(itemID: item.id, true) }) { item in
            item.archived = true
        }
    }

    private func act(
        _ item: NextItem, _ success: String, _ operation: () async throws -> Void, change: (inout NextItem) -> Void
    ) async {
        failure = nil
        notice = nil
        var changed = item
        change(&changed)
        let before = (new, saved, finished)
        place(changed)
        do {
            try await operation()
            notice = success
            cache?.invalidate(item.id)
            posting = true
            NextItemChange(changed).post(to: changes)
            posting = false
        } catch {
            (new, saved, finished) = before
            listsChanged()
            failure = NextBookmarkStore.message(error)
        }
    }

    /// Puts an item in the list its state belongs to (or none), newest first where it lands.
    private func place(_ item: NextItem) {
        new.removeAll { $0.id == item.id }
        saved.removeAll { $0.id == item.id }
        finished.removeAll { $0.id == item.id }
        if item.isWaitingInInbox {
            new.insert(item, at: 0)
        } else if item.status == "saved" && item.progress.completedAt != nil {
            finished.insert(item, at: 0)
        } else if item.isOpenSave {
            saved.insert(item, at: 0)
        }
        listsChanged()
    }

    /// A change made elsewhere (the bookmark page) to one of the rows: read the lists again, a
    /// moment later so several changes make one read.
    private func received(_ change: NextItemChange) {
        guard !posting, allItems.contains(where: { $0.id == change.id }) else { return }
        reload?.cancel()
        reload = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            let ticket = generation
            if case let .success(lists) = await readLists(limit: max(Self.firstPage, rows.count)), ticket == generation {
                apply(lists)
            }
        }
    }

    // MARK: Related creators

    /// Reads, once, the other creators in your library sharing their top topic.
    func loadRelated() async {
        guard !relatedLoaded, let topic = topics.first else { return }
        relatedLoaded = true
        let client = client
        async let recent = try? client.items(NextItemQuery(limit: NextAPIClient.maxPageSize))
        async let creators = try? client.creatorsOrDerived(sort: .count, limit: 100)
        let (items, list) = await (recent, creators)
        let names = NextCreatorPage.related(topic: topic, items: items?.items ?? [], excluding: name)
        guard !names.isEmpty else { return }
        let known = Dictionary((list?.creators ?? []).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let fromItems = items?.items ?? []
        related = names.map { known[$0] ?? NextLibraryDerivation.creator(named: $0, from: fromItems) ?? NextCreatorRecord(name: $0) }
        relatedTopic = topic
    }

    // MARK: Search

    /// Searches this creator's saves.
    func search(_ text: String) async throws -> [NextItem] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return try await client.search(trimmed, creator: name).items
    }

    func clearMessages() {
        failure = nil
        notice = nil
    }
}

/// Stops listening when the page's store goes.
private final class NextCreatorObserver {
    let center: NotificationCenter
    let token: NSObjectProtocol

    init(center: NotificationCenter, token: NSObjectProtocol) {
        self.center = center
        self.token = token
    }

    deinit { center.removeObserver(token) }
}
