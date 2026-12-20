import Foundation
import Observation

/// What the redesigned Inbox tab shows: the new API's inbox (the one Home's Inbox row reads),
/// newest arrival first, a page at a time. Saving or dismissing takes the row out at once and puts
/// it back if the server refuses.
@MainActor
@Observable
final class NextInboxStore {
    private(set) var items: [NextItem] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var hasLoaded = false
    private(set) var errorMessage: String?
    var actionErrorMessage: String?
    /// How many wait in all, from Home's counts; nil until known.
    private(set) var total: Int?

    @ObservationIgnored private let load: @Sendable (String?) async throws -> NextItemPage
    @ObservationIgnored private let count: @Sendable () async -> Int?
    @ObservationIgnored private let save: @MainActor (String) async throws -> Void
    @ObservationIgnored private let dismiss: @MainActor (String) async throws -> Void
    @ObservationIgnored private let notThem: @MainActor (String) async throws -> Void
    @ObservationIgnored private var nextCursor: String?
    /// Rows taken out here and not yet answered for, so a reload in between does not bring them back.
    @ObservationIgnored private var leaving: Set<String> = []
    @ObservationIgnored nonisolated(unsafe) private var changeObserver: NSObjectProtocol?

    init(
        load: @escaping @Sendable (String?) async throws -> NextItemPage,
        count: @escaping @Sendable () async -> Int? = { nil },
        save: @escaping @MainActor (String) async throws -> Void,
        dismiss: @escaping @MainActor (String) async throws -> Void,
        notThem: @escaping @MainActor (String) async throws -> Void = { _ in },
        observesChanges: Bool = true
    ) {
        self.load = load
        self.count = count
        self.save = save
        self.dismiss = dismiss
        self.notThem = notThem
        if observesChanges {
            // Saved or dismissed on the bookmark page (or Home): the row leaves the list.
            changeObserver = NextItemChange.observe { [weak self] change in
                guard !change.isWaitingInInbox else { return }
                self?.remove(id: change.id)
            }
        }
    }

    convenience init(client: NextAPIClient) {
        self.init(
            load: { cursor in try await client.inboxPage(cursor: cursor) },
            count: { try? await client.home().counts?.inbox },
            save: { id in try await client.saveInboxItem(id: id) },
            dismiss: { id in try await client.dismissInboxItem(id: id) },
            notThem: { id in try await client.notAnAppearance(itemId: id) })
    }

    deinit {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
    }

    var days: [NextInboxFeed.Day] { NextInboxFeed.days(NextInboxFeed.newestFirst(items)) }

    /// The count beside the heading: Home's when it has one, else what is loaded once all is.
    var countLabel: String? {
        if let total { return total > 0 ? "\(total) new" : nil }
        guard hasLoaded, nextCursor == nil, !items.isEmpty else { return nil }
        return "\(items.count) new"
    }

    func reload() async {
        isLoading = true
        defer { isLoading = false }
        async let counted = count()
        do {
            let page = try await load(nil)
            items = visible(page.items)
            nextCursor = page.nextCursor
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            if items.isEmpty { errorMessage = "Your inbox couldn’t be loaded." }
        }
        hasLoaded = true
        if let counted = await counted { total = max(counted - leaving.count, 0) }
    }

    /// Reads the next page when `item` is among the last few shown.
    func loadMoreIfNeeded(after item: NextItem) async {
        guard let cursor = nextCursor, !isLoadingMore, !isLoading,
              let index = items.firstIndex(where: { $0.id == item.id }), index >= items.count - 5
        else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await load(cursor)
            let known = Set(items.map(\.id))
            items += visible(page.items).filter { !known.contains($0.id) }
            nextCursor = page.nextCursor
        } catch {
            // The next scroll to the end tries again.
        }
    }

    func save(_ item: NextItem) async {
        await act(on: item, failure: "It couldn’t be saved. Please try again.") { try await self.save(item.id) }
    }

    func dismiss(_ item: NextItem) async {
        await act(on: item, failure: "It couldn’t be archived. Please try again.") { try await self.dismiss(item.id) }
    }

    /// "Not an appearance" on something a follow brought: it leaves like an archive.
    func notAnAppearance(_ item: NextItem) async {
        await act(on: item, failure: "That couldn’t be sent. Please try again.") { try await self.notThem(item.id) }
    }

    private func act(on item: NextItem, failure: String, _ request: () async throws -> Void) async {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        leaving.insert(item.id)
        items.remove(at: index)
        total = total.map { max($0 - 1, 0) }
        do {
            try await request()
        } catch {
            items.insert(item, at: min(index, items.count))
            total = total.map { $0 + 1 }
            actionErrorMessage = failure
        }
        leaving.remove(item.id)
    }

    private func remove(id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: index)
        total = total.map { max($0 - 1, 0) }
    }

    private func visible(_ page: [NextItem]) -> [NextItem] {
        page.filter { $0.isWaitingInInbox && !leaving.contains($0.id) }
    }
}

extension NextAPIClient {
    /// A page of what waits in the inbox, newest arrival first.
    func inboxPage(cursor: String? = nil) async throws -> NextItemPage {
        var query = [
            URLQueryItem(name: "status", value: "received"),
            URLQueryItem(name: "archived", value: "false"),
            URLQueryItem(name: "limit", value: String(Self.pageSize)),
        ]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await get("/v1/items", query: query)
    }
}
