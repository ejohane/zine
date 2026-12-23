import Foundation

/// What the bookmark page knows about items and their creators' other items, for one signed-in
/// user, so a page opens on what was last seen (no visible wait) and then reads it again quietly.
///
/// - Memory: a bounded LRU of item details and of "More from" lists (by creator and service).
/// - Disk: the most recently used part, as one JSON file under Caches per user, written a moment
///   after a change and removed on sign-out (`removeAll`). Read back when the cache is created.
/// - Changes win: a change the user just made (bookmark, finished, archive) is written here at
///   once (`changeStarted`), and a read that was already on its way, or that answers while the
///   change is still being sent, can never put the old state back (`accept`).
/// - Prefetch: `prefetch(ids:using:)` warms details at low priority, a few at a time, cancelling
///   the previous batch. **Entry point for Home**: call it with the ids of the cards likely to be
///   opened next (the first screen, or the cards near the viewport after a scroll settles), e.g.
///   `NextItemCache.forUser(userID).prefetch(ids: visibleIDs, using: client)`; call
///   `cancelPrefetch()` when Home goes away. Cards already known and fresh are skipped.
@MainActor
final class NextItemCache {
    /// A point in the cache's history: every read takes one when it starts, every change when it
    /// is made. A read older than a change to the same item loses to the change.
    typealias Stamp = UInt64

    struct Limits: Sendable {
        var items = 300
        var siblingLists = 60
        var diskItems = 150
        var diskSiblingLists = 30
        /// At most this many details are fetched per `prefetch` call…
        var prefetchBatch = 6
        /// …this many at a time.
        var prefetchConcurrency = 2
        /// A detail read this recently is not prefetched again.
        var freshFor: TimeInterval = 120
        /// How long after a change the disk file is written.
        var saveDelay: Duration = .seconds(1)
    }

    /// An item as the cache holds it. `isComplete` is false for a preview built from a Home card
    /// (no chapters, people or notes): good enough to draw the top of the page, not the rest.
    struct Entry: Equatable, Sendable {
        var item: NextItem
        var isComplete: Bool
        var readAt: Date
    }

    let userID: String
    let limits: Limits
    private let fileURL: URL?

    private var items: [String: Entry] = [:]
    private var lists: [String: (pages: NextSiblingPages, readAt: Date)] = [:]
    private var used: [String: UInt64] = [:]
    private var listUsed: [String: UInt64] = [:]
    private var useCounter: UInt64 = 0
    private var clock: Stamp = 0
    /// The latest user change per item id.
    private var changedAt: [String: Stamp] = [:]
    /// Changes still on their way to the server, per item id.
    private var pending: [String: Int] = [:]
    private var prefetchTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    /// Bumped by `removeAll`, so a disk read that finishes later is dropped.
    private var generation = 0
    private let disk = DispatchQueue(label: "app.zine.native.next-item-cache", qos: .utility)
    private var loading: Task<Void, Never>?

    // MARK: Per user

    private static var current: NextItemCache?

    /// The cache of the signed-in user, made on first use (reading what an earlier launch kept).
    /// Only one user's cache is kept in memory; another user's stays on disk until they sign out.
    static func forUser(_ userID: String) -> NextItemCache {
        if let current, current.userID == userID { return current }
        let cache = NextItemCache(userID: userID, directory: defaultDirectory)
        current = cache
        return cache
    }

    /// Clears the user's cache in memory and on disk (sign-out).
    static func signOut(userID: String) {
        if let current, current.userID == userID {
            current.removeAll()
            self.current = nil
        } else {
            let url = defaultDirectory.map { fileURL(in: $0, userID: userID) }
            if let url { try? FileManager.default.removeItem(at: url) }
        }
    }

    static var defaultDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appending(path: "ZineNative/NextItems", directoryHint: .isDirectory)
    }

    private static func fileURL(in directory: URL, userID: String) -> URL {
        let safe = userID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "unknown-user"
        return directory.appending(path: "\(safe).json")
    }

    /// `directory` nil keeps everything in memory (tests, fixtures).
    init(userID: String, directory: URL?, limits: Limits = Limits()) {
        self.userID = userID
        self.limits = limits
        fileURL = directory.map { Self.fileURL(in: $0, userID: userID) }
        loadFromDisk()
    }

    // MARK: Reading

    /// The item as last seen, or nil.
    func entry(_ id: String) -> Entry? {
        guard let entry = items[id] else { return nil }
        touch(id)
        return entry
    }

    func item(_ id: String) -> NextItem? { entry(id)?.item }

    /// The creator's lists as last seen, or nil.
    func siblings(creator: String, platform: String) -> NextSiblingPages? {
        let key = Self.listKey(creator, platform)
        guard let entry = lists[key] else { return nil }
        useCounter += 1
        listUsed[key] = useCounter
        return entry.pages
    }

    /// Take one when a read starts, and hand it back to `accept` with the answer.
    func beginRead() -> Stamp {
        clock += 1
        return clock
    }

    /// A read's answer. Returns what to show: the answer, except that a change the user made to
    /// this item after the read started, or that is still being sent, keeps its status, archive
    /// and finished state. The result is kept (as complete when `isComplete`).
    @discardableResult
    func accept(_ read: NextItem, readAt stamp: Stamp, asked id: String? = nil, isComplete: Bool = true) -> NextItem {
        var shown = read
        for key in Set([read.id, id ?? read.id]) where isStale(key, stamp) {
            if let mine = items[key]?.item { Self.overlay(mine, on: &shown) }
        }
        store(shown, isComplete: isComplete)
        return shown
    }

    /// The lists' answer: adjusted for changes made since the read started (an item the user
    /// just finished moves to Finished), kept, and its items kept as details too.
    @discardableResult
    func acceptSiblings(
        _ pages: NextSiblingPages, creator: String, platform: String, readAt stamp: Stamp
    ) -> NextSiblingPages {
        var adjusted = pages
        for item in pages.saved + pages.feed + pages.finished where isStale(item.id, stamp) {
            if let mine = items[item.id]?.item { adjusted = adjusted.applying(mine) }
        }
        let key = Self.listKey(creator, platform)
        lists[key] = (adjusted, Date())
        useCounter += 1
        listUsed[key] = useCounter
        for item in adjusted.saved + adjusted.feed + adjusted.finished where !isStale(item.id, stamp) {
            store(item, isComplete: true)
        }
        trim()
        scheduleSave()
        return adjusted
    }

    // MARK: Changes

    /// The user changed the item (the page shows it already): keep it at once, ahead of any read
    /// on its way, until `changeFinished`.
    func changeStarted(_ item: NextItem, isComplete: Bool) {
        pending[item.id, default: 0] += 1
        applyChange(item, isComplete: isComplete)
    }

    /// The change has landed (`item` as the server now has it) or failed (`item` as the page shows
    /// it again). Nil leaves the entry as it is.
    func changeFinished(_ id: String, item: NextItem?, isComplete: Bool) {
        pending[id] = max(0, (pending[id] ?? 0) - 1)
        if pending[id] == 0 { pending[id] = nil }
        if let item { applyChange(item, isComplete: isComplete) }
    }

    /// Something changed this item without the page knowing its new state (a sibling saved or
    /// finished from a list): forget it, and let no read from before this moment bring it back.
    func invalidate(_ id: String) {
        clock += 1
        changedAt[id] = clock
        items[id] = nil
        used[id] = nil
        scheduleSave()
    }

    /// The item is gone (403, 404, 410).
    func remove(_ id: String) {
        invalidate(id)
        for (key, entry) in lists {
            let pages = entry.pages
            let kept = NextSiblingPages(
                saved: pages.saved.filter { $0.id != id }, feed: pages.feed.filter { $0.id != id },
                finished: pages.finished.filter { $0.id != id })
            if kept != pages { lists[key] = (kept, entry.readAt) }
        }
    }

    /// Everything, in memory and on disk (sign-out).
    func removeAll() {
        generation += 1
        cancelPrefetch()
        loading?.cancel()
        saveTask?.cancel()
        items = [:]
        lists = [:]
        used = [:]
        listUsed = [:]
        changedAt = [:]
        pending = [:]
        if let fileURL { disk.async { try? FileManager.default.removeItem(at: fileURL) } }
    }

    // MARK: Prefetch

    /// Reads, at low priority, the details of up to `limits.prefetchBatch` of `ids` that are not
    /// known and fresh, `limits.prefetchConcurrency` at a time, in the order given. A new call
    /// cancels the previous batch. Returns the task, for tests.
    @discardableResult
    func prefetch(ids: [String], using client: NextAPIClient) -> Task<Void, Never>? {
        cancelPrefetch()
        var seen = Set<String>()
        let now = Date()
        let wanted = ids.filter { id in
            guard seen.insert(id).inserted, pending[id] == nil else { return false }
            guard let entry = items[id] else { return true }
            return !entry.isComplete || now.timeIntervalSince(entry.readAt) > limits.freshFor
        }.prefix(limits.prefetchBatch)
        guard !wanted.isEmpty else { return nil }
        let queue = Array(wanted)
        let width = max(1, limits.prefetchConcurrency)
        let task = Task(priority: .utility) { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for lane in 0..<width {
                    group.addTask(priority: .utility) { @MainActor [weak self] in
                        var index = lane
                        while index < queue.count, !Task.isCancelled {
                            guard let stamp = self?.beginRead() else { return }
                            let id = queue[index]
                            if let item = try? await client.item(id: id), !Task.isCancelled {
                                self?.accept(item, readAt: stamp, asked: id)
                            }
                            index += width
                        }
                    }
                }
            }
        }
        prefetchTask = task
        return task
    }

    func cancelPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    // MARK: Disk

    /// Waits for the disk read started at creation (tests).
    func waitUntilLoaded() async {
        await loading?.value
    }

    /// Writes what is due now instead of after the delay (tests, and going to the background).
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        write()
    }

    /// Waits until every write and delete asked for so far is on disk (tests).
    func waitForDisk() async {
        let queue = disk
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in queue.async { done.resume() } }
    }

    // MARK: Private

    private struct Snapshot: Codable {
        struct Item: Codable { var item: NextItem; var isComplete: Bool; var readAt: Date }
        struct List: Codable { var key: String; var pages: NextSiblingPages; var readAt: Date }
        var version = 1
        var items: [Item]
        var lists: [List]
    }

    private static func listKey(_ creator: String, _ platform: String) -> String {
        creator + "\u{1F}" + platform
    }

    /// Whether a read that started at `stamp` is older than a change to `id`, or a change is
    /// still being sent.
    private func isStale(_ id: String, _ stamp: Stamp) -> Bool {
        pending[id] != nil || (changedAt[id] ?? 0) > stamp
    }

    /// The state the user set, over a read that does not know it yet.
    private static func overlay(_ mine: NextItem, on read: inout NextItem) {
        read.status = mine.status
        read.archived = mine.archived
        read.progress.completedAt = mine.progress.completedAt
        read.progress.startedAt = mine.progress.startedAt
    }

    private func applyChange(_ item: NextItem, isComplete: Bool) {
        clock += 1
        changedAt[item.id] = clock
        // A preview stays a preview, and a complete entry keeps its detail under the change.
        var kept = item
        var complete = isComplete
        if !isComplete, let existing = items[item.id], existing.isComplete {
            kept = existing.item
            Self.overlay(item, on: &kept)
            complete = true
        }
        store(kept, isComplete: complete)
        for (key, entry) in lists {
            let moved = entry.pages.applying(kept)
            if moved != entry.pages { lists[key] = (moved, entry.readAt) }
        }
        scheduleSave()
    }

    private func store(_ item: NextItem, isComplete: Bool) {
        // Never replace a complete detail with a preview.
        if !isComplete, items[item.id]?.isComplete == true { return }
        items[item.id] = Entry(item: item, isComplete: isComplete, readAt: Date())
        touch(item.id)
        trim()
        scheduleSave()
    }

    private func touch(_ id: String) {
        useCounter += 1
        used[id] = useCounter
    }

    /// Drops the least recently used tenth once over a limit.
    private func trim() {
        if items.count > limits.items {
            let drop = items.count - limits.items + max(1, limits.items / 10)
            for id in items.keys.sorted(by: { (used[$0] ?? 0) < (used[$1] ?? 0) }).prefix(drop)
            where pending[id] == nil {
                items[id] = nil
                used[id] = nil
            }
        }
        if lists.count > limits.siblingLists {
            let drop = lists.count - limits.siblingLists + max(1, limits.siblingLists / 10)
            for key in lists.keys.sorted(by: { (listUsed[$0] ?? 0) < (listUsed[$1] ?? 0) }).prefix(drop) {
                lists[key] = nil
                listUsed[key] = nil
            }
        }
    }

    private func scheduleSave() {
        guard fileURL != nil, saveTask == nil else { return }
        let delay = limits.saveDelay
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.saveTask = nil
            self?.write()
        }
    }

    private func write() {
        guard let fileURL else { return }
        let recent = items.keys.sorted { (used[$0] ?? 0) > (used[$1] ?? 0) }.prefix(limits.diskItems)
        let recentLists = lists.keys.sorted { (listUsed[$0] ?? 0) > (listUsed[$1] ?? 0) }
            .prefix(limits.diskSiblingLists)
        let snapshot = Snapshot(
            items: recent.compactMap { id in
                items[id].map { Snapshot.Item(item: $0.item, isComplete: $0.isComplete, readAt: $0.readAt) }
            },
            lists: recentLists.compactMap { key in
                lists[key].map { Snapshot.List(key: key, pages: $0.pages, readAt: $0.readAt) }
            })
        // Encoded and written off the main thread, in order with `removeAll`'s delete.
        disk.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    private func loadFromDisk() {
        guard let fileURL else { return }
        let generation = generation
        let queue = disk
        loading = Task { [weak self] in
            let snapshot: Snapshot? = await withCheckedContinuation { continuation in
                queue.async {
                    let data = try? Data(contentsOf: fileURL)
                    continuation.resume(returning: data.flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) })
                }
            }
            guard let self, let snapshot, snapshot.version == 1, generation == self.generation else { return }
            self.merge(snapshot)
        }
    }

    /// What the disk had, under anything read or changed since launch.
    private func merge(_ snapshot: Snapshot) {
        // Counted as used before anything touched since launch.
        for stored in snapshot.items where items[stored.item.id] == nil && changedAt[stored.item.id] == nil {
            items[stored.item.id] = Entry(item: stored.item, isComplete: stored.isComplete, readAt: stored.readAt)
            used[stored.item.id] = 0
        }
        for stored in snapshot.lists where lists[stored.key] == nil {
            lists[stored.key] = (stored.pages, stored.readAt)
            listUsed[stored.key] = 0
        }
        trim()
    }
}
