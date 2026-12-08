#if DEBUG
import Foundation
import UIKit

/// `-next-perf-fixture`: a production-sized account for timing new Home and the bookmark page,
/// served by `NextHomeFixtureServer` in place of its small screenshot data. 160 open saves across
/// the four formats (pictures at real sizes: 1280×720 for videos and articles, 600×600 podcast
/// covers, 1200×800 post pictures, 400×400 avatars), 24 things in the inbox, 24 finished saves,
/// an edition with Recently opened, Just saved, four collections and The ones that got away,
/// pages of 30 with cursors, and items with chapters, links, people, topics and notes. Changes
/// (finish, bookmark, notes) are kept for the run, so a re-read shows them.
///
/// Latency: `-next-fixture-latency-ms <ms>` for every API answer (300 by default, as the small
/// fixture always had) and `-next-fixture-image-latency-ms <ms>` for every picture (0 by
/// default). Pictures are JPEGs generated once per size and colour at first use.
enum NextPerfFixture {
    /// Settable so in-app tests can serve this account (its "More from" lists among it).
    nonisolated(unsafe) static var isActive = ProcessInfo.processInfo.arguments.contains("-next-perf-fixture")

    static let apiLatency: Double = milliseconds("-next-fixture-latency-ms") ?? 300
    static let imageLatency: Double = milliseconds("-next-fixture-image-latency-ms") ?? 0

    private static func milliseconds(_ name: String) -> Double? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return Double(arguments[index + 1])
    }

    static let host = "next-home-fixture.invalid"

    struct Answer {
        var status = 200
        var body: Data
        var contentType = "application/json"
        var isImage = false
    }

    // MARK: Data

    private struct Entry {
        var id: String
        var type: String
        var title: String
        var creator: String
        var platform: String
        var status: String
        var archived = false
        var completedAt: String?
        var savedAt: String
        var thumbnail: String?
        var avatar: String
        var seconds: Int?
        var readMinutes: Int?
        var notes: [[String: Any]] = []
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var entries: [Entry] = makeEntries()

    private static let kinds: [(type: String, platform: String, creators: [String])] = [
        ("article", "web", ["The Atlantic", "Aeon", "Wired", "The New Yorker", "Longreads"]),
        ("video", "youtube", ["Veritasium", "Kurzgesagt", "Tom Scott", "Practical Engineering"]),
        ("podcast_episode", "spotify", ["Hardcore History", "99% Invisible", "Radiolab"]),
        ("post", "x", ["Ada", "Grace", "Linus"]),
    ]

    private static let words = [
        "night", "bus", "paper", "map", "lighthouse", "attention", "seed", "vault", "bridge", "footnote",
        "corner", "shop", "glacier", "engine", "river", "clock", "sand", "steppe", "siege", "winter",
        "silk", "road", "legion", "typewriter", "morning", "moon", "stop", "sign", "harbour", "signal",
    ]

    private static func title(_ index: Int) -> String {
        let a = words[index % words.count], b = words[(index * 7 + 3) % words.count]
        let c = words[(index * 13 + 5) % words.count]
        return "The \(a) and the \(b): what a \(c) teaches us, part \(index + 1)"
    }

    private static func makeEntries() -> [Entry] {
        var out: [Entry] = []
        func add(_ index: Int, status: String, completed: Bool) {
            let kind = kinds[index % kinds.count]
            let creator = kind.creators[(index / kinds.count) % kind.creators.count]
            let day = 1 + (index / 6) % 28
            let thumbnail: String? = switch kind.type {
            // Some videos have YouTube's 4:3 thumbnail with black bars baked in (hqdefault).
            case "video" where index % 8 == 1: "/img/480x360/\(index).jpg"
            case "video", "article": "/img/1280x720/\(index).jpg"
            case "podcast_episode": "/img/600x600/\(index).jpg"
            default: index % 3 == 0 ? "/img/1200x800/\(index).jpg" : nil
            }
            out.append(Entry(
                id: "perf-\(kind.type)-\(index)", type: kind.type, title: title(index), creator: creator,
                platform: kind.platform, status: status,
                completedAt: completed ? "2026-11-20T09:00:00.000Z" : nil,
                savedAt: String(format: "2026-%02d-%02dT%02d:00:00.000Z", 11 - (index / 170), day, index % 24),
                thumbnail: thumbnail.map { "https://\(host)" + $0 },
                avatar: "https://\(host)/img/400x400/\(abs(creator.hashValue % 1000) + 10_000).jpg",
                seconds: kind.type == "article" ? nil : 600 + index * 97 % 5400,
                readMinutes: kind.type == "article" ? 4 + index % 25 : nil))
        }
        for index in 0..<160 { add(index, status: "saved", completed: false) }
        for index in 160..<184 { add(index, status: "received", completed: false) }
        for index in 184..<208 { add(index, status: "saved", completed: true) }
        // Avatars by creator name, stable within a run (`hashValue` is seeded per process).
        var avatars: [String: String] = [:]
        for index in out.indices {
            let creator = out[index].creator
            let seed = avatars[creator] ?? "https://\(host)/img/400x400/\(10_000 + avatars.count).jpg"
            avatars[creator] = seed
            out[index].avatar = seed
        }
        return out
    }

    private static func link(_ entry: Entry) -> String {
        entry.type == "post"
            ? "https://x.com/\(entry.creator.lowercased())/status/\(entry.id.hashValue & 0xFFFFFF)"
            : "https://example.com/\(entry.id)"
    }

    private static func json(_ entry: Entry, detail: Bool) -> [String: Any] {
        var content: [String: Any] = [
            "url": link(entry), "type": entry.type, "platform": entry.platform, "title": entry.title,
            "creator": entry.creator, "creatorImageUrl": entry.avatar,
            "preview": entry.title + ". A short preview of what this is about, long enough to fill two lines.",
            "summary": "Zine's summary: \(entry.title.lowercased()), in three sentences that say what it is about.",
            "publishedAt": entry.savedAt,
        ]
        if let thumbnail = entry.thumbnail { content["thumbnail"] = thumbnail }
        if let seconds = entry.seconds { content["durationSeconds"] = seconds }
        if let minutes = entry.readMinutes { content["readMinutes"] = minutes }
        // As the API: lists, Home cards and the item all carry the description (Home cards since
        // "Home cards carry what the bookmark page opens with"); only the item has the rest below.
        let links = (1...10).map { "https://example.com/links/\(entry.id)/\($0)" }
        content["description"] = """
        \(entry.title). A longer description from the creator, the kind that runs on for a few \
        paragraphs and mentions everything that was discussed along the way.

        Links mentioned:
        \(links.map { "- Source \($0.suffix(2)): \($0)" }.joined(separator: "\n"))
        """
        if detail {
            if entry.type == "video" || entry.type == "podcast_episode" {
                content["chapters"] = (0..<8).map { ["startSeconds": $0 * 300, "title": "Chapter \($0 + 1): \(words[$0])"] }
            }
            content["entities"] = [
                ["name": entry.creator, "kind": "person"], ["name": "Margaret Hamilton", "kind": "person"],
                ["name": "Alan Kay", "kind": "person"], ["name": "Bell Labs", "kind": "company"],
                ["name": "Apollo 11", "kind": "event"],
            ]
            content["topics"] = ["History", "Engineering", "Design", "Cities"]
            if entry.type == "article" {
                // As the single-item read: the article's opening paragraphs.
                content["preview"] = """
                \(entry.title). It began, as these things often do, with a small observation that \
                would not go away: the night bus ran on time only when nobody was watching it.

                Over the following months the question grew into a map of the whole city, drawn \
                by hand on the back of old timetables, and then into something else entirely.

                What follows is an account of that map, the people who helped draw it, and what \
                it says about how we pay attention to the places we pass through every day.
                """
            }
            content["source"] = ["name": entry.creator, "url": "https://example.com/\(entry.creator)"]
        }
        var item: [String: Any] = [
            "id": entry.id, "status": entry.status, "archived": entry.archived, "savedAt": entry.savedAt,
            "progress": ["position": NSNull(), "unit": NSNull(), "completedAt": entry.completedAt.map { $0 as Any } ?? NSNull()],
            "content": content,
            // Home cards and items alike; the fixture keeps no conversations.
            "enrichment": ["fields": [:] as [String: Any]],
        ]
        if detail {
            item["context"] = [
                ["id": "ctx-1-\(entry.id)", "text": "Came up in a conversation about attention.", "origin": "explicit"],
                ["id": "ctx-2-\(entry.id)", "text": "Worth a second listen for the middle part.", "origin": "explicit"],
            ] + entry.notes
            item["occurrences"] = [["route": "subscription", "createdAt": entry.savedAt]]
        }
        return item
    }

    private static func isOpenSave(_ entry: Entry) -> Bool {
        entry.status == "saved" && !entry.archived && entry.completedAt == nil
    }

    // MARK: Answers

    /// The answer for a request to the fixture host, or nil to leave it to the small fixture.
    static func answer(_ request: URLRequest) -> Answer? {
        guard isActive, let url = request.url else { return nil }
        if url.path.hasPrefix("/img/") { return image(url.path) }
        lock.lock()
        defer { lock.unlock() }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in query.first { $0.name == name }?.value }
        let method = request.httpMethod ?? "GET"
        if url.path == "/v1/home" { return encode(home()) }
        if url.path.hasPrefix("/v1/items/") {
            let rest = url.path.dropFirst("/v1/items/".count).split(separator: "/").map(String.init)
            guard let index = entries.firstIndex(where: { $0.id == rest.first }) else {
                return Answer(status: 404, body: Data(#"{"error":{"code":"not_found","message":"Not found"}}"#.utf8))
            }
            let body = (try? JSONSerialization.jsonObject(with: bodyData(request))) as? [String: Any] ?? [:]
            switch (method, rest.count > 1 ? rest[1] : nil) {
            case ("GET", nil):
                return encode(json(entries[index], detail: true))
            case ("PATCH", nil):
                if let status = body["status"] as? String { entries[index].status = status }
                if let archived = body["archived"] as? Bool { entries[index].archived = archived }
                return encode(["id": entries[index].id, "status": entries[index].status, "archived": entries[index].archived])
            case ("PATCH", "progress"?):
                let completed = body["completed"] as? Bool ?? false
                entries[index].completedAt = completed ? "2026-12-04T09:00:00.000Z" : nil
                return encode(["position": NSNull(), "unit": NSNull(), "completedAt": entries[index].completedAt.map { $0 as Any } ?? NSNull()])
            case ("POST", "context"?):
                let note: [String: Any] = ["id": "ctx-\(UUID().uuidString)", "text": body["text"] ?? "", "origin": "explicit"]
                entries[index].notes.append(note)
                return Answer(status: 201, body: (try? JSONSerialization.data(withJSONObject: note)) ?? Data())
            default:
                // Materials (thread, transcript, article) are not served.
                return Answer(status: 404, body: Data(#"{"error":{"code":"not_found","message":"None"}}"#.utf8))
            }
        }
        // `/v1/items` with the filters the app sends.
        var list = entries
        if let wanted = value("url") { list = list.filter { Self.link($0) == wanted } }
        let status = value("status") ?? (value("completed") == "true" || value("url") != nil ? nil : "saved")
        if let status { list = list.filter { $0.status == status } }
        if let archived = value("archived") { list = list.filter { $0.archived == (archived == "true") } }
        if let completed = value("completed") { list = list.filter { ($0.completedAt != nil) == (completed == "true") } }
        if let types = value("type")?.split(separator: ",").map(String.init) {
            list = list.filter { types.contains($0.type) }
        }
        if let creator = value("creator") { list = list.filter { $0.creator == creator } }
        if let platform = value("platform") { list = list.filter { $0.platform == platform } }
        let limit = value("limit").flatMap(Int.init) ?? 30
        let start = value("cursor").flatMap(Int.init) ?? 0
        let page = Array(list.dropFirst(start).prefix(limit))
        let next = start + page.count < list.count ? String(start + page.count) : nil
        return encode(["items": page.map { json($0, detail: false) }, "nextCursor": next.map { $0 as Any } ?? NSNull()])
    }

    /// An edition in the API's order: Recently opened, Just saved, four collections and The ones
    /// that got away; every card but the missed ones is also an open save.
    private static func home() -> [String: Any] {
        let open = entries.filter(isOpenSave)
        func cards(_ slice: ArraySlice<Entry>) -> [[String: Any]] { slice.map { json($0, detail: false) } }
        var sections: [[String: Any]] = [
            ["id": "resume", "kind": "resume", "title": "Recently opened", "cards": cards(open.dropFirst(40).prefix(4))],
            ["id": "recent", "kind": "recent", "title": "Just saved", "cards": cards(open.prefix(5))],
        ]
        var offset = 5
        for (number, size) in [3, 5, 7, 9].enumerated() {
            sections.append(["id": "hed_perf-\(number)", "kind": "collection",
                             "title": "A collection of \(size) about \(words[number * 3]) and \(words[number * 3 + 1])",
                             "cards": cards(open.dropFirst(offset).prefix(size))])
            offset += size
        }
        sections.append(["id": "missed", "kind": "missed", "title": "The ones that got away",
                         "cards": cards(open.suffix(8)[...])])
        return ["editionId": "hed_perf", "sections": sections,
                "counts": ["saved": open.count, "inbox": entries.filter { $0.status == "received" }.count,
                           "savedByType": [:] as [String: Int]]]
    }

    private static func encode(_ object: Any) -> Answer {
        Answer(body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8))
    }

    private static func bodyData(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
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

    // MARK: Pictures

    private static let imageLock = NSLock()
    nonisolated(unsafe) private static var pool: [String: Data] = [:]

    /// `/img/<w>x<h>/<seed>.jpg`: a JPEG of that size, one of eight colours by seed.
    private static func image(_ path: String) -> Answer {
        let parts = path.split(separator: "/")
        guard parts.count == 3 else { return Answer(status: 404, body: Data()) }
        let size = parts[1].split(separator: "x").compactMap { Int($0) }
        let seed = Int(parts[2].split(separator: ".")[0]) ?? 0
        guard size.count == 2 else { return Answer(status: 404, body: Data()) }
        let key = "\(size[0])x\(size[1])-\(seed % 8)"
        imageLock.lock()
        defer { imageLock.unlock() }
        if let data = pool[key] { return Answer(body: data, contentType: "image/jpeg", isImage: true) }
        // Kept on disk between runs (apart from the image cache), so only the first run ever
        // spends time drawing them.
        let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "next-perf-fixture-\(key).jpg")
        let data = (try? Data(contentsOf: file))
            ?? makeJPEG(width: size[0], height: size[1], hue: CGFloat(seed % 8) / 8)
        try? data.write(to: file)
        pool[key] = data
        return Answer(body: data, contentType: "image/jpeg", isImage: true)
    }

    /// A photo-like JPEG: a coloured gradient with shapes and grain, so it compresses as a photo
    /// does (about 100 to 250 KB at 1280×720).
    private static func makeJPEG(width: Int, height: Int, hue: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { context in
            let cg = context.cgContext
            let colors = [UIColor(hue: hue, saturation: 0.7, brightness: 0.8, alpha: 1).cgColor,
                          UIColor(hue: hue + 0.08, saturation: 0.5, brightness: 0.3, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
            }
            var random = UInt64(truncatingIfNeeded: width &* 31 &+ height &* 17) &+ UInt64(hue * 1000)
            func next() -> CGFloat {
                random = random &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat(random >> 33) / CGFloat(UInt32.max >> 1)
            }
            for _ in 0..<60 {
                UIColor(hue: hue + next() * 0.2, saturation: next(), brightness: next(), alpha: 0.5).setFill()
                let side = next() * CGFloat(min(width, height)) * 0.4
                cg.fillEllipse(in: CGRect(x: next() * CGFloat(width), y: next() * CGFloat(height), width: side, height: side))
            }
            // Grain, a dot every few pixels.
            for _ in 0..<(width * height / 40) {
                UIColor(white: next(), alpha: 0.25).setFill()
                cg.fill(CGRect(x: Int(next() * CGFloat(width)), y: Int(next() * CGFloat(height)), width: 2, height: 2))
            }
            // 4:3 is YouTube's hqdefault: a 16:9 picture with black bars above and below.
            if width * 3 == height * 4 {
                let bar = CGFloat(height) / 8
                UIColor.black.setFill()
                cg.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: bar))
                cg.fill(CGRect(x: 0, y: CGFloat(height) - bar, width: CGFloat(width), height: bar))
            }
        }
        return image.jpegData(compressionQuality: 0.8) ?? Data()
    }
}
#endif
