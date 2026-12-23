import Foundation

// What `GET /v1/creators` and `GET /v1/library` would answer, worked out on the phone from item
// pages, for a server from before those endpoints. The rules follow `apps/api/src/library.ts`:
// creators grouped by the name shown, dismissed items left out, `saved` counting open saves.

enum NextLibraryDerivation {
    /// Platforms Zine can follow a creator on.
    static let followablePlatforms: Set<String> = ["youtube", "spotify", "substack", "rss"]

    /// The creator's kind, as the API names it, from their platform and commonest content type.
    static func kind(platform: String?, type: String?) -> String? {
        switch platform {
        case "youtube": return "channel"
        case "spotify": return "show"
        case "x": return "account"
        case "substack": return "publication"
        default: break
        }
        switch type.map(NextBookmarkText.kindOf) {
        case .video?: return "channel"
        case .podcast?: return "show"
        case .post?: return "account"
        case .article?, .book?: return "publication"
        case nil: return nil
        }
    }

    /// The commonest value; ties go to the one seen first.
    static func commonest(_ values: [String]) -> String? {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for value in values {
            if counts[value] == nil { order.append(value) }
            counts[value, default: 0] += 1
        }
        var best: String?
        for value in order where best == nil || counts[value]! > counts[best!]! { best = value }
        return best
    }

    /// One creator record from their items (saves and inbox, any order).
    static func creator(named name: String, from items: [NextItem]) -> NextCreatorRecord? {
        let mine = items.filter { $0.creatorName == name && $0.status != "dismissed" }
        guard !mine.isEmpty else { return nil }
        var seen = Set<String>()
        let unique = mine.filter { seen.insert($0.id).inserted }
        let newest = unique.sorted { (time($0) ?? .distantPast) > (time($1) ?? .distantPast) }
        let platform = commonest(unique.compactMap { $0.content.platform })
        let type = commonest(unique.map(\.content.type))
        var types: [String: Int] = [:]
        var counts = NextCreatorCounts()
        for item in unique {
            types[item.content.type, default: 0] += 1
            counts.total += 1
            if item.status == "received" {
                if !item.archived { counts.inbox += 1 }
                continue
            }
            if item.archived { counts.archived += 1 }
            if item.progress.completedAt != nil {
                counts.finished += 1
            } else if !item.archived {
                counts.saved += 1
                if (item.progress.position ?? 0) > 0 { counts.inProgress += 1 }
            }
        }
        let url = newest.lazy.compactMap { $0.content.creator?.url ?? $0.content.source?.url }.first
        let image = newest.lazy.compactMap(\.content.creatorImageUrl).first
        return NextCreatorRecord(
            name: name, platform: platform, kind: kind(platform: platform, type: type), url: url, imageUrl: image,
            types: types, counts: counts, latestAt: newest.first.flatMap { $0.savedAt },
            followable: platform.map(followablePlatforms.contains) ?? false && url != nil, subscription: nil)
    }

    /// Every creator among the items, in the asked order.
    static func creators(from items: [NextItem], sort: NextCreatorSort) -> [NextCreatorRecord] {
        var names: [String] = []
        var seen = Set<String>()
        for item in items {
            guard let name = item.creatorName, seen.insert(name).inserted else { continue }
            names.append(name)
        }
        let records = names.compactMap { creator(named: $0, from: items) }
        switch sort {
        case .recent:
            return records.sorted { ($0.latestAt ?? "") > ($1.latestAt ?? "") }
        case .count:
            return records.sorted { $0.counts.total != $1.counts.total ? $0.counts.total > $1.counts.total : $0.name < $1.name }
        case .name:
            return records.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    /// Shelf counts from the first page of each list. Not exact once a page is full.
    static func summary(
        open: [NextItem], finished: [NextItem], archived: [NextItem], inbox: [NextItem], tags: Int
    ) -> NextLibrarySummary {
        var byType: [String: Int] = [:]
        var seen = Set<String>()
        for item in open + finished + archived where seen.insert(item.id).inserted {
            byType[item.content.type, default: 0] += 1
        }
        let creators = Set((open + finished + archived + inbox).compactMap(\.creatorName)).count
        let counts = NextLibraryCounts(
            saved: open.count, inProgress: open.filter { ($0.progress.position ?? 0) > 0 }.count,
            finished: finished.count, archived: archived.count, inbox: inbox.count, creators: creators, tags: tags,
            collections: 0)
        return NextLibrarySummary(counts: counts, byType: byType, isExact: false)
    }

    static func time(_ item: NextItem) -> Date? {
        (item.savedAt ?? item.content.publishedAt).flatMap { NextBookmarkText.parseDate($0) }
    }
}
