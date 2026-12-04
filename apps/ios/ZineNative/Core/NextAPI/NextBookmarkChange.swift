import Foundation

/// The body of `PATCH /v1/items/{id}`. Only the fields that are set are sent.
struct NextItemPatch: Encodable, Hashable, Sendable {
    var status: String?
    var archived: Bool?

    static let save = NextItemPatch(status: "saved")
    static func archive(_ archived: Bool) -> NextItemPatch { NextItemPatch(archived: archived) }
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
