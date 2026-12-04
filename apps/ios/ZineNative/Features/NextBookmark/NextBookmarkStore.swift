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

    enum Toggle: Hashable, Sendable { case bookmarked, finished }

    private(set) var phase = Phase.idle
    /// The item's id; follows the server when the item has been merged into another.
    private(set) var itemID: String
    private(set) var item: NextItem?
    /// Saves by the same creator on the same service, not finished and not archived.
    private(set) var savedSiblings: [NextItem] = []
    /// What waits in the inbox from the same creator.
    private(set) var feedSiblings: [NextItem] = []
    private(set) var finishedSiblings: [NextItem] = []
    /// Whether the three lists above have an answer (possibly empty). False while loading, and
    /// when the item has no creator or platform to look for.
    private(set) var siblingsLoaded = false
    /// What the toggles show while their change is on its way; nil once the last one lands.
    private(set) var shownBookmarked: Bool?
    private(set) var shownFinished: Bool?
    /// The latest change or refresh that failed, in words for the page.
    private(set) var failure: String?
    /// The latest sibling action or note that succeeded, in words for the page.
    private(set) var notice: String?
    private(set) var isSavingNote = false
    /// A sibling action or note is on its way; others wait (the web's `busy` lock).
    private(set) var isWorking = false

    private let client: NextAPIClient
    /// Where landed changes are announced (`NextItemChange`).
    private let changes: NotificationCenter
    /// Bumped by each load so only the newest one sets the phase.
    private var generation = 0
    /// Every read of the item takes a ticket; an answer older than one already shown is dropped.
    private var fetchTicket = 0
    private var appliedTicket = 0
    private var siblingGeneration = 0
    /// What the sibling lists were last asked for: item id, creator and platform.
    private var siblingKey: String?
    private var waiting: [Toggle: Int] = [:]
    private var queue: Task<Void, Never>?

    init(itemID: String, item: NextItem? = nil, client: NextAPIClient, changes: NotificationCenter = .default) {
        self.itemID = itemID
        self.item = item
        self.client = client
        self.changes = changes
        if item != nil { phase = .loaded }
    }

    var isBookmarked: Bool { shownBookmarked ?? item.map(NextBookmarkChange.isBookmarked) ?? false }
    var isFinished: Bool { shownFinished ?? (item?.progress.completedAt != nil) }
    /// Only a save (or something being bookmarked) can be marked finished.
    var canFinish: Bool { item != nil && phase != .gone && (item?.status == "saved" || isBookmarked) }
    var hasPendingChanges: Bool { waiting.values.contains { $0 > 0 } }

    // MARK: Loading

    /// Shows what is already known at once, then reads the item and its creator's other items.
    func load() async {
        generation += 1
        let ticket = generation
        if item == nil { phase = .loading }
        // A preloaded item already names its creator, so its list need not wait for the refresh.
        let early: Task<Void, Never>? = item == nil ? nil : Task { await self.loadSiblings() }
        let result = await fetchItem(itemID)
        await early?.value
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
    }

    /// Reads the creator's other items again. Skipped without a creator or platform; a failure
    /// leaves the lists empty, as the page stands without them.
    func loadSiblings() async {
        siblingGeneration += 1
        let ticket = siblingGeneration
        let key = currentSiblingKey
        siblingKey = key
        guard key != nil, let creator = item?.creatorName, let platform = item?.content.platform else {
            setSiblings(nil)
            return
        }
        do {
            let pages = try await client.siblings(creator: creator, platform: platform)
            guard ticket == siblingGeneration else { return }
            // An API without the creator filter would return everything; keep only matches.
            let matching = { (items: [NextItem]) in items.filter { $0.creatorName == creator } }
            setSiblings(NextSiblingPages(
                saved: matching(pages.saved), feed: matching(pages.feed), finished: matching(pages.finished)))
        } catch {
            guard ticket == siblingGeneration else { return }
            setSiblings(NextSiblingPages(saved: [], feed: [], finished: []))
        }
    }

    // MARK: Toggles

    /// Turns the bookmark on or off. The toggle shows the new state at once; changes run one at a
    /// time and in order. The returned task finishes when this change has landed or failed.
    @discardableResult
    func setBookmarked(_ on: Bool) -> Task<Void, Never>? {
        toggle(.bookmarked, on)
    }

    /// Marks the item finished or not. Only allowed when `canFinish`.
    @discardableResult
    func setFinished(_ on: Bool) -> Task<Void, Never>? {
        guard canFinish else { return nil }
        return toggle(.finished, on)
    }

    /// Waits until every toggle change tapped so far has landed or failed.
    func waitForPendingChanges() async {
        await queue?.value
    }

    private func toggle(_ key: Toggle, _ on: Bool) -> Task<Void, Never>? {
        guard let item, phase != .gone else { return nil }
        let id = item.id
        failure = nil
        // `-next-perf-log`: tap to toggle drawn, and tap to the server's confirmation.
        NextPerf.begin("bookmark.toggle.ui", detail: "toggle=\(key) on=\(on)")
        NextPerf.begin("bookmark.toggle.server", detail: "toggle=\(key) on=\(on)")
        setShown(key, on)
        NextPerf.endAfterFrame("bookmark.toggle.ui")
        waiting[key, default: 0] += 1
        let previous = queue
        let task = Task {
            await previous?.value
            await self.perform(key, on, id)
        }
        queue = task
        return task
    }

    /// Reads the item first, so a toggle tapped twice quickly acts on what the first change left,
    /// sends the change only when it differs, then reads the item again. Once the change has
    /// landed it is never reported as failed: if the second read fails, the page shows the change
    /// it knows the server made instead of going back to what was there before.
    private func perform(_ key: Toggle, _ on: Bool, _ id: String) async {
        var problem: String?
        var landed: NextItem?
        do {
            var current = try await client.item(id: id)
            switch key {
            case .bookmarked:
                if let patch = NextBookmarkChange.change(current, on: on) {
                    try await client.patchItem(id: current.id, patch)
                    NextBookmarkChange.apply(patch, to: &current)
                }
            case .finished:
                if (current.progress.completedAt != nil) != on {
                    try await client.setCompleted(itemID: current.id, on)
                    current.progress.completedAt = on ? Self.timestamp() : nil
                }
            }
            landed = current
            // Home drops the card at once if the item is no longer an open save.
            NextItemChange(current).post(to: changes)
            _ = try await fetchItem(current.id, orShow: current).get()
        } catch {
            // After the change landed, only a gone item is worth reporting; `fetchItem` has
            // already shown the changed item in place of the failed read.
            if landed == nil || Self.isGone(error) { problem = Self.message(error) }
            if Self.isGone(error) { markGone() }
        }
        NextPerf.end("bookmark.toggle.server", detail: problem == nil ? "ok" : "failed")
        // A failure resets the count, so changes queued before it may land below zero; clamp.
        waiting[key] = max(0, (waiting[key] ?? 0) - 1)
        if (waiting[key] ?? 0) > 0, problem == nil { return }
        if problem != nil { waiting[key] = 0 }
        setShown(key, nil)
        if let problem { failure = problem }
    }

    private func setShown(_ key: Toggle, _ value: Bool?) {
        switch key {
        case .bookmarked: shownBookmarked = value
        case .finished: shownFinished = value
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

    /// Reads the item and shows it unless a newer read has already been shown. When the read fails
    /// (other than gone), `fallback`, if given, is shown in its place: what the item is known to be
    /// after a change that landed.
    @discardableResult
    private func fetchItem(_ id: String, orShow fallback: NextItem? = nil) async -> Result<NextItem, Error> {
        fetchTicket += 1
        let ticket = fetchTicket
        do {
            let value = try await client.item(id: id)
            show(value, ticket: ticket)
            return .success(value)
        } catch {
            if let fallback, !Self.isGone(error) { show(fallback, ticket: ticket) }
            return .failure(error)
        }
    }

    private func show(_ value: NextItem, ticket: Int) {
        guard ticket > appliedTicket, phase != .gone else { return }
        appliedTicket = ticket
        item = value
        // An id merged into another item answers with that item: follow it.
        if value.id != itemID { itemID = value.id }
    }

    /// Now, as the API writes times (`2026-12-03T10:00:00.000Z`).
    private static func timestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }

    private func setSiblings(_ pages: NextSiblingPages?) {
        savedSiblings = pages?.saved ?? []
        feedSiblings = pages?.feed ?? []
        finishedSiblings = pages?.finished ?? []
        siblingsLoaded = pages != nil
    }

    private func markGone() {
        generation += 1
        siblingGeneration += 1
        phase = .gone
        item = nil
        setSiblings(nil)
        shownBookmarked = nil
        shownFinished = nil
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
