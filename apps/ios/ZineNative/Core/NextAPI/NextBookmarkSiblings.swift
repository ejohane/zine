import Foundation

// "More from this creator" on the bookmark page, ported from apps/next-web (`orderSiblings` in
// `bookmark.ts`).

struct NextSiblingGroup: Hashable, Identifiable, Sendable {
    enum Key: String, Hashable, Sendable, CaseIterable {
        case saved, feed, finished
    }

    var key: Key
    var items: [NextItem]
    var id: Key { key }
}

enum NextBookmarkSiblings {
    /// Saves you have not finished, then what is waiting in your feed, then what you have
    /// finished. `cap` limits the first group so the feed shows without expanding; `total` is how
    /// many rows the short list holds. Without limits it returns everything. The open item and
    /// repeats (by id or by link) are left out, and so are empty groups. `newFirst` puts what is
    /// waiting in your feed first (a show's new episodes), the cap then limiting that group.
    static func orderSiblings(
        saved: [NextItem], feed: [NextItem], finished: [NextItem], currentId: String,
        limits: (cap: Int, total: Int)? = nil, newFirst: Bool = false
    ) -> [NextSiblingGroup] {
        var used: Set<String> = [currentId]
        var urls = Set<String>()
        func take(_ items: [NextItem], _ max: Int) -> [NextItem] {
            var taken: [NextItem] = []
            for item in items {
                if taken.count >= max { break }
                if used.contains(item.id) || urls.contains(item.content.url) { continue }
                used.insert(item.id)
                urls.insert(item.content.url)
                taken.append(item)
            }
            return taken
        }
        var room = limits?.total ?? Int.max
        var groups: [NextSiblingGroup] = []
        let order: [(NextSiblingGroup.Key, [NextItem])] = newFirst
            ? [(.feed, feed), (.saved, saved), (.finished, finished)]
            : [(.saved, saved), (.feed, feed), (.finished, finished)]
        for (index, (key, list)) in order.enumerated() {
            let max = index == 0 ? min(room, limits?.cap ?? Int.max) : room
            let items = take(list, max)
            room -= items.count
            if !items.isEmpty { groups.append(NextSiblingGroup(key: key, items: items)) }
        }
        return groups
    }
}
