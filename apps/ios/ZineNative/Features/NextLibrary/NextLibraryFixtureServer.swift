#if DEBUG
import Foundation
import UIKit

/// An in-process stub of the new API for the Library and creator page fixtures
/// (`-screenshot-next-library-fixture`): the four creator kinds of the approved mockups
/// (Northwind Labs on YouTube, The Long Field on Spotify, Ada Moreno writing at Margins on
/// Substack with no picture, Kestrel on X) and a dozen more, collections, tags, search, follow and
/// unfollow. Pictures are drawn here too (`/art/<palette>/<seed>/<w>x<h>.jpg`): overlapping
/// circles in each creator's colours, as the mockups'. Dates are relative to launch, so "Today"
/// and "Yesterday" groups always show. `-next-fixture-old-api` answers 404 for `/v1/creators`
/// as a server from before it, to check the pages' fallbacks.
final class NextLibraryFixtureServer: URLProtocol, @unchecked Sendable {
    static let host = "next-library-fixture.invalid"
    static let isActive = ProcessInfo.processInfo.arguments.contains("-screenshot-next-library-fixture")
    static let oldAPI = ProcessInfo.processInfo.arguments.contains("-next-fixture-old-api")

    static let client: NextAPIClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NextLibraryFixtureServer.self]
        return NextAPIClient(
            baseURL: URL(string: "https://\(host)")!, tokenProvider: { "fixture" },
            session: URLSession(configuration: configuration))
    }()

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, body, type) = Self.answer(request)
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": type, "Content-Length": String(body.count)])!
        let delay = type.hasPrefix("image") ? 0 : 0.15
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    // MARK: Answers

    private static let lock = NSLock()
    nonisolated(unsafe) private static var following: [String: NextCreatorSubscription] = Fixture.initialFollows
    /// The books, moved between lists by the changes below.
    nonisolated(unsafe) private static var books: [NextItem] = NextLibraryFixtureBooks.items

    static func answer(_ request: URLRequest) -> (Int, Data, String) {
        guard let url = request.url else { return (400, Data(), "text/plain") }
        if url.path.hasPrefix("/cover/") { return (200, NextLibraryFixtureBooks.cover(url.path), "image/jpeg") }
        if url.path.hasPrefix("/art/") { return (200, image(url.path), "image/jpeg") }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in query.first { $0.name == name }?.value }
        let method = request.httpMethod ?? "GET"
        let path = url.path
        lock.lock()
        defer { lock.unlock() }
        func json<T: Encodable>(_ value: T, status: Int = 200) -> (Int, Data, String) {
            (status, (try? JSONEncoder().encode(value)) ?? Data(), "application/json")
        }
        let missing = (404, Data(#"{"error":{"code":"not_found","message":"Not found"}}"#.utf8), "application/json")
        let types = value("type")?.split(separator: ",").map(String.init) ?? []

        switch (method, path) {
        case ("GET", "/v1/creators"):
            if oldAPI { return missing }
            var records = Fixture.creators.map(record)
            if value("saved") == "true" {
                records = records.filter { NextLibraryCreatorText.savedCount($0) > 0 }
            } else if value("saved") == "archived" {
                records = records.filter { $0.counts.archived > 0 }
            }
            if !types.isEmpty { records = records.filter { !Set($0.types.keys).isDisjoint(with: types) } }
            if let name = value("name") { records = records.filter { $0.name == name } }
            if let q = value("q") { records = records.filter { NextSearchText.starts($0.name, q) } }
            switch value("sort") {
            case "count": records.sort { $0.counts.total > $1.counts.total }
            case "name": records.sort { $0.name < $1.name }
            default: break
            }
            let limit = Int(value("limit") ?? "") ?? 50
            return json(Envelope.Creators(creators: Array(records.prefix(limit)), nextCursor: nil))
        case ("GET", "/v1/items"):
            let found = (books + Fixture.items).filter { matches($0, value) }
            return json(page(sorted(found, value("sort") ?? "saved", ascending: value("order") == "oldest"), value))
        case ("GET", "/v1/books/search"):
            let words = (value("q") ?? "").lowercased()
            return json(Envelope.Books(books: NextLibraryFixtureBooks.catalogue(books).filter {
                "\($0.title) \($0.author ?? "")".lowercased().contains(words)
            }))
        case ("POST", "/v1/books"):
            let body = bodyData(request).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            guard let id = body?["bookId"] as? String,
                  let state = (body?["state"] as? String).flatMap(NextReadingState.init),
                  let book = NextLibraryFixtureBooks.all.first(where: { "apple:\($0.key)" == id })
            else { return missing }
            if let index = books.firstIndex(where: { $0.id == book.itemID }) {
                books[index].progress = state.applied(to: books[index].progress, at: Fixture.iso(daysAgo: 0))
            } else {
                books.insert(book.item(state, daysAgo: 0), at: 0)
            }
            return (201, Data(#"{"itemId":"\#(book.itemID)","created":true,"state":"\#(state.rawValue)"}"#.utf8), "application/json")
        case ("GET", "/v1/tags"):
            return json(Envelope.Tags(tags: Fixture.tags))
        case ("GET", "/v1/collections"):
            return json(Envelope.Collections(collections: Fixture.collections.map(\.collection), nextCursor: nil))
        case ("POST", "/v1/items/search"):
            let body = bodyData(request).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let text = (body?["query"] as? String ?? "").lowercased()
            let words = text.split(separator: " ").map(String.init)
            let semantic = body?["match"] as? String == "semantic"
            let filters = body?["filters"] as? [String: Any]
            let wanted = filters?["types"] as? [String] ?? []
            let creator = filters?["creator"] as? String
            let completed = filters?["completed"] as? Bool
            let found = (books + Fixture.items).filter { item in
                guard item.status == "saved" else { return false }
                if !wanted.isEmpty && !wanted.contains(item.content.type) { return false }
                if let creator, item.creatorName != creator { return false }
                if let completed, completed != (item.progress.completedAt != nil) { return false }
                if let archived = filters?["archived"] as? Bool, archived != item.archived { return false }
                let haystack = [item.content.title, item.creatorName, item.content.description]
                    .compactMap { $0?.lowercased() }.joined(separator: " ")
                // By meaning, any word will do; the page leaves out what it already shows.
                return semantic ? words.contains { haystack.contains($0) } : words.allSatisfy { haystack.contains($0) }
            }
            return json(Envelope.Search(items: found.prefix(30).map { item in
                Envelope.Hit(
                    item: item,
                    matches: item.content.description.map { [.init(field: "description", excerpt: $0)] } ?? [],
                    score: semantic ? 0.5 : nil)
            }, nextCursor: nil))
        case ("POST", "/v1/sources/resolve"):
            let body = bodyData(request).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let url = body?["url"] as? String ?? ""
            let creator = Fixture.creators.first { $0.url == url }
            let id = "src_\(abs(url.hashValue))"
            return json(Envelope.Source(
                id: id, name: creator?.name, url: url,
                routes: [.init(id: "route_\(id)", url: url, kind: "feed", name: creator?.name)]))
        case ("POST", "/v1/subscriptions"):
            let body = bodyData(request).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let sourceID = body?["sourceId"] as? String ?? ""
            let created = NextCreatorSubscription(
                id: "sub_\(sourceID)", sourceId: sourceID, createdAt: Fixture.iso(daysAgo: 0))
            // The source id is made from the profile address; find the creator it belongs to.
            if let creator = Fixture.creators.first(where: { "src_\(abs(($0.url ?? "").hashValue))" == sourceID }) {
                following[creator.name] = created
            }
            return json(Envelope.Created(id: created.id, sourceId: sourceID, status: "active", jobId: "job_fixture"), status: 201)
        default:
            break
        }
        if method == "DELETE", path.hasPrefix("/v1/subscriptions/") {
            let id = String(path.dropFirst("/v1/subscriptions/".count))
            for (name, subscription) in following where subscription.id == id { following[name] = nil }
            return (204, Data(), "application/json")
        }
        if method == "GET", path.hasPrefix("/v1/collections/"), path.hasSuffix("/items") {
            let id = path.split(separator: "/")[2]
            guard let collection = Fixture.collections.first(where: { $0.collection.id == id }) else { return missing }
            let members = collection.items.enumerated().map { Envelope.Member(position: $0.offset, item: $0.element) }
            return json(Envelope.Ordered(items: members, nextCursor: nil))
        }
        if method == "GET", path.hasPrefix("/v1/items/") {
            let id = String(path.dropFirst("/v1/items/".count))
            if id.hasSuffix("/books") {
                return json(NextLibraryFixtureBooks.named(by: String(id.dropLast("/books".count)), books: books))
            }
            guard let item = (books + Fixture.items).first(where: { $0.id == id }) else { return missing }
            return json(item)
        }
        if method == "PATCH", path.hasPrefix("/v1/items/") {
            let id = String(path.split(separator: "/")[2])
            let body = bodyData(request).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            if let index = books.firstIndex(where: { $0.id == id }) {
                if let archived = body["archived"] as? Bool { books[index].archived = archived }
                let at = Fixture.iso(daysAgo: 0)
                if let started = body["started"] as? Bool {
                    books[index].progress.startedAt = started ? books[index].progress.startedAt ?? at : nil
                }
                if let completed = body["completed"] as? Bool {
                    books[index].progress.completedAt = completed ? books[index].progress.completedAt ?? at : nil
                }
            }
            return (200, Data(#"{}"#.utf8), "application/json")
        }
        return missing
    }

    private static func bodyData(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }

    private static func record(_ creator: Fixture.Creator) -> NextCreatorRecord {
        var record = NextLibraryDerivation.creator(named: creator.name, from: Fixture.items)
            ?? NextCreatorRecord(name: creator.name)
        record.platform = creator.platform
        record.kind = creator.kind
        record.url = creator.url
        record.imageUrl = creator.image
        record.followable = creator.followable
        record.subscription = following[creator.name]
        return record
    }

    private static func matches(_ item: NextItem, _ value: (String) -> String?) -> Bool {
        let status = value("status") ?? "saved"
        guard item.status == status else { return false }
        if let archived = value("archived"), item.archived != (archived == "true") { return false }
        if let completed = value("completed"), (item.progress.completedAt != nil) != (completed == "true") { return false }
        if let types = value("type")?.split(separator: ",").map(String.init), !types.contains(item.content.type) {
            return false
        }
        if let started = value("started"), item.progress.isStarted != (started == "true") { return false }
        if let creator = value("creator"), item.creatorName != creator { return false }
        if let platform = value("platform"), item.content.platform != platform { return false }
        if let tag = value("tag"), !(Fixture.tagsByItem[item.id] ?? []).contains(tag) { return false }
        return true
    }

    private static func page(_ items: [NextItem], _ value: (String) -> String?) -> Envelope.Items {
        let limit = Int(value("limit") ?? "") ?? 50
        let start = Int(value("cursor") ?? "") ?? 0
        let slice = Array(items.dropFirst(start).prefix(limit))
        let next = start + slice.count < items.count ? String(start + slice.count) : nil
        return Envelope.Items(items: slice, nextCursor: next, total: value("total") == "true" ? items.count : nil)
    }

    /// The server's orders: items without the value come last either way.
    private static func sorted(_ items: [NextItem], _ sort: String, ascending: Bool) -> [NextItem] {
        func order<Value: Comparable>(_ value: (NextItem) -> Value?) -> [NextItem] {
            let keyed = items.enumerated().map { (index: $0.offset, item: $0.element, value: value($0.element)) }
            return keyed.sorted { a, b in
                switch (a.value, b.value) {
                case let (x?, y?) where x != y: return ascending ? x < y : x > y
                case (nil, _?): return false
                case (_?, nil): return true
                default: return a.index < b.index
                }
            }.map(\.item)
        }
        switch sort {
        case "title": return order { $0.content.title?.lowercased() }
        case "creator": return order { $0.creatorName?.lowercased() }
        case "length": return order { $0.content.durationSeconds }
        case "published": return order { $0.content.publishedAt }
        case "finished": return order { $0.progress.completedAt }
        case "opened": return items
        default: return order { $0.savedAt }
        }
    }

    private enum Envelope {
        struct Creators: Encodable { var creators: [NextCreatorRecord]; var nextCursor: String? }
        struct Items: Encodable { var items: [NextItem]; var nextCursor: String?; var total: Int? }
        struct Search: Encodable { var items: [Hit]; var nextCursor: String? }
        struct Hit: Encodable {
            struct Match: Encodable { var field: String; var excerpt: String }
            var item: NextItem
            var matches: [Match]
            var score: Double?

            private enum CodingKeys: String, CodingKey { case matches, score }

            func encode(to encoder: Encoder) throws {
                try item.encode(to: encoder)
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(matches, forKey: .matches)
                try c.encodeIfPresent(score, forKey: .score)
            }
        }
        struct Books: Encodable { var books: [NextBook] }
        struct Tags: Encodable { var tags: [NextTag] }
        struct Collections: Encodable { var collections: [NextCollection]; var nextCursor: String? }
        struct Member: Encodable { var position: Int; var item: NextItem }
        struct Ordered: Encodable { var items: [Member]; var nextCursor: String? }
        struct Route: Encodable { var id: String; var url: String; var kind: String; var name: String? }
        struct Source: Encodable { var id: String; var name: String?; var url: String; var routes: [Route] }
        struct Created: Encodable { var id: String; var sourceId: String; var status: String; var jobId: String }
    }

    // MARK: Pictures

    nonisolated(unsafe) private static var pictures: [String: Data] = [:]
    private static let pictureLock = NSLock()

    /// `/art/<palette>/<seed>/<w>x<h>.jpg`.
    private static func image(_ path: String) -> Data {
        pictureLock.lock()
        defer { pictureLock.unlock() }
        if let known = pictures[path] { return known }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 4 else { return Data() }
        let palette = Fixture.Palette(rawValue: parts[1]) ?? .orange
        let seed = UInt64(parts[2]) ?? 1
        let size = parts[3].replacingOccurrences(of: ".jpg", with: "").split(separator: "x").compactMap { Int($0) }
        guard size.count == 2 else { return Data() }
        let data = draw(palette: palette, seed: seed, width: size[0], height: size[1])
        pictures[path] = data
        return data
    }

    /// Overlapping translucent circles in the palette's colours on its darkest one.
    private static func draw(palette: Fixture.Palette, seed: UInt64, width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        var random = seed &* 2862933555777941757 &+ 3037000493
        func next() -> CGFloat {
            random = random &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(random >> 33) / CGFloat(UInt32.max >> 1)
        }
        let colors = palette.colors
        let image = renderer.image { context in
            let cg = context.cgContext
            colors[0].setFill()
            cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let side = CGFloat(max(width, height))
            for index in 0..<14 {
                let color = colors[(index % (colors.count - 1)) + 1]
                color.withAlphaComponent(0.55 + next() * 0.4).setFill()
                let radius = side * (0.12 + next() * 0.32)
                let x = next() * CGFloat(width), y = next() * CGFloat(height)
                cg.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            }
        }
        return image.jpegData(compressionQuality: 0.85) ?? Data()
    }
}

// MARK: - The fixture's library

private enum Fixture {
    enum Palette: String, CaseIterable {
        case orange, teal, pink, indigo, green, gold, rust, slate

        var colors: [UIColor] {
            func c(_ hex: UInt32) -> UIColor {
                UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                        blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
            }
            switch self {
            case .orange: return [c(0x8A3F1C), c(0xE07B39), c(0xF2A65A), c(0xF6D38C), c(0x6E2F17), c(0xC95B2B)]
            case .teal: return [c(0x1F4F63), c(0x2E6B80), c(0x5FA8BF), c(0xA9D6E0), c(0x163A4A), c(0x7FC1D1)]
            case .pink: return [c(0x7A2E5E), c(0xA8487F), c(0xC96FA2), c(0xE3A5C7), c(0x5C2147)]
            case .indigo: return [c(0x2A2F6E), c(0x4652A6), c(0x6B78D1), c(0xA3ACEB), c(0x1C2052)]
            case .green: return [c(0x2F5A23), c(0x4C8A3A), c(0x7DB85F), c(0xC4E3A0), c(0x1F3F17)]
            case .gold: return [c(0x7A5A12), c(0xC79A2A), c(0xE6C35C), c(0xF6E3A3), c(0x5A420C)]
            case .rust: return [c(0x5E2A1A), c(0xA2482B), c(0xD27A4E), c(0xEFB088), c(0x40180E)]
            case .slate: return [c(0x2C3640), c(0x4D5D6B), c(0x7F92A3), c(0xC3CED8), c(0x1B2229)]
            }
        }
    }

    struct Creator {
        var name: String
        var platform: String
        var kind: String
        var url: String
        var palette: Palette
        /// Nil: no picture (a monogram).
        var hasImage = true
        var followable = true
        var source: String? = nil
        var type: String
        var titles: [String]
        var topics: [String]
        /// New in the inbox, open saves (the first `started` started), finished.
        var new = 0
        var open = 0
        var started = 0
        var finished = 0
        var minutes = 20

        var image: String? { hasImage ? Fixture.art(palette, seed: 1, width: 400, height: 400) : nil }
    }

    static let base = "https://next-library-fixture.invalid"

    static func art(_ palette: Palette, seed: Int, width: Int, height: Int) -> String {
        "\(base)/art/\(palette.rawValue)/\(seed)/\(width)x\(height).jpg"
    }

    static let now = Date()

    static func iso(daysAgo: Double) -> String {
        let formatter = ISO8601DateFormatter()
        return formatter.string(from: now.addingTimeInterval(-daysAgo * 86_400))
    }

    static let creators: [Creator] = [
        Creator(
            name: "Northwind Labs", platform: "youtube", kind: "channel",
            url: "https://www.youtube.com/@northwindlabs", palette: .orange, type: "video",
            titles: ["Why every bridge sings at a different pitch", "I built a wind tunnel out of cardboard",
                     "The hidden math of traffic jams", "What a glacier remembers", "Testing 40-year-old batteries",
                     "How ships float on air bubbles", "The impossible lock that opened itself",
                     "Why concrete cracks in straight lines", "Building a bridge from paper", "The fastest knot",
                     "A clock that runs on rain", "What makes a spring forget"],
            topics: ["Engineering", "Physics", "Materials", "DIY"], new: 3, open: 23, started: 2, finished: 12,
            minutes: 18),
        Creator(
            name: "The Long Field", platform: "spotify", kind: "show",
            url: "https://open.spotify.com/show/longfield", palette: .teal, type: "podcast_episode",
            titles: ["Ep. 142: The farmer who mapped the wind", "Ep. 141: A season without rain",
                     "Ep. 138: Soil is alive (with Dr. Imani Hart)", "Ep. 131: The seed vault",
                     "Ep. 127: Hedgerows", "Ep. 120: What bees count", "Ep. 116: Weather lore",
                     "Ep. 110: The last miller", "Ep. 104: Night shift at the dairy"],
            topics: ["Farming", "Climate", "Engineering"], new: 2, open: 10, started: 1, finished: 9, minutes: 58),
        Creator(
            name: "Ada Moreno", platform: "substack", kind: "publication",
            url: "https://margins.substack.com", palette: .pink, hasImage: false, source: "Margins", type: "article",
            titles: ["Against productivity dashboards", "The case for slower software",
                     "Notes on keeping a work diary", "What we lose when tools guess",
                     "Interfaces that wait for you", "A short defence of settings pages"],
            topics: ["Design", "Software"], open: 8, started: 1, finished: 6, minutes: 8),
        Creator(
            name: "Kestrel", platform: "x", kind: "account", url: "https://x.com/kestrel_dev", palette: .indigo,
            followable: false, type: "post",
            titles: ["Thread: 12 things I learned shipping a sync engine for an offline-first app. 1/ Your clock is lying to you...",
                     "The best API design advice I ever got: make the wrong thing hard to type.",
                     "Thread: how we cut our cold start in half (with numbers) 1/",
                     "Sync is a people problem wearing a distributed systems costume.",
                     "If your retry has no jitter, it is a stampede with extra steps."],
            topics: ["Software", "Sync"], open: 17, finished: 0, minutes: 0),
        Creator(
            name: "Field Notes", platform: "web", kind: "publication", url: "https://fieldnotes.example",
            palette: .green, hasImage: false, followable: true, type: "article",
            titles: ["The farmers who read the soil like a newspaper", "Rain gauges and the people who keep them"],
            topics: ["Farming", "Engineering"], open: 7, started: 1, finished: 4, minutes: 14),
        Creator(
            name: "Slow Money", platform: "apple_podcasts", kind: "show", url: "https://podcasts.apple.com/slow-money",
            palette: .gold, type: "podcast_episode",
            titles: ["Ep. 51: The economics of quiet", "Ep. 50: Interest, explained slowly"],
            topics: ["Economics"], open: 6, finished: 3, minutes: 72),
        Creator(name: "Halfway There", platform: "youtube", kind: "channel", url: "https://www.youtube.com/@halfway",
                palette: .rust, type: "video", titles: ["Welding for beginners", "A lathe from scrap"],
                topics: ["Engineering", "DIY"], open: 6, finished: 2, minutes: 22),
        Creator(name: "Tidewater", platform: "youtube", kind: "channel", url: "https://www.youtube.com/@tidewater",
                palette: .teal, type: "video", titles: ["How locks lift ships", "The tide machine"],
                topics: ["Engineering"], open: 5, finished: 2, minutes: 16),
        Creator(name: "Ferro Works", platform: "youtube", kind: "channel", url: "https://www.youtube.com/@ferro",
                palette: .slate, type: "video", titles: ["Casting iron at home", "Why rust spreads"],
                topics: ["Materials", "Engineering"], open: 8, finished: 4, minutes: 25),
        Creator(name: "Dr. Lattice", platform: "youtube", kind: "channel", url: "https://www.youtube.com/@lattice",
                palette: .indigo, type: "video", titles: ["Crystals you can hear", "The strongest shape"],
                topics: ["Physics", "Engineering"], open: 10, finished: 5, minutes: 14),
        Creator(name: "Small Engines", platform: "youtube", kind: "channel", url: "https://www.youtube.com/@smallengines",
                palette: .orange, type: "video", titles: ["Rebuilding a mower engine"],
                topics: ["Engineering", "DIY"], open: 3, finished: 1, minutes: 31),
        Creator(name: "Quanta Kid", platform: "youtube", kind: "channel", url: "https://www.youtube.com/@quantakid",
                palette: .rust, type: "video", titles: ["Spooky action, slowly", "What a photon knows"],
                topics: ["Physics", "Engineering"], open: 11, finished: 6, minutes: 12),
        Creator(name: "Rivet", platform: "youtube", kind: "channel", url: "https://www.youtube.com/@rivet",
                palette: .gold, type: "video", titles: ["The last riveted bridge"],
                topics: ["Engineering"], open: 4, finished: 2, minutes: 19),
    ]

    static let initialFollows: [String: NextCreatorSubscription] = [
        "Northwind Labs": NextCreatorSubscription(id: "sub_northwind", sourceId: "src_northwind", createdAt: "2026-03-12T09:00:00Z"),
        "The Long Field": NextCreatorSubscription(id: "sub_longfield", sourceId: "src_longfield", createdAt: "2026-01-08T09:00:00Z"),
    ]

    static let blurb = "A conversation about patience, weather and the people who measure both, and what decades of notes in a shed can teach a scientist."

    /// Every item, newest save first across creators (as `GET /v1/items` orders them).
    static let items: [NextItem] = {
        var all: [(Double, NextItem)] = []
        for (creatorIndex, creator) in creators.enumerated() {
            var serial = 0
            func make(status: String, daysAgo: Double, started: Bool, finished: Bool) -> NextItem {
                let index = serial
                serial += 1
                let title = creator.titles[index % creator.titles.count]
                    + (index >= creator.titles.count ? " (\(index / creator.titles.count + 1))" : "")
                let id = "\(creator.name.lowercased().filter(\.isLetter))-\(index)"
                let wide = creator.type == "video" || creator.type == "article"
                let picture: String? = creator.type == "post" ? nil
                    : creator.type == "article" && index % 2 == 1 ? nil
                    : art(creator.palette, seed: index + 2, width: wide ? 640 : 400, height: wide ? 360 : 400)
                let duration = creator.type == "video" || creator.type == "podcast_episode"
                    ? Double(creator.minutes * 60 + (index % 5) * 300 - 120) : nil
                let read = creator.type == "article" ? creator.minutes + index % 6 : nil
                let threadPosts = creator.type == "post" && title.hasPrefix("Thread") ? 12 - index % 6 : nil
                let progress: NextProgress
                if finished {
                    progress = NextProgress(position: nil, unit: nil, completedAt: iso(daysAgo: daysAgo - 1))
                } else if started, let duration {
                    progress = NextProgress(position: duration * 0.4, unit: "seconds", completedAt: nil)
                } else if started {
                    progress = NextProgress(position: 0.3, unit: "fraction", completedAt: nil)
                } else {
                    progress = NextProgress(position: nil, unit: nil, completedAt: nil)
                }
                let content = NextContent(
                    url: creator.type == "post" ? "https://x.com/kestrel_dev/status/\(4000 + index)"
                        : "\(creator.url)/\(id)",
                    platform: creator.platform, type: creator.type == "post" && threadPosts != nil ? "thread" : creator.type,
                    title: title, creator: NextCreator(name: creator.name, url: creator.url),
                    creatorImageUrl: creator.image, thumbnail: picture,
                    description: creator.type == "podcast_episode" ? blurb
                        : creator.type == "article" ? "Dashboards turn work into weather: something you watch instead of something you do." : nil,
                    summary: nil, durationSeconds: duration, preview: nil, readMinutes: read, threadPosts: threadPosts,
                    id: nil, source: NextSource(name: creator.source ?? creator.name, url: creator.url, kind: nil),
                    chapters: nil, entities: nil, topics: creator.topics,
                    publishedAt: iso(daysAgo: daysAgo + 0.2))
                return NextItem(
                    id: id, status: status, archived: false, savedAt: status == "saved" ? iso(daysAgo: daysAgo) : nil,
                    progress: progress, content: content)
            }
            // Spread each creator's saves out; the mockups' creators get the newest ones.
            let offset = Double(creatorIndex) * 0.37
            for n in 0..<creator.new {
                let item = make(status: "received", daysAgo: [0.1, 1.1, 5.0, 9][n % 4] + offset * 0.01, started: false, finished: false)
                all.append((0, item))
            }
            for n in 0..<creator.open {
                let days = Double(n) * 2.6 + offset
                all.append((days, make(status: "saved", daysAgo: days, started: n < creator.started, finished: false)))
            }
            for n in 0..<creator.finished {
                let days = 20 + Double(n) * 3.1 + offset
                all.append((days, make(status: "saved", daysAgo: days, started: false, finished: true)))
            }
        }
        // `savedAt` newest first; inbox items by arrival.
        return all.sorted { $0.0 < $1.0 }.map(\.1)
    }()

    static let tags: [NextTag] = [
        ("engineering", 42), ("farming", 18), ("sync", 15), ("to-cook", 12), ("climate", 11), ("design", 10),
        ("long-reads", 9), ("with-sam", 8), ("history", 7), ("ai", 6), ("physics", 6), ("diy", 5), ("economics", 4),
    ].map { NextTag(name: $0.0, count: $0.1) } + (0..<18).map { NextTag(name: "tag-\($0 + 1)", count: 3) }

    static let tagsByItem: [String: [String]] = {
        var map: [String: [String]] = [:]
        for item in items {
            let topics = (item.content.topics ?? []).map { $0.lowercased() }
            map[item.id] = topics.filter { topic in tags.contains { $0.name == topic } }
        }
        return map
    }()

    static let collections: [(collection: NextCollection, items: [NextItem])] = {
        func pick(_ creatorNames: [String], _ count: Int) -> [NextItem] {
            var picked: [NextItem] = []
            var round = 0
            while picked.count < count && round < 20 {
                for name in creatorNames {
                    let theirs = items.filter { $0.creatorName == name && $0.status == "saved" }
                    if round < theirs.count, picked.count < count { picked.append(theirs[round]) }
                }
                round += 1
            }
            return picked
        }
        return [
            (NextCollection(id: "col_weekend", name: "Weekend listening"),
             pick(["Northwind Labs", "The Long Field", "Ada Moreno", "Kestrel"], 12)),
            (NextCollection(id: "col_sync", name: "Sync engines"),
             pick(["The Long Field", "Ada Moreno", "Kestrel", "Field Notes"], 8)),
            (NextCollection(id: "col_farm", name: "Farm research"),
             pick(["Ada Moreno", "Kestrel", "Field Notes", "Slow Money"], 15)),
            (NextCollection(id: "col_sam", name: "Read with Sam"),
             pick(["Kestrel", "Field Notes", "Slow Money", "Northwind Labs"], 5)),
        ]
    }()
}

// MARK: - The fixture's books

/// Real titles with drawn covers of different shapes, to see that they are all shown the same
/// size. `-next-fixture-covers <folder>` uses the pictures there instead (`<key>.jpg`).
enum NextLibraryFixtureBooks {
    struct Book {
        var key: String
        var title: String
        var author: String
        var hex: UInt32
        /// The picture's height for a width of 400.
        var height: Int = 600
        var state: NextReadingState?
        var daysAgo: Double = 0

        var itemID: String { "book-\(key)" }
        var coverURL: String { "https://\(NextLibraryFixtureServer.host)/cover/\(key).jpg" }

        func item(_ state: NextReadingState, daysAgo: Double) -> NextItem {
            let since = NextLibraryFixtureBooks.iso(daysAgo)
            let progress = NextProgress(
                position: nil, unit: nil, completedAt: state == .read ? since : nil,
                startedAt: state == .want ? nil : NextLibraryFixtureBooks.iso(daysAgo + (state == .read ? 20 : 0)))
            let content = NextContent(
                url: key == "billion-dollar-whale"
                    ? "https://www.amazon.com/dp/B079WVJZCH" : "https://books.apple.com/us/book/id\(key)",
                platform: "web", type: "book", title: title,
                creator: NextCreator(name: author), thumbnail: coverURL,
                description: "The story behind \(NextBookText.shortTitle(title)), told by \(author): where it began, who was there, and what everyone else missed until it was far too late to matter.",
                publishedAt: "2021-03-09T00:00:00Z")
            return NextItem(
                id: itemID, status: "saved", archived: false, savedAt: NextLibraryFixtureBooks.iso(daysAgo + 1),
                progress: progress, content: content)
        }
    }

    static func iso(_ daysAgo: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(-daysAgo * 86_400))
    }

    static let all: [Book] = [
        Book(key: "book-of-elon", title: "The Book of Elon", author: "Eric Jorgenson", hex: 0xC8102E, state: .reading, daysAgo: 21),
        Book(key: "designing-data-intensive-applications", title: "Designing Data-Intensive Applications", author: "Martin Kleppmann", hex: 0x8C8C8C, height: 525, state: .reading, daysAgo: 39),
        Book(key: "world-of-yesterday", title: "The World of Yesterday", author: "Stefan Zweig", hex: 0x12402E, state: .reading, daysAgo: 17),
        Book(key: "billion-dollar-whale", title: "Billion Dollar Whale: The Man Who Fooled Wall Street, Hollywood, and the World", author: "Tom Wright & Bradley Hope", hex: 0x123A56, height: 604, state: .want, daysAgo: 1),
        Book(key: "when-the-heavens-went-on-sale", title: "When the Heavens Went on Sale", author: "Ashlee Vance", hex: 0x2B4C9B, height: 604, state: .want, daysAgo: 3),
        Book(key: "life-and-fate", title: "Life and Fate", author: "Vasily Grossman", hex: 0xB98B73, height: 640, state: .want, daysAgo: 6),
        Book(key: "frictionless", title: "Frictionless", author: "Nicole Forsgren & Abi Noda", hex: 0x3B2A57, height: 604, state: .want, daysAgo: 9),
        Book(key: "wasteland", title: "Wasteland", author: "Oliver Franklin-Wallis", hex: 0x5D8FB5, state: .want, daysAgo: 12),
        Book(key: "house-of-suns", title: "House of Suns", author: "Alastair Reynolds", hex: 0xB4511B, height: 610, state: .want, daysAgo: 30),
        Book(key: "devils-chessboard", title: "The Devil's Chessboard", author: "David Talbot", hex: 0x1B1B1B, state: .read, daysAgo: 120),
        Book(key: "how-the-mind-works", title: "How the Mind Works", author: "Steven Pinker", hex: 0x2F7F79, height: 610, state: .read, daysAgo: 220),
        Book(key: "learning-domain-driven-design", title: "Learning Domain-Driven Design", author: "Vlad Khononov", hex: 0x9A9A8A, height: 525, state: .read, daysAgo: 310),
        Book(key: "1493", title: "1493: Uncovering the New World Columbus Created", author: "Charles C. Mann", hex: 0x6E9C8F, height: 620, state: .read, daysAgo: 410),
        Book(key: "ai-engineering", title: "AI Engineering", author: "Chip Huyen", hex: 0x8A8078, height: 525, state: .read, daysAgo: 640),
        Book(key: "everything-is-predictable", title: "Everything Is Predictable", author: "Tom Chivers", hex: 0xC76F8E),
        Book(key: "my-inventions", title: "My Inventions", author: "Nikola Tesla", hex: 0xD9441E, height: 660),
        Book(key: "diamond-age", title: "The Diamond Age", author: "Neal Stephenson", hex: 0x3E6B63),
        Book(key: "invention-of-morel", title: "The Invention of Morel", author: "Adolfo Bioy Casares", hex: 0xA44A4A),
    ]

    static let items: [NextItem] = all.compactMap { book in book.state.map { book.item($0, daysAgo: book.daysAgo) } }

    /// Every book as the catalogue answers, with where it is now.
    static func catalogue(_ items: [NextItem]) -> [NextBook] {
        all.map { book in
            let mine = items.first { $0.id == book.itemID }
            return NextBook(
                id: "apple:\(book.key)", title: book.title, author: book.author, cover: book.coverURL,
                itemId: mine?.id, state: mine.flatMap(NextReadingState.of))
        }
    }

    /// Ada Moreno's essays name books; every book came from the first of them.
    static func named(by id: String, books: [NextItem]) -> NextItemBooks {
        if id.hasPrefix("book-") {
            return NextItemBooks(
                from: [
                    NextBookSource(itemId: "adamoreno-0", title: "Favourite books I read this year", creator: "Ada Moreno", type: "article", platform: "substack"),
                ],
                audiobook: id == "book-billion-dollar-whale"
                    ? URL(string: "https://open.spotify.com/show/0000000000000000000000") : nil)
        }
        guard id.hasPrefix("adamoreno") else { return NextItemBooks() }
        let keys = ["when-the-heavens-went-on-sale", "everything-is-predictable", "my-inventions", "wasteland", "diamond-age", "invention-of-morel", "world-of-yesterday", "how-the-mind-works"]
        let known = catalogue(books)
        return NextItemBooks(books: keys.compactMap { key in known.first { $0.id == "apple:\(key)" } })
    }

    static func cover(_ path: String) -> Data {
        let key = path.dropFirst("/cover/".count).replacingOccurrences(of: ".jpg", with: "")
        if let folder = ScreenshotNextLibraryShell.argument("-next-fixture-covers"),
           let data = FileManager.default.contents(atPath: "\(folder)/\(key).jpg") { return data }
        guard let book = all.first(where: { $0.key == key }) else { return Data() }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 400, height: book.height)
        let color = UIColor(
            red: CGFloat(book.hex >> 16 & 0xFF) / 255, green: CGFloat(book.hex >> 8 & 0xFF) / 255,
            blue: CGFloat(book.hex & 0xFF) / 255, alpha: 1)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let title = NSAttributedString(string: NextBookText.shortTitle(book.title), attributes: [
                .font: UIFont.systemFont(ofSize: 50, weight: .black), .foregroundColor: UIColor.white,
            ])
            title.draw(in: CGRect(x: 44, y: 60, width: 320, height: 360))
            let author = NSAttributedString(string: book.author, attributes: [
                .font: UIFont.systemFont(ofSize: 26, weight: .medium), .foregroundColor: UIColor.white.withAlphaComponent(0.8),
            ])
            author.draw(in: CGRect(x: 44, y: size.height - 100, width: 320, height: 80))
        }.jpegData(compressionQuality: 0.85) ?? Data()
    }
}
#endif
