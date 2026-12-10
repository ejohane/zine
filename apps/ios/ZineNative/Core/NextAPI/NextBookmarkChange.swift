import Foundation

/// The body of `PATCH /v1/items/{id}`. Only the fields that are set are sent.
struct NextItemPatch: Encodable, Hashable, Sendable {
    var status: String?
    var archived: Bool?

    static let save = NextItemPatch(status: "saved")
    static func archive(_ archived: Bool) -> NextItemPatch { NextItemPatch(archived: archived) }
}

/// A change to an item that has landed on the server, announced by the bookmark page so the pages
/// behind it (Home) can drop a card that no longer belongs without reading everything again.
struct NextItemChange: Hashable, Sendable {
    var id: String
    /// Whether the item is still saved, unarchived and unfinished.
    var isOpenSave: Bool
    /// Whether the item still waits in the inbox.
    var isWaitingInInbox: Bool
    /// Whether the item is still saved (archived or finished, perhaps): Home's format pages that
    /// show archived or finished saves keep it.
    var isSaved: Bool
    var isArchived: Bool
    var isFinished: Bool

    /// Without the item's state, a save that is no longer open counts as gone, as before.
    init(
        id: String, isOpenSave: Bool, isWaitingInInbox: Bool, isSaved: Bool? = nil, isArchived: Bool = false,
        isFinished: Bool = false
    ) {
        self.id = id
        self.isOpenSave = isOpenSave
        self.isWaitingInInbox = isWaitingInInbox
        self.isSaved = isSaved ?? isOpenSave
        self.isArchived = isArchived
        self.isFinished = isFinished
    }

    init(_ item: NextItem) {
        self.init(
            id: item.id, isOpenSave: item.isOpenSave, isWaitingInInbox: item.isWaitingInInbox,
            isSaved: item.status == "saved", isArchived: item.archived, isFinished: item.progress.completedAt != nil)
    }

    static let notification = Notification.Name("zine.next.itemChanged")
    private static let key = "change"

    /// Tells every listener in the app, on the main thread, before returning.
    @MainActor
    func post(to center: NotificationCenter = .default) {
        center.post(name: Self.notification, object: nil, userInfo: [Self.key: self])
    }

    /// Calls `handle` on the main actor for each change posted to `center` until the returned
    /// token is removed from it.
    static func observe(
        _ center: NotificationCenter = .default, _ handle: @escaping @MainActor (NextItemChange) -> Void
    ) -> NSObjectProtocol {
        center.addObserver(forName: notification, object: nil, queue: .main) { note in
            guard let change = note.userInfo?[key] as? NextItemChange else { return }
            MainActor.assumeIsolated { handle(change) }
        }
    }
}

/// The bookmark toggle's rules, as on the web (`apps/next-web/src/bookmark.ts`).
enum NextBookmarkChange {
    /// Whether an item's bookmark shows filled: saved, and not put away in the archive.
    static func isBookmarked(status: String, archived: Bool) -> Bool {
        status == "saved" && !archived
    }

    static func isBookmarked(_ item: NextItem) -> Bool {
        isBookmarked(status: item.status, archived: item.archived)
    }

    /// The change that turns an item's bookmark on or off, or nil when it is already there. On
    /// saves an inbox item, or brings a save back from the archive. Off archives a save: the API
    /// has no way to un-save one, and archiving is the step that can be undone.
    static func change(status: String, archived: Bool, on: Bool) -> NextItemPatch? {
        if on == isBookmarked(status: status, archived: archived) { return nil }
        if on { return status == "saved" ? .archive(false) : .save }
        return status == "saved" ? .archive(true) : nil
    }

    static func change(_ item: NextItem, on: Bool) -> NextItemPatch? {
        change(status: item.status, archived: item.archived, on: on)
    }

    /// What a patch the server accepted leaves on the item, by the server's rule
    /// (`patchCanonicalItem` in `apps/api/src/items.ts`): a new status clears `archived` unless
    /// the patch sets it.
    static func apply(_ patch: NextItemPatch, to item: inout NextItem) {
        let status = patch.status ?? item.status
        item.archived = patch.archived ?? (status != item.status ? false : item.archived)
        item.status = status
    }
}
