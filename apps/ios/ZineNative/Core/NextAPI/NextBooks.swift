import Foundation

// Books (`apps/api/docs/books.md`). A book is an ordinary item of type `book`; what differs is its
// reading state, which is its bookmark and progress read together: want to read is an open save,
// reading one that was started, read one that was finished.

/// Where a book is on the way from "I should read that" to read.
enum NextReadingState: String, Codable, CaseIterable, Hashable, Sendable {
    case want, reading, read

    var title: String {
        switch self {
        case .want: "Want to read"
        case .reading: "Reading"
        case .read: "Read"
        }
    }

    func symbol(filled: Bool) -> String {
        switch self {
        case .want: filled ? "bookmark.fill" : "bookmark"
        case .reading: filled ? "book.fill" : "book"
        case .read: "checkmark"
        }
    }

    /// The state an item's progress says, whether or not it is kept.
    init(progress: NextProgress) {
        self = progress.completedAt != nil ? .read : progress.isStarted ? .reading : .want
    }

    /// A kept book's state; nil for one that is not saved, or was put away.
    static func of(_ item: NextItem) -> NextReadingState? {
        NextBookmarkChange.isBookmarked(item) ? NextReadingState(progress: item.progress) : nil
    }

    /// Where tapping the state it is in already goes: one step back, and from the first off the list.
    func stepBack(wasStarted: Bool) -> NextReadingState? {
        switch self {
        case .want: nil
        case .reading: .want
        case .read: wasStarted ? .reading : .want
        }
    }

    /// The progress an item has once put in this state. A start date already there is kept; the
    /// server has the last word on it, and the item is read again after every change.
    func applied(to progress: NextProgress, at timestamp: String) -> NextProgress {
        var next = progress
        switch self {
        case .want:
            next.startedAt = nil
            next.completedAt = nil
        case .reading:
            next.startedAt = progress.startedAt ?? timestamp
            next.completedAt = nil
        case .read:
            next.completedAt = progress.completedAt ?? timestamp
        }
        return next
    }
}

/// A book of the catalogue, and where it is in your library.
struct NextBook: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var author: String?
    var cover: String?
    var url: String?
    var publishedAt: String?
    var description: String?
    /// Your copy, when there is one, kept or put away.
    var itemId: String?
    var state: NextReadingState?

    init(
        id: String, title: String, author: String? = nil, cover: String? = nil, url: String? = nil,
        publishedAt: String? = nil, description: String? = nil, itemId: String? = nil, state: NextReadingState? = nil
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.cover = cover
        self.url = url
        self.publishedAt = publishedAt
        self.description = description
        self.itemId = itemId
        self.state = state
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, author, cover, url, publishedAt, description, itemId, state
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        author = try? c.decodeIfPresent(String.self, forKey: .author)
        cover = try? c.decodeIfPresent(String.self, forKey: .cover)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        publishedAt = try? c.decodeIfPresent(String.self, forKey: .publishedAt)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        itemId = try? c.decodeIfPresent(String.self, forKey: .itemId)
        state = try? c.decodeIfPresent(NextReadingState.self, forKey: .state)
    }
}

/// A save a book came from.
struct NextBookSource: Codable, Hashable, Identifiable, Sendable {
    var itemId: String
    var title: String?
    var creator: String?
    var type: String?
    var platform: String?

    var id: String { itemId }

    /// "Boyan Slat · X".
    var line: String {
        [creator, NextBookmarkText.sourceName(platform: platform ?? "", url: "")]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// `GET /v1/items/{id}/books`: the books a save names, or for a book, the saves it came from.
struct NextItemBooks: Codable, Hashable, Sendable {
    var books: [NextBook] = []
    var from: [NextBookSource] = []
    /// A book's audiobook on Spotify, when there is one.
    var audiobook: URL?

    init(books: [NextBook] = [], from: [NextBookSource] = [], audiobook: URL? = nil) {
        self.books = books
        self.from = from
        self.audiobook = audiobook
    }

    private enum CodingKeys: String, CodingKey { case books, from, audiobook }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        books = (try? c.decodeIfPresent(NextLossyArray<NextBook>.self, forKey: .books))?.values ?? []
        from = (try? c.decodeIfPresent(NextLossyArray<NextBookSource>.self, forKey: .from))?.values ?? []
        let link = (try? c.decodeIfPresent(String.self, forKey: .audiobook)).flatMap { URL(string: $0) }
        audiobook = link?.scheme == "https" && link?.host() == "open.spotify.com" ? link : nil
    }
}

/// The answer to adding or moving a book.
struct NextBookSaved: Decodable, Hashable, Sendable {
    var itemId: String
    var created: Bool?
    var state: NextReadingState
}

extension NextAPIClient {
    /// `GET /v1/items/{id}/books`.
    func itemBooks(id: String) async throws -> NextItemBooks {
        try await get("/v1/items/" + Self.pathSegment(id) + "/books")
    }

    /// `GET /v1/books/search`: books by title or author, each with where it is in your library.
    func searchBooks(_ text: String) async throws -> [NextBook] {
        struct Answer: Decodable { var books: NextLossyArray<NextBook> }
        let answer: Answer = try await get("/v1/books/search", query: [URLQueryItem(name: "q", value: text)])
        return answer.books.values
    }

    /// `POST /v1/books`: adds a book, or moves your copy of it. `from` is the save that named it.
    func saveBook(id: String, state: NextReadingState, from itemID: String? = nil) async throws -> NextBookSaved {
        struct Body: Encodable, Sendable {
            var bookId: String
            var state: NextReadingState
            var fromItemId: String?
        }
        return try await send("POST", "/v1/books", body: Body(bookId: id, state: state, fromItemId: itemID))
    }

    /// `PATCH /v1/items/{id}/progress` with what puts a saved book in `state`.
    func setReading(itemID: String, _ state: NextReadingState) async throws {
        struct Body: Encodable, Sendable {
            var started: Bool?
            var completed: Bool
        }
        // Finishing says nothing of when it was started: a book marked read from the list never was.
        let body = Body(started: state == .read ? nil : state == .reading, completed: state == .read)
        try await change("PATCH", "/v1/items/" + Self.pathSegment(itemID) + "/progress", body: body)
    }

    /// Your books, put away ones left out: those not finished, then those read.
    func books() async throws -> [NextItem] {
        async let open = allItems(NextItemQuery(archived: false, completed: false, types: ["book"]), cap: 500)
        async let read = allItems(NextItemQuery(archived: false, completed: true, types: ["book"]), cap: 500)
        return try await open.items + read.items
    }
}

/// One of your books as the Books page shows it.
struct NextOwnBook: Identifiable, Hashable, Sendable {
    var item: NextItem
    var state: NextReadingState
    var title: String
    var author: String?
    var cover: String?
    /// "Reading since 2 Dec", "Read 14 Aug"; nil for one waiting to be read.
    var when: String?

    var id: String { item.id }

    init?(_ item: NextItem, now: Date = Date(), timeZone: TimeZone = .current) {
        guard NextBookmarkText.kindOf(item.content.type) == .book, let state = NextReadingState.of(item) else { return nil }
        self.item = item
        self.state = state
        title = NextBookText.shortTitle(NextLibraryText.title(item))
        author = item.creatorName
        cover = item.content.thumbnail
        when = NextBookText.when(state, item.progress, now: now, timeZone: timeZone)
    }
}

struct NextBookYear: Identifiable, Hashable, Sendable {
    var year: Int
    var books: [NextOwnBook]
    var id: Int { year }
}

/// Your books in their three lists.
struct NextBookLists: Hashable, Sendable {
    /// Newest started first.
    var reading: [NextOwnBook] = []
    /// Newest saved first.
    var want: [NextOwnBook] = []
    /// Last read first.
    var read: [NextOwnBook] = []
    var years: [NextBookYear] = []

    var isEmpty: Bool { reading.isEmpty && want.isEmpty && read.isEmpty }
    /// The Library's row of covers: what is being read, then what waits.
    var shelf: [NextOwnBook] { reading + want + read }

    init(_ items: [NextItem] = [], now: Date = Date(), timeZone: TimeZone = .current) {
        var seen = Set<String>()
        let books = items.filter { seen.insert($0.id).inserted }
            .compactMap { NextOwnBook($0, now: now, timeZone: timeZone) }
        func newest(_ state: NextReadingState, _ time: (NextItem) -> String?) -> [NextOwnBook] {
            let dated = books.enumerated().filter { $0.element.state == state }.map { offset, book in
                (offset, book, time(book.item).flatMap { NextBookmarkText.parseDate($0, timeZone: timeZone) } ?? .distantPast)
            }
            return dated.sorted { $0.2 == $1.2 ? $0.0 < $1.0 : $0.2 > $1.2 }.map(\.1)
        }
        reading = newest(.reading) { $0.progress.startedAt ?? $0.savedAt }
        want = newest(.want) { $0.savedAt }
        read = newest(.read) { $0.progress.completedAt }
        let calendar = NextBookmarkFormatters.calendar(timeZone)
        for book in read {
            guard let date = book.item.progress.completedAt.flatMap({ NextBookmarkText.parseDate($0, timeZone: timeZone) })
            else { continue }
            let year = calendar.component(.year, from: date)
            if years.last?.year == year {
                years[years.count - 1].books.append(book)
            } else {
                years.append(NextBookYear(year: year, books: [book]))
            }
        }
    }

    func list(_ state: NextReadingState) -> [NextOwnBook] {
        switch state {
        case .want: want
        case .reading: reading
        case .read: read
        }
    }
}

/// One heading of Home's Books page and the covers under it.
struct NextHomeBookSection: Identifiable, Hashable, Sendable {
    var title: String
    var books: [NextOwnBook]
    /// What is being read stands beside its words; the rest are covers.
    var isReading = false

    var id: String { title }

    /// Reading, then want to read; with the filter button's options, finished and archived ones
    /// after them, and each list the other way round.
    static func sections(_ saves: [NextItem], options: NextHomeListOptions) -> [NextHomeBookSection] {
        let shown = saves.filter(options.keeps)
        let lists = NextBookLists(shown.filter { !$0.archived })
        let archived = shown.filter(\.archived).compactMap { item in
            var kept = item
            kept.archived = false
            return NextOwnBook(kept).map { book in
                var book = book
                book.item = item
                return book
            }
        }
        func ordered(_ books: [NextOwnBook]) -> [NextOwnBook] { options.sort == .oldest ? books.reversed() : books }
        return [
            NextHomeBookSection(title: NextReadingState.reading.title, books: ordered(lists.reading), isReading: true),
            NextHomeBookSection(title: NextReadingState.want.title, books: ordered(lists.want)),
            NextHomeBookSection(title: NextReadingState.read.title, books: ordered(lists.read)),
            // Already in the order asked for.
            NextHomeBookSection(title: "Archived", books: archived),
        ].filter { !$0.books.isEmpty }
    }
}

/// Opening the Kindle app for a book. Amazon does not document the links, and the app only comes to
/// the front without opening the book: four forms tried on an iPhone, 28 Dec 2026. They still name
/// the book, in case Kindle goes back to opening it.
enum NextKindle {
    /// The number of the Kindle edition an Amazon link names. A printed book's number is its
    /// ISBN, which Kindle does not know.
    static func asin(in link: String) -> String? {
        guard let url = URL(string: link), let host = url.host()?.lowercased() else { return nil }
        guard host.range(of: #"^((www|m|smile)\.)?amazon\.[a-z]{2,3}(\.[a-z]{2})?$"#, options: .regularExpression) != nil
        else { return nil }
        let parts = url.path().split(separator: "/").map(String.init)
        guard let marker = parts.lastIndex(where: { ["dp", "product", "d"].contains($0) }), marker + 1 < parts.count
        else { return nil }
        let asin = parts[marker + 1].uppercased()
        return asin.range(of: "^B[0-9A-Z]{9}$", options: .regularExpression) == nil ? nil : asin
    }

    static func url(link: String) -> URL? {
        asin(in: link).flatMap { URL(string: "kindle://book?action=open&asin=\($0)") }
    }

    /// The same as an https link the Kindle app claims, which a widget can open without passing
    /// through Zine. Without the app, Amazon's page there leads to its web reader.
    static func webURL(link: String) -> URL? {
        asin(in: link).flatMap { URL(string: "https://read.amazon.com/application/book?action=open&asin=\($0)") }
    }

    /// Whether a link opened from the widget went to Kindle, in either form.
    static func opens(_ url: URL) -> Bool {
        url.scheme == "kindle" || (url.host() == "read.amazon.com" && url.path().hasPrefix("/application"))
    }

    /// The Kindle Store's search for a book saved as another edition or from another site: nothing
    /// Zine can ask knows a book's Kindle number (Open Library has none, and Amazon refuses servers).
    static func search(title: String, author: String?) -> URL? {
        var parts = URLComponents(string: "https://www.amazon.com/s")
        let words = [NextBookText.shortTitle(title), author].compactMap { $0 }.joined(separator: " ")
        parts?.queryItems = [URLQueryItem(name: "k", value: words), URLQueryItem(name: "i", value: "digital-text")]
        return parts?.url
    }
}

enum NextBookText {
    /// A title without its subtitle, for under a cover: "Billion Dollar Whale".
    static func shortTitle(_ title: String) -> String {
        guard let colon = title.range(of: ": ") else { return title }
        let head = title[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
        return head.count >= 3 ? head : title
    }

    static func when(
        _ state: NextReadingState, _ progress: NextProgress, now: Date = Date(), timeZone: TimeZone = .current
    ) -> String? {
        switch state {
        case .want: nil
        case .reading:
            NextBookmarkText.dayLabel(progress.startedAt, now: now, timeZone: timeZone).map { "Reading since \($0)" }
        case .read:
            NextBookmarkText.dayLabel(progress.completedAt, now: now, timeZone: timeZone).map { "Read \($0)" }
        }
    }

    /// The hero's facts: when it was started or finished, else the year it came out and the shop.
    /// `state` is the one shown, which a tap moves before the server has answered with its date:
    /// until then the date is now's, so the line never falls back to the shop on its way.
    static func facts(_ item: NextItem, state: NextReadingState?, source: String?, now: Date = Date()) -> [String] {
        if let state, let when = when(state, state.applied(to: item.progress, at: now.ISO8601Format()), now: now) {
            return ["Book", when]
        }
        let year = item.content.publishedAt.map { String($0.prefix(4)) }.flatMap { Int($0) == nil ? nil : $0 }
        return ["Book", year, source].compactMap { $0 }
    }
}

/// The Books page's columns. Every cover on a page is one size, whatever shape its picture is.
struct NextBookGrid: Equatable, Sendable {
    var width: CGFloat

    var margin: CGFloat { NextHomeLayout(pageWidth: width).margin }
    var content: CGFloat { max(0, width - 2 * margin) }
    let gap: CGFloat = 16
    /// Never fewer than three across; more as the page widens.
    var columns: Int { max(3, Int((content + gap) / (112 + gap))) }
    var coverWidth: CGFloat {
        max(0, ((content - gap * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down))
    }
    /// What is being read stands two across where there is room for its words.
    var readingColumns: Int { content >= 500 ? 2 : 1 }
}
