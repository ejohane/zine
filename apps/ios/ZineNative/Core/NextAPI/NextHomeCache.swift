import Foundation

/// New Home's last answers from `/v1`, kept on disk per signed-in user so Home draws its cards in
/// the first frame it appears and refreshes behind them: `/v1/home`, the inbox's first page and
/// each filter's first page of open saves, as the bytes the server sent (seven small files).
///
/// - Where: `Library/Caches/app.zine.native.next-home/v<version>/<user>/`. Caches, not
///   Application Support: everything here can be read again from the server, it should not go into
///   device backups, and the system may purge it under storage pressure (Home then loads as on
///   first launch). Another user's folder, and any older format's, is deleted when a cache opens.
/// - Reads: all files are read, decoded and laid out (`NextHomeFeed.page`) on a background queue as
///   soon as the cache is made (at sign-in, before Home's first frame); `snapshot(for:)` waits for
///   that only if it has not finished yet.
/// - Writes: atomic, on the same serial queue, in the order they were asked for.
/// - Changes: an item that stops being an open save (finished, archived) or stops waiting in the
///   inbox is taken out of the cached answers the moment `NextItemChange` is posted, in memory at
///   once and on disk right after, so neither this launch nor the next shows it again. Callers also
///   pass the ids they dropped from an answer (`excluding`), so an answer that was already on its
///   way when the change landed is stored without them.
/// - Signing out deletes every user's folder (`signOut`).
final class NextHomeCache: @unchecked Sendable {
    /// One cached answer.
    enum Entry: Hashable, Sendable, CaseIterable {
        case home, inbox
        case saves(NextContentFilter)

        static var allCases: [Entry] { [.home, .inbox] + NextContentFilter.allCases.map(Entry.saves) }

        var fileName: String {
            switch self {
            case .home: "home.json"
            case .inbox: "inbox.json"
            case let .saves(filter): "saves-\(filter.rawValue).json"
            }
        }
    }

    /// A filter's page as last seen: the answers it is made of and its elements, laid out.
    struct Snapshot: Sendable {
        var home: NextHome?
        var saves: NextItemPage
        var inbox: NextItemPage?
        var elements: [NextHomeElement]
        /// When the oldest of its answers was stored.
        var savedAt: Date
    }

    /// Bumped when what is stored changes shape: older folders are then deleted unread.
    static let version = 1
    /// An answer larger than this is not kept (a page of 30 items is far smaller).
    static let maximumBytes = 4 << 20

    static var defaultRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "app.zine.native.next-home", directoryHint: .isDirectory)
    }

    let userID: String
    let root: URL
    let directory: URL

    private struct Stored {
        var data: Data
        var savedAt: Date
        var home: NextHome?
        var page: NextItemPage?
    }

    private let queue = DispatchQueue(label: "app.zine.native.next-home-cache", qos: .userInitiated)
    private let lock = NSLock()
    private var stored: [Entry: Stored] = [:]
    /// Elements laid out when the files were read, valid while `revision` is unchanged.
    private var prepared: [NextContentFilter: [NextHomeElement]] = [:]
    private var preparedRevision = -1
    private var revision = 0
    private var loaded = false
    private var disabled = false
    private var observer: NSObjectProtocol?
    private let changes: NotificationCenter

    init(userID: String, root: URL = NextHomeCache.defaultRoot, changes: NotificationCenter = .default) {
        self.userID = userID
        self.root = root
        self.changes = changes
        let key = userID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "unknown-user"
        directory = root.appending(path: "v\(Self.version)", directoryHint: .isDirectory)
            .appending(path: key, directoryHint: .isDirectory)
        queue.async { self.readAll() }
        // On the main thread, before the bookmark page's post returns.
        observer = NextItemChange.observe(changes) { [weak self] change in self?.apply(change) }
    }

    deinit {
        if let observer { changes.removeObserver(observer) }
    }

    // MARK: Reading

    /// The cached page for `filter`, or nil when its saves were never stored. Waits for the first
    /// read of the files if it is still running (it starts when the cache is made).
    func snapshot(for filter: NextContentFilter) -> Snapshot? {
        waitForRead()
        return lock.withLock {
            guard !disabled, let saves = stored[.saves(filter)]?.page else { return nil }
            let home = filter == .all ? stored[.home]?.home : nil
            let inbox = filter == .all ? stored[.inbox]?.page : nil
            let dates = [stored[.saves(filter)]?.savedAt] + (filter == .all ? [stored[.home]?.savedAt, stored[.inbox]?.savedAt] : [])
            let elements = preparedRevision == revision ? prepared[filter] : nil
            return Snapshot(
                home: home, saves: saves, inbox: inbox,
                elements: elements ?? Self.layout(filter, home: home, saves: saves, inbox: inbox),
                savedAt: dates.compactMap { $0 }.min() ?? .distantPast)
        }
    }

    private static func layout(
        _ filter: NextContentFilter, home: NextHome?, saves: NextItemPage, inbox: NextItemPage?
    ) -> [NextHomeElement] {
        NextHomeFeed.page(home: home, saves: saves.items, inbox: NextHomeFeed.inboxRail(inbox?.items ?? []), filter: filter)
    }

    /// On the queue: reads every file, decodes it, lays out every filter's page, and deletes other
    /// users' and older formats' folders.
    private func readAll() {
        removeOthers()
        var read: [Entry: Stored] = [:]
        for entry in Entry.allCases {
            let url = directory.appending(path: entry.fileName)
            guard let data = try? Data(contentsOf: url) else { continue }
            let savedAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let decoder = JSONDecoder()
            switch entry {
            case .home:
                guard let home = try? decoder.decode(NextHome.self, from: data) else { try? FileManager.default.removeItem(at: url); continue }
                read[entry] = Stored(data: data, savedAt: savedAt, home: home)
            case .inbox, .saves:
                guard let page = try? decoder.decode(NextItemPage.self, from: data) else { try? FileManager.default.removeItem(at: url); continue }
                read[entry] = Stored(data: data, savedAt: savedAt, page: page)
            }
        }
        var layouts: [NextContentFilter: [NextHomeElement]] = [:]
        for filter in NextContentFilter.allCases {
            guard let saves = read[.saves(filter)]?.page else { continue }
            layouts[filter] = filter == .all
                ? Self.layout(filter, home: read[.home]?.home, saves: saves, inbox: read[.inbox]?.page)
                : Self.layout(filter, home: nil, saves: saves, inbox: nil)
        }
        lock.withLock {
            // Every store and change waits for this read (`waitForRead`), so nothing is newer.
            stored = read
            prepared = layouts
            preparedRevision = revision
            loaded = true
        }
    }

    /// Blocks until the first read of the files has finished; at once when it has.
    private func waitForRead() {
        if !lock.withLock({ loaded }) { queue.sync {} }
    }

    private func removeOthers() {
        let manager = FileManager.default
        let versionFolder = directory.deletingLastPathComponent()
        for url in (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        where url.lastPathComponent != versionFolder.lastPathComponent {
            try? manager.removeItem(at: url)
        }
        for url in (try? manager.contentsOfDirectory(at: versionFolder, includingPropertiesForKeys: nil)) ?? []
        where url.lastPathComponent != directory.lastPathComponent {
            try? manager.removeItem(at: url)
        }
    }

    // MARK: Writing

    /// Keeps `/v1/home` as accepted: `home` is the answer as Home shows it, `data` the bytes it
    /// came in, `excluding` the ids Home dropped from it.
    func store(home: NextHome, data: Data, excluding: Set<String> = []) {
        store(.home, Stored(data: data, savedAt: Date(), home: home), excluding: excluding)
    }

    /// Keeps a first page of saves or of the inbox as accepted.
    func store(_ entry: Entry, page: NextItemPage, data: Data, excluding: Set<String> = []) {
        guard entry != .home else { return }
        store(entry, Stored(data: data, savedAt: Date(), page: page), excluding: excluding)
    }

    private func store(_ entry: Entry, _ value: Stored, excluding: Set<String>) {
        guard value.data.count <= Self.maximumBytes else { return }
        waitForRead()
        let accepted: Bool = lock.withLock {
            guard !disabled else { return false }
            stored[entry] = value
            revision += 1
            return true
        }
        guard accepted else { return }
        let url = directory.appending(path: entry.fileName)
        queue.async { [self] in
            var data = value.data
            if !excluding.isEmpty, let trimmed = Self.removing(excluding, from: data, entry: entry) { data = trimmed }
            // Whatever is in memory now is what the disk should hold: a change applied since this
            // write was asked for has already trimmed it there.
            let current: Data? = lock.withLock {
                guard !disabled else { return nil }
                if stored[entry]?.data == value.data { stored[entry]?.data = data }
                return stored[entry]?.data
            }
            guard let current else { return }
            write(current, to: url)
        }
    }

    private func write(_ data: Data, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            // Home still loads from the network; the cache only saves the wait.
        }
    }

    /// Takes a changed item out of every cached answer it no longer belongs in.
    func apply(_ change: NextItemChange) {
        waitForRead()
        var touched: [Entry] = []
        lock.withLock {
            guard !disabled else { return }
            for (entry, value) in stored {
                let leaves = entry == .inbox ? !change.isWaitingInInbox : !change.isOpenSave
                guard leaves else { continue }
                var value = value
                var removed = false
                if var home = value.home {
                    for index in home.sections.indices where home.sections[index].cards.contains(where: { $0.id == change.id }) {
                        home.sections[index].cards.removeAll { $0.id == change.id }
                        removed = true
                    }
                    value.home = home
                }
                if var page = value.page, page.items.contains(where: { $0.id == change.id }) {
                    page.items.removeAll { $0.id == change.id }
                    value.page = page
                    removed = true
                }
                guard removed else { continue }
                stored[entry] = value
                touched.append(entry)
            }
            if !touched.isEmpty { revision += 1 }
        }
        guard !touched.isEmpty else { return }
        queue.async { [self] in
            for entry in touched {
                let data: Data? = lock.withLock { disabled ? nil : stored[entry]?.data }
                guard let data, let trimmed = Self.removing([change.id], from: data, entry: entry) else { continue }
                lock.withLock { if stored[entry]?.data == data { stored[entry]?.data = trimmed } }
                write(trimmed, to: directory.appending(path: entry.fileName))
            }
        }
    }

    /// The answer's bytes without the given items, every other field as the server sent it.
    static func removing(_ ids: Set<String>, from data: Data, entry: Entry) -> Data? {
        guard var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let keep = { (value: Any) -> Bool in
            guard let id = (value as? [String: Any])?["id"] as? String else { return true }
            return !ids.contains(id)
        }
        switch entry {
        case .home:
            guard let sections = object["sections"] as? [[String: Any]] else { return nil }
            object["sections"] = sections.map { section in
                var section = section
                if let cards = section["cards"] as? [Any] { section["cards"] = cards.filter(keep) }
                return section
            }
        case .inbox, .saves:
            guard let items = object["items"] as? [Any] else { return nil }
            object["items"] = items.filter(keep)
        }
        return try? JSONSerialization.data(withJSONObject: object)
    }

    /// Waits until every write asked for so far is on disk (for tests).
    func flush() {
        queue.sync {}
    }

    /// Stops using this cache: nothing more is read or written.
    func disable() {
        lock.withLock {
            disabled = true
            stored = [:]
            prepared = [:]
        }
    }

    // MARK: One per user

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var current: NextHomeCache?

    /// The cache of the signed-in user, made (and its files read) on first use. A different user,
    /// or another root, gets a new one; the previous one stops.
    static func shared(for userID: String, root: URL = defaultRoot) -> NextHomeCache {
        registryLock.withLock {
            if let current, current.userID == userID, current.root == root { return current }
            current?.disable()
            let cache = NextHomeCache(userID: userID, root: root)
            current = cache
            return cache
        }
    }

    /// Signing out: forgets the cache in memory and deletes every user's files.
    static func signOut(root: URL = defaultRoot) {
        let cache: NextHomeCache? = registryLock.withLock {
            defer { current = nil }
            return current
        }
        cache?.disable()
        // After the cache's queued work, so no write lands once the folder is gone.
        cache?.flush()
        try? FileManager.default.removeItem(at: root)
    }
}
