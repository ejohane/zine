import CryptoKit
import Foundation

/// The People tab's last answers from `/v1/people`, kept on disk per signed-in user, so the tab,
/// a person's page and a bookmark's people row open on what was last seen and refresh behind it.
/// Works as `NextHomeCache` does: the bytes the server sent, under Caches, one user at a time,
/// deleted on sign-out.
///
/// - The tab's own answers (`tab`) are read and decoded off the main thread as soon as the cache is
///   made; everything else is read when asked for.
/// - Persons and people rows are bounded: past `maximumOthers` files, the oldest go when the cache
///   is made.
final class NextPeopleCache: @unchecked Sendable {
    enum Key: Hashable, Sendable {
        case overview, lately, suggestions
        case person(String)
        /// A bookmark's people row: what it asked for (creator, names and, for something written, the item).
        case row(String)

        static let tab: [Key] = [.overview, .lately, .suggestions]

        var fileName: String {
            switch self {
            case .overview: "overview.json"
            case .lately: "lately.json"
            case .suggestions: "suggestions.json"
            case let .person(id): "person-\(Self.digest(id)).json"
            case let .row(asked): "row-\(Self.digest(asked)).json"
            }
        }

        private static func digest(_ value: String) -> String {
            SHA256.hash(data: Data(value.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        }
    }

    /// Bumped when what is stored changes shape: older folders are then deleted unread.
    static let version = 1
    static let maximumBytes = 1 << 20
    static let maximumOthers = 200

    static var defaultRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "app.zine.native.next-people", directoryHint: .isDirectory)
    }

    let userID: String
    let root: URL
    let directory: URL

    private let queue = DispatchQueue(label: "app.zine.native.next-people-cache", qos: .userInitiated)
    private let lock = NSLock()
    /// Answers already decoded, by key.
    private var decoded: [Key: any Sendable] = [:]
    /// Keys known to have no file, so views made again and again do not look for it each time.
    private var missing: Set<Key> = []
    private var disabled = false

    init(userID: String, root: URL = NextPeopleCache.defaultRoot) {
        self.userID = userID
        self.root = root
        let key = userID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "unknown-user"
        directory = root.appending(path: "v\(Self.version)", directoryHint: .isDirectory)
            .appending(path: key, directoryHint: .isDirectory)
        queue.async { [self] in
            removeOthers()
            read(.overview, as: NextPeopleOverview.self)
            read(.lately, as: NextLatelyPage.self)
            read(.suggestions, as: NextPeopleSuggestions.self)
            trim()
        }
    }

    // MARK: Reading

    /// The answer as last seen, or nil. Waits for reads and writes under way.
    func value<T: Decodable & Sendable>(_ key: Key, as type: T.Type) -> T? {
        let (known, absent) = lock.withLock { (disabled ? nil : decoded[key] as? T, disabled || missing.contains(key)) }
        if known != nil || absent { return known }
        return queue.sync {
            read(key, as: type)
            return lock.withLock { disabled ? nil : decoded[key] as? T }
        }
    }

    /// On the queue: reads and decodes one file, unless a newer answer is already in memory.
    private func read<T: Decodable & Sendable>(_ key: Key, as type: T.Type) {
        guard lock.withLock({ !disabled && decoded[key] == nil }) else { return }
        let url = directory.appending(path: key.fileName)
        guard let data = try? Data(contentsOf: url) else {
            lock.withLock { if decoded[key] == nil { missing.insert(key) } }
            return
        }
        guard let value = try? JSONDecoder().decode(type, from: data) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        lock.withLock { if !disabled, decoded[key] == nil { decoded[key] = value } }
    }

    // MARK: Writing

    func store<T: Sendable>(_ key: Key, _ answer: NextResponse<T>) {
        guard answer.data.count <= Self.maximumBytes else { return }
        let accepted = lock.withLock {
            guard !disabled else { return false }
            decoded[key] = answer.value
            missing.remove(key)
            return true
        }
        guard accepted else { return }
        queue.async { [self] in
            guard !lock.withLock({ disabled }) else { return }
            // A failed write only costs the next launch its head start.
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? answer.data.write(to: directory.appending(path: key.fileName), options: .atomic)
        }
    }

    /// Forgets one answer: a person who was edited, hidden or is gone.
    func remove(_ key: Key) {
        lock.withLock { decoded[key] = nil }
        queue.async { [self] in
            // Unless a newer answer was stored since: its write comes after this.
            try? FileManager.default.removeItem(at: directory.appending(path: key.fileName))
        }
    }

    private func removeOthers() {
        let manager = FileManager.default
        let versionFolder = directory.deletingLastPathComponent()
        for (folder, kept) in [(root, versionFolder), (versionFolder, directory)] {
            for url in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where url.lastPathComponent != kept.lastPathComponent {
                try? manager.removeItem(at: url)
            }
        }
    }

    private func trim() {
        let manager = FileManager.default
        let tab = Set(Key.tab.map(\.fileName))
        let others = ((try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { !tab.contains($0.lastPathComponent) }
        guard others.count > Self.maximumOthers else { return }
        let dated = others.map { url in
            (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
        }
        for (url, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(Self.maximumOthers) {
            try? manager.removeItem(at: url)
        }
    }

    /// Waits until every write asked for so far is on disk (for tests).
    func flush() { queue.sync {} }

    /// Stops using this cache: nothing more is read or written.
    func disable() {
        lock.withLock {
            disabled = true
            decoded = [:]
        }
    }

    // MARK: One per user

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var current: NextPeopleCache?

    /// The cache of the signed-in user, made (and the tab's files read) on first use.
    static func shared(for userID: String, root: URL = defaultRoot) -> NextPeopleCache {
        registryLock.withLock {
            if let current, current.userID == userID, current.root == root { return current }
            current?.disable()
            let cache = NextPeopleCache(userID: userID, root: root)
            current = cache
            return cache
        }
    }

    /// Signing out: forgets the cache in memory and deletes every user's files.
    static func signOut(root: URL = defaultRoot) {
        let cache: NextPeopleCache? = registryLock.withLock {
            defer { current = nil }
            return current
        }
        cache?.disable()
        // After the cache's queued work, so no write lands once the folder is gone.
        cache?.flush()
        try? FileManager.default.removeItem(at: root)
    }
}

/// What People showed last, for a page's first frame. Nil without a cache (fixtures, tests).
extension NextAPIClient {
    func keptPeople() -> NextPeopleOverview? { peopleCache?.value(.overview, as: NextPeopleOverview.self) }
    func keptLately() -> NextLatelyPage? { peopleCache?.value(.lately, as: NextLatelyPage.self) }
    func keptPeopleSuggestions() -> [NextPersonSuggestion] {
        peopleCache?.value(.suggestions, as: NextPeopleSuggestions.self)?.suggestions ?? []
    }
    func keptPerson(id: String) -> NextPersonDetail? { peopleCache?.value(.person(id), as: NextPersonDetail.self) }
    func keptPeople(making creator: String?, named names: [String], item: String? = nil) -> NextPeoplePage? {
        peopleCache?.value(.row(Self.peopleRowKey(creator, names, item)), as: NextPeoplePage.self)
    }

    static func peopleRowKey(_ creator: String?, _ names: [String], _ item: String? = nil) -> String {
        ([creator ?? ""] + names.prefix(40) + (item.map { ["item:" + $0] } ?? [])).joined(separator: "\u{1F}")
    }

    /// A GET whose answer People keeps for its next first frame.
    func fetchKeeping<T: Decodable & Sendable>(
        _ key: NextPeopleCache.Key, _ path: String, query: [URLQueryItem] = []
    ) async throws -> T {
        let answer: NextResponse<T> = try await fetch(path, query: query)
        peopleCache?.store(key, answer)
        return answer.value
    }
}
