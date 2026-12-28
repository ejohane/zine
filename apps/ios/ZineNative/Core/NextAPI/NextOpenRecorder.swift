import SwiftUI

/// Records that the reader opened an item from the new screens (the bookmark page's Open button,
/// "Open original", Continue reading, a chapter, a "More from" row, a creator or Library row).
///
/// Jump Back In and its home screen widget still read the previous app's API, which knows an
/// item by its own bookmark id. So an open is sent there by link (`POST /api/v1/bookmarks/opened-by-url`)
/// with every link the item is known by, as the older bookmark page sent its opens by id.
///
/// Each open carries where it happened (`NextOpenContext`): the screen's origin from
/// `nextOpenOrigin` with the destination the button sends the reader to.
struct NextOpenRecorder {
    let record: @MainActor (NextItem, NextOpenContext) -> Void

    @MainActor func callAsFunction(_ item: NextItem, _ context: NextOpenContext = NextOpenContext()) {
        record(item, context)
    }

    /// Signed out, in previews and in screenshot fixtures nothing is recorded.
    static let none = NextOpenRecorder { _, _ in }

    /// The links to match the item by, most specific first: each link it was saved from (for an
    /// item brought over from the previous app, that app's own link for it), then its canonical
    /// link. Duplicates and blanks are dropped; the server takes at most eight.
    static func urls(for item: NextItem) -> [String] {
        var seen = Set<String>()
        let all = item.occurrences.compactMap(\.inputUrl) + [item.content.url]
        return Array(all
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .prefix(8))
    }
}

extension JumpBackInWidgetItem {
    /// A recently opened item as the home screen widget draws it. Its id is the `/v1` item id
    /// (`itm_...`), which a widget tap opens on the new bookmark page.
    init(next item: NextItem) {
        let type: ContentType = switch item.content.type {
        case "video": .video
        case "podcast", "podcast_episode": .podcast
        case "post", "thread": .post
        case "book": .book
        default: .article
        }
        self.init(
            id: item.id, title: item.content.title ?? item.content.url, creator: item.creatorName ?? "",
            symbol: type.systemImage, artworkURL: item.content.thumbnail.flatMap(URL.init(string:)))
        link = Self.nativeLink(for: item)
    }

    /// The link a widget tap opens instead of the bookmark page: the book in Kindle, the video in
    /// YouTube, the episode in Spotify, the post in X. Articles are read in Zine, except a Substack
    /// post, which has an app of its own.
    static func nativeLink(for item: NextItem) -> URL? {
        if let post = substackAppLink(NextOpenRecorder.urls(for: item)) { return post }
        if let kindle = NextKindle.webURL(link: item.content.url) { return kindle }
        guard item.content.type != "article",
              let url = URL(string: item.content.url),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host() != nil
        else { return nil }
        return url
    }

    /// A post link the Substack app claims, from any link the item was saved by: a post on
    /// `{publication}.substack.com`, or its `open.substack.com` share link. A publication on its own
    /// domain only has one when the item was shared from Substack.
    static func substackAppLink(_ links: [String]) -> URL? {
        for link in links {
            guard let url = URL(string: link), let host = url.host()?.lowercased() else { continue }
            let parts = url.path().split(separator: "/").map(String.init)
            let isShare = host == "open.substack.com" && parts.count == 4 && parts[0] == "pub" && parts[2] == "p"
            let isPost = host.hasSuffix(".substack.com") && parts.count == 2 && parts[0] == "p"
            guard isShare || isPost else { continue }
            return URL(string: "https://\(host)/\(parts.joined(separator: "/"))")
        }
        return nil
    }

    /// Whether the id is a `/v1` item's rather than a previous-app bookmark's.
    static func isNextItemID(_ id: String) -> Bool { id.hasPrefix("itm_") }
}

private struct NextOpenRecorderKey: EnvironmentKey {
    static let defaultValue = NextOpenRecorder.none
}

private struct NextOpenOriginKey: EnvironmentKey {
    static let defaultValue = NextOpenContext()
}

extension EnvironmentValues {
    /// Set once by the signed-in app beside `nextAPIClient`.
    var recordNextOpen: NextOpenRecorder {
        get { self[NextOpenRecorderKey.self] }
        set { self[NextOpenRecorderKey.self] = newValue }
    }

    /// Where the screen showing an item was reached from (a Home section and place, a list, a
    /// creator page), so an open on it says so. Set by the screen that opens the bookmark page.
    var nextOpenOrigin: NextOpenContext {
        get { self[NextOpenOriginKey.self] }
        set { self[NextOpenOriginKey.self] = newValue }
    }
}
