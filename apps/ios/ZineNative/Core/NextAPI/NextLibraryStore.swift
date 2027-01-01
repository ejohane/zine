import Foundation
import Observation

/// The Library's one list: the saves a request asks for, read a page at a time, or what a search
/// finds among them. What is shown stays until the next request's answer is here.
@MainActor
@Observable
final class NextLibraryStore {
    private(set) var sections: [NextLibrarySection] = []
    /// How many saves the request matches, once known; nil for a search.
    private(set) var total: Int?
    /// The request the list answers; nil before the first answer.
    private(set) var shown: NextLibraryRequest?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    /// The rows answer an earlier request while the next answer is on its way. New words alone do
    /// not count: every letter would.
    private(set) var isBehind = false
    private(set) var failure: String?
    /// Something was saved, or changed, that the list does not show yet: read again when shown.
    private(set) var isStale = false
    /// How many saves each status has, for its menu; empty until read.
    private(set) var counts: [NextLibraryStatus: Int] = [:]
    /// Why a search found a row, when its title and creator do not say.
    private(set) var notes: [String: String] = [:]

    @ObservationIgnored let client: NextAPIClient
    @ObservationIgnored private var rows: [NextLibraryRow] = []
    @ObservationIgnored private var cursor: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var fetchedAt: Date?
    @ObservationIgnored private var observer: NSObjectProtocol?
    /// The wait for typing to settle.
    @ObservationIgnored private let pause: Duration

    static let pageSize = 50
    /// The most a search answers with at once.
    static let searchPageSize = 50

    init(client: NextAPIClient, pause: Duration = .milliseconds(150)) {
        self.client = client
        self.pause = pause
    }

    var isEmpty: Bool { sections.isEmpty }
    var count: Int { rows.count }

    /// Listens for item changes from anywhere in the app.
    func observeChanges() {
        guard observer == nil else { return }
        observer = NextItemChange.observe { [weak self] change in
            Task { await self?.apply(change) }
        }
    }

    func markStale() { isStale = true }

    func needsRefresh(maxAge: TimeInterval = 300) -> Bool {
        guard shown != nil, !isLoading else { return false }
        return isStale || fetchedAt.map { Date().timeIntervalSince($0) > maxAge } ?? true
    }

    /// Answers a request. Run in a task that a newer request cancels.
    func run(_ request: NextLibraryRequest) async {
        if request == shown, failure == nil, !isStale {
            // Back to what is shown before another answer came: that one no longer counts.
            generation += 1
            isLoading = false
            isLoadingMore = false
            isBehind = false
            return
        }
        if request.isSearch, request.text != shown?.text {
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
        }
        await read(request)
    }

    /// Reads the shown request again, keeping as many rows, so the list stays put.
    func refresh() async {
        guard let shown else { return }
        await read(shown)
    }

    /// Counts each status over the whole library. One that fails keeps the count it had.
    func loadCounts() async {
        let client = client
        let found = await withTaskGroup(of: (NextLibraryStatus, Int?).self) { group in
            for status in NextLibraryStatus.allCases {
                group.addTask {
                    (status, try? await client.items(NextLibraryRequest(status: status).query(limit: 1)).total)
                }
            }
            return await group.reduce(into: [NextLibraryStatus: Int]()) { $0[$1.0] = $1.1 }
        }
        guard !Task.isCancelled else { return }
        counts.merge(found) { $1 }
    }

    private func read(_ request: NextLibraryRequest) async {
        generation += 1
        let ticket = generation
        isLoading = true
        isLoadingMore = false
        isStale = false
        let again = request == shown
        isBehind = shown.map { shown in
            var asked = request
            asked.text = shown.text
            return asked != shown
        } ?? false
        let most = request.isSearch ? Self.searchPageSize : NextAPIClient.maxPageSize
        // A first read is one answer, however short; reading again goes as far as the list had loaded.
        let loaded = again ? rows.count : 0
        do {
            var page = try await fetch(request, limit: min(most, max(Self.pageSize, loaded)), cursor: nil)
            // Longer than one answer: read on, rather than keep the old rows after it. Something new
            // at the top pushes a row past the first answer, which would then be in neither.
            while ticket == generation, page.rows.count < loaded, let next = page.cursor {
                let more = try await fetch(request, limit: most, cursor: next)
                let known = Set(page.rows.map(\.id))
                page.rows += more.rows.filter { !known.contains($0.id) }
                page.notes.merge(more.notes) { $1 }
                page.cursor = more.cursor
            }
            guard ticket == generation else { return }
            rows = page.rows
            notes = page.notes
            cursor = page.cursor
            total = page.total
            shown = request
            failure = nil
            fetchedAt = Date()
            regroup()
        } catch {
            guard ticket == generation else { return }
            if error is CancellationError || Task.isCancelled {
                isStale = isStale || again
            } else if !again || rows.isEmpty {
                rows = []
                notes = [:]
                cursor = nil
                total = nil
                shown = request
                failure = NextAPIClient.describe(error)
                regroup()
            }
        }
        isLoading = false
        isBehind = false
    }

    func loadMore() async {
        guard let next = cursor, let shown, !isLoading, !isLoadingMore else { return }
        let ticket = generation
        isLoadingMore = true
        let page = try? await fetch(shown, limit: Self.pageSize, cursor: next)
        guard ticket == generation else { return }
        isLoadingMore = false
        // A failed page keeps the way on, for the next time the end comes into view.
        guard let page else { return }
        let known = Set(rows.map(\.id))
        rows += page.rows.filter { !known.contains($0.id) }
        notes.merge(page.notes) { $1 }
        cursor = page.cursor
        regroup()
    }

    /// An item changed: a row it has is drawn again or dropped where it is; anything else waits
    /// for the next read.
    func apply(_ change: NextItemChange) async {
        guard let request = shown else { return }
        guard rows.contains(where: { $0.id == change.id }) else {
            isStale = true
            return
        }
        let item = try? await client.item(id: change.id)
        guard request == shown, let index = rows.firstIndex(where: { $0.id == change.id }) else { return }
        guard let item else {
            isStale = true
            return
        }
        if request.keeps(item) {
            rows[index] = NextLibraryRow(item: item)
        } else {
            rows.remove(at: index)
            total = total.map { max(0, $0 - 1) }
        }
        regroup()
    }

    private func regroup() {
        // A search lists its best matches first, whatever the order.
        let field = shown?.isSearch == true ? .title : shown?.sort.field ?? .saved
        sections = NextLibraryPage.sections(rows, by: field)
    }

    private struct Page {
        var rows: [NextLibraryRow]
        var notes: [String: String] = [:]
        var cursor: String?
        var total: Int?
    }

    private func fetch(_ request: NextLibraryRequest, limit: Int, cursor: String?) async throws -> Page {
        if request.isSearch {
            let found = try await client.searchHits(
                request.text, mode: .instant, filters: request.searchFilters, limit: limit, cursor: cursor)
            var notes: [String: String] = [:]
            for hit in found.items { notes[hit.id] = NextSearchText.note(hit, query: request.text) }
            return Page(rows: found.items.map { NextLibraryRow(item: $0.item) }, notes: notes, cursor: found.nextCursor)
        }
        let page = try await client.items(request.query(limit: limit, cursor: cursor))
        return Page(rows: page.items.map(NextLibraryRow.init), cursor: page.nextCursor, total: page.total)
    }
}
