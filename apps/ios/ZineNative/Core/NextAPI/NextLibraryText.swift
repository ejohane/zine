import Foundation

// Words and small decisions shared by the Library page and the creator page: row meta lines,
// thumbnail shapes, day words and the deterministic colours of creators without a picture.

enum NextLibraryText {
    /// "Today", "Yesterday", else "2 Dec" ("2 Dec 2025" outside this year).
    static func dayWord(_ iso: String?, now: Date = Date(), timeZone: TimeZone = .current) -> String? {
        guard let iso, let date = NextBookmarkText.parseDate(iso, timeZone: timeZone) else { return nil }
        let calendar = NextBookmarkFormatters.calendar(timeZone)
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        return NextBookmarkText.dayLabel(iso, now: now, timeZone: timeZone)
    }

    /// "1 hr 5 min" for a total of minutes; nil for none.
    static func totalTime(minutes: Int) -> String? {
        guard minutes > 0 else { return nil }
        return NextBookmarkText.lengthLabel(Double(minutes) * 60)
    }

    /// What is left of a started item: "9 min left". Seconds for audio and video; a fraction of
    /// the reading time for an article.
    static func left(_ item: NextItem) -> String? {
        guard item.progress.completedAt == nil, let position = item.progress.position, position > 0 else { return nil }
        if item.progress.unit == "seconds", let duration = item.content.durationSeconds, duration > 0 {
            return NextBookmarkText.lengthLabel(max(60, duration - position)).map { "\($0) left" }
        }
        if item.progress.unit == "fraction", position < 1, let minutes = item.content.readMinutes, minutes > 0 {
            return "\(max(1, Int((Double(minutes) * (1 - position)).rounded()))) min left"
        }
        return nil
    }

    /// How far through a started item is, 0...1; nil when not started or finished.
    static func progressFraction(_ item: NextItem) -> Double? {
        guard item.progress.completedAt == nil, let position = item.progress.position, position > 0 else { return nil }
        if item.progress.unit == "fraction" { return min(1, position) }
        if item.progress.unit == "seconds", let duration = item.content.durationSeconds, duration > 0 {
            return min(1, position / duration)
        }
        return nil
    }

    /// The item's length as a list says it: "18 min", "8 min read", "12 posts", or nil.
    static func length(_ item: NextItem) -> String? {
        let content = item.content
        switch NextBookmarkText.kindOf(content.type) {
        case .video, .podcast: return NextBookmarkText.lengthLabel(content.durationSeconds)
        case .article: return NextBookmarkText.readLabel(content.readMinutes)
        case .post:
            if let posts = content.threadPosts, posts > 1 { return "\(posts) posts" }
            return nil
        case .book: return nil
        }
    }

    /// Where an item lives, for a meta line: "YouTube", "Spotify", "Substack", "X", else "Web".
    static func service(_ item: NextItem) -> String {
        let name = NextBookmarkText.sourceName(platform: item.content.platform ?? "", url: item.content.url)
        guard let name, !name.contains(".") else {
            let host = NextBookmarkText.hostOf(item.content.url)
            if host == "podcasts.apple.com" { return "Apple Podcasts" }
            return "Web"
        }
        return name
    }

    /// The creator line of a Library row: "Ada Moreno · Margins" when the publication differs from
    /// the writer, else the creator's name.
    static func creatorLine(_ item: NextItem) -> String? {
        let creator = item.creatorName
        let source = NextBookmarkPage.trimmed(item.content.source?.name)
        switch (creator, source) {
        case let (creator?, source?) where source.caseInsensitiveCompare(creator) != .orderedSame:
            return "\(creator) · \(source)"
        case let (creator?, _): return creator
        case let (nil, source?): return source
        default: return nil
        }
    }

    /// The second muted line of a Library row: "18 min · YouTube", "23 min left · Spotify",
    /// "12 posts · X".
    static func libraryMeta(_ item: NextItem) -> String {
        [left(item) ?? length(item), service(item)].compactMap { $0 }.joined(separator: " · ")
    }

    /// Who made a Library row's save, and what it says after: its length, what is left ("23 min
    /// left", or "34% read" without a length), or the list a book is on.
    static func denseLine(_ item: NextItem) -> (name: String?, detail: String?) {
        let book = NextBookmarkText.kindOf(item.content.type) == .book ? NextReadingState.of(item)?.title : nil
        // With no one named, the site, as on Home.
        let place = service(item) == "Web" ? NextBookmarkPage.trimmed(NextBookmarkText.hostOf(item.content.url)) : nil
        return (item.creatorName ?? NextBookmarkPage.trimmed(item.content.source?.name) ?? place ?? service(item),
                book ?? left(item) ?? share(item) ?? length(item))
    }

    /// "34% read" for a started article whose reading time is not known.
    private static func share(_ item: NextItem) -> String? {
        guard item.progress.unit == "fraction", let fraction = progressFraction(item), fraction < 1 else { return nil }
        return "\(max(1, Int((fraction * 100).rounded())))% read"
    }

    /// Whether a Library row's detail says how far along it is, rather than how long it is.
    static func isUnderWay(_ item: NextItem) -> Bool {
        if NextBookmarkText.kindOf(item.content.type) == .book { return NextReadingState.of(item) == .reading }
        return left(item) != nil || share(item) != nil
    }

    /// What a save is, for a row with no length to say.
    static func kindWord(_ item: NextItem) -> String {
        switch NextBookmarkText.kindOf(item.content.type) {
        case .video: "Video"
        case .podcast: "Podcast"
        case .article: "Article"
        case .post: "Post"
        case .book: "Book"
        }
    }

    /// The title a row shows; posts stored with their address or author as a title show their words.
    static func title(_ item: NextItem) -> String {
        NextBookmarkPage.siblingLabel(item, creator: item.creatorName)
    }

    /// FNV-1a over the name's UTF-8, so a creator's colour is the same on every device and run.
    static func hash(_ text: String) -> UInt64 {
        var value: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            value ^= UInt64(byte)
            value = value &* 0x100000001b3
        }
        return value
    }

    /// A hue for a name, 0..<1.
    static func hue(for name: String) -> Double {
        Double(hash(name.lowercased()) % 360) / 360
    }

    /// The tile behind a creator's letter when they have no picture.
    static func monogramColor(for name: String) -> NextPageTint.Color {
        NextPageTint.color(hue: hue(for: name), saturation: 0.42, lightness: 0.5)
    }

    /// The page colour for a creator without a picture: their monogram's hue, darkened as the
    /// bookmark page darkens a picture's.
    static func monogramTint(for name: String) -> NextPageTint.Color {
        NextPageTint.color(hue: hue(for: name), saturation: 0.45, lightness: 0.22)
    }

    /// The monogram's letter: the name's first letter or digit, upper case; "?" for none.
    static func monogram(_ name: String) -> String {
        let stripped = name.drop { !$0.isLetter && !$0.isNumber }
        return stripped.first.map { String($0).uppercased() } ?? "?"
    }
}

/// How a row's picture is shaped, by content type.
enum NextThumbnailShape: Hashable, Sendable {
    /// 16:9: video and articles.
    case wide
    /// Square: show art.
    case square
    /// Upright, two by three: a book's cover.
    case cover
    /// A soft glass tile with the author's avatar in the middle: posts.
    case avatarTile

    static func of(_ type: String) -> NextThumbnailShape {
        switch NextBookmarkText.kindOf(type) {
        case .video, .article: .wide
        case .podcast: .square
        case .post: .avatarTile
        case .book: .cover
        }
    }
}

/// Picture rules for a row, so every list agrees.
enum NextRowPicture {
    /// The address a row draws: the item's picture; for a post, its author's avatar.
    static func url(_ item: NextItem) -> String? {
        let content = item.content
        if NextBookmarkText.kindOf(content.type) == .post { return content.creatorImageUrl ?? content.thumbnail }
        return content.thumbnail
    }
}
