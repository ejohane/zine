import Foundation

// Words on the bookmark page, ported from apps/next-web (`bookmark.ts`). Keep the two in step:
// the web app is where the page is tried first. Patterns are written as on the web, with `\d`
// and `\w` spelled out as ASCII and `$` as `\z`, so they match what JavaScript matches.

enum NextBookmarkKind: String, Hashable, Sendable {
    case article, video, podcast, post, book
}

/// The mark beside the bookmark page's "Open": one of the app's service marks (an asset name) or
/// an SF Symbol.
enum NextBookmarkSourceMark: Hashable, Sendable {
    case asset(String)
    case symbol(String)
}

/// A link a description names, such as "Replit https://replit.com".
struct NextEpisodeLink: Hashable, Sendable {
    var label: String
    var url: String
    var host: String
}

/// A run of post text, with an address when it is a link or @mention.
struct NextTextPart: Hashable, Sendable {
    var text: String
    var href: String?
}

/// A creator as a name and an X handle ("@name"), either of which may be missing.
struct NextCreatorParts: Hashable, Sendable {
    var name: String?
    var handle: String?
}

enum NextBookmarkText {
    static func kindOf(_ type: String) -> NextBookmarkKind {
        switch type {
        case "video": .video
        case "podcast_episode", "show": .podcast
        case "post", "thread", "account": .post
        case "book": .book
        default: .article
        }
    }

    /// The host without "www.", or "" for something that is not an absolute URL.
    static func hostOf(_ url: String) -> String {
        guard let parsed = URL(string: url), parsed.scheme != nil,
              let host = parsed.host(percentEncoded: false), !host.isEmpty
        else { return "" }
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    /// "1 hr 14 min", "57 min". Nothing for a missing or zero length.
    static func lengthLabel(_ seconds: Double?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let minutes = max(1, Int(jsRound(seconds / 60)))
        let hours = minutes / 60
        guard hours > 0 else { return "\(minutes) min" }
        return minutes % 60 > 0 ? "\(hours) hr \(minutes % 60) min" : "\(hours) hr"
    }

    /// "4:04", "1:01:40".
    static func chapterStamp(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = (s % 3600) / 60
        let rest = pad(s % 60)
        return h > 0 ? "\(h):\(pad(m)):\(rest)" : "\(m):\(rest)"
    }

    /// A YouTube link that starts at the chapter; other services cannot be opened part-way.
    static func chapterURL(_ url: String, platform: String, seconds: Double) -> String? {
        guard platform == "youtube", var parts = URLComponents(string: url),
              parts.scheme != nil, parts.host != nil
        else { return nil }
        let stamp = "\(max(0, Int(seconds.rounded(.down))))s"
        // As `searchParams.set`: the first "t" keeps its place, any others go, or it is appended.
        var items = parts.queryItems ?? []
        if let first = items.firstIndex(where: { $0.name == "t" }) {
            items[first].value = stamp
            items = items.enumerated().filter { $0.offset == first || $0.element.name != "t" }.map(\.element)
        } else {
            items.append(URLQueryItem(name: "t", value: stamp))
        }
        parts.queryItems = items
        if parts.path.isEmpty { parts.path = "/" }
        return parts.string
    }

    /// "23 Nov", or "23 Nov 2025" outside the current year, as en-GB writes it.
    static func dayLabel(_ iso: String?, now: Date = Date(), timeZone: TimeZone = .current) -> String? {
        guard let iso, let date = parseDate(iso, timeZone: timeZone) else { return nil }
        let calendar = NextBookmarkFormatters.calendar(timeZone)
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return NextBookmarkFormatters.day(timeZone, withYear: !sameYear).string(from: date)
    }

    private static let services = ["youtube": "YouTube", "spotify": "Spotify", "x": "X", "substack": "Substack"]

    /// Where an item lives, for the hero's facts: the service's name ("YouTube"), else the site's
    /// host ("example.com"), else nothing.
    static func sourceName(platform: String, url: String) -> String? {
        if let service = services[platform] { return service }
        let host = hostOf(url)
        if host == "x.com" || host == "twitter.com" { return "X" }
        if host == "youtube.com" || host == "youtu.be" || host.hasSuffix(".youtube.com") { return "YouTube" }
        if host.hasSuffix("spotify.com") { return "Spotify" }
        return host.isEmpty ? nil : host
    }

    /// How long ago, as a show's episode list says it: "Today", "2d ago" within the week, else
    /// the day ("23 Nov").
    static func agoLabel(_ iso: String?, now: Date = Date(), timeZone: TimeZone = .current) -> String? {
        guard let iso, let date = parseDate(iso, timeZone: timeZone) else { return nil }
        let calendar = NextBookmarkFormatters.calendar(timeZone)
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return date > now ? dayLabel(iso, now: now, timeZone: timeZone) : "Today" }
        if days < 7 { return "\(days)d ago" }
        return dayLabel(iso, now: now, timeZone: timeZone)
    }

    /// "12 min read".
    static func readLabel(_ minutes: Int?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        return "\(minutes) min read"
    }

    /// What the main button says: "Open in YouTube" for a service with a name, "Open example.com"
    /// for any other site.
    static func actionLabel(platform: String, url: String) -> String {
        if let service = services[platform] { return "Open in \(service)" }
        let host = hostOf(url)
        return host.isEmpty ? "Open" : "Open \(host)"
    }

    /// The platform's mark beside the main button's "Open": the app's own service marks for
    /// YouTube, Spotify, X and Substack (as on the Library bookmark page), the podcast apps'
    /// symbols the Library page uses, and a compass for any other site. Known by the item's
    /// platform, else by its link's host.
    static func sourceMark(platform: String, url: String) -> NextBookmarkSourceMark {
        let host = hostOf(url)
        func on(_ domain: String) -> Bool { host == domain || host.hasSuffix(".\(domain)") }
        switch platform {
        case "youtube": return .asset("YouTubeLogo")
        case "spotify": return .asset("SpotifyLogo")
        case "x": return .asset("XLogo")
        case "substack": return .asset("SubstackLogo")
        default: break
        }
        if on("youtube.com") || host == "youtu.be" { return .asset("YouTubeLogo") }
        if on("spotify.com") { return .asset("SpotifyLogo") }
        if host == "x.com" || host == "twitter.com" || host == "mobile.twitter.com" { return .asset("XLogo") }
        if on("substack.com") { return .asset("SubstackLogo") }
        if host == "podcasts.apple.com" { return .symbol("dot.radiowaves.left.and.right") }
        if host == "overcast.fm" { return .symbol("cloud.fill") }
        if host == "castro.fm" { return .symbol("tray.full.fill") }
        if host == "pca.st" || host == "pocketcasts.com" { return .symbol("waveform.circle.fill") }
        return .symbol("safari.fill")
    }

    /// "KW" for "Ken Wheeler": the first and last words' first letters.
    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace })
        let first = words.first?.first.map(String.init) ?? ""
        let last = words.count > 1 ? words.last!.first.map(String.init) ?? "" : ""
        return (first + last).uppercased()
    }

    private static let urlPattern = regex(#"https?://[^\s<>"')\]]+"#)
    private static let stampLine = regex(#"^\(?[0-9]{1,2}:[0-9]{2}(?::[0-9]{2})?\)?\s"#)
    private static let sectionLine = regex(
        #"^(chapters?|timestamps?|links?\b|subscribe\b|follow\b|hosts?\b|sponsors?\b)"#, .caseInsensitive)
    private static let bareLink = regex(#"^https?://\S+\z"#)
    private static let trailingPunctuation = regex(#"[.,;:!?]+\z"#)

    /// The part of a description that reads as prose: everything before the first chapter list,
    /// heading such as "CHAPTERS" or "LINKS", or line that is only a link.
    static func aboutText(_ description: String?) -> String {
        guard let description, !description.isEmpty else { return "" }
        var kept: [String] = []
        for line in description.components(separatedBy: "\n") {
            let text = trim(line)
            if test(stampLine, text) || test(sectionLine, text) || test(bareLink, text) { break }
            kept.append(line)
        }
        let about = trim(kept.joined(separator: "\n"))
        return about.isEmpty ? trim(description) : about
    }

    /// Links a description names, one per line ("Replit https://replit.com"), in order. A line with
    /// several links, or with no words before its link, is somebody's social list rather than
    /// something from the episode, so it is skipped.
    static func episodeLinks(_ description: String?) -> [NextEpisodeLink] {
        guard let description, !description.isEmpty else { return [] }
        var seen = Set<String>()
        var links: [NextEpisodeLink] = []
        for line in description.components(separatedBy: "\n") {
            let found = matches(urlPattern, line)
            guard found.count == 1 else { continue }
            let raw = (line as NSString).substring(with: found[0].range)
            let url = replace(trailingPunctuation, in: raw, with: "")
            let before = (line as NSString).substring(to: (line as NSString).range(of: raw).location)
            let label = trim(replace(labelHead, in: replace(labelTail, in: before, with: ""), with: ""))
            let host = hostOf(url)
            if label.isEmpty || label.utf16.count > 80 || host.isEmpty || seen.contains(url) { continue }
            seen.insert(url)
            links.append(NextEpisodeLink(label: label, url: url, host: host))
        }
        return links
    }

    private static let labelTail = regex(#"[\s:–—|-]+\z"#)
    private static let labelHead = regex(#"^[\s•*–—-]+"#)

    /// A post's words as written, with the escapes X stores undone. Short links are kept.
    static func postText(_ text: String) -> String {
        trim(text.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&"))
    }

    private static let creatorPattern = regex(#"^(.*?)\s*\(@([A-Za-z0-9_]{1,15})\)\s*\z"#)
    private static let profilePattern = regex(#"^https://(?:www\.)?(?:x|twitter)\.com/([A-Za-z0-9_]{1,15})/?\z"#)

    /// "Addy Osmani (@addyosmani)" gives name and handle; a profile address also gives the handle.
    static func splitCreator(_ creator: String?, profileURL: String? = nil) -> NextCreatorParts {
        let source = creator ?? ""
        let match = matches(creatorPattern, source).first
        let group = { (result: NSTextCheckingResult?, text: String, index: Int) -> String? in
            guard let result, result.range(at: index).location != NSNotFound else { return nil }
            return (text as NSString).substring(with: result.range(at: index))
        }
        let profile = profileURL ?? ""
        let fromURL = group(matches(profilePattern, profile).first, profile, 1)
        let handle = group(match, source, 2) ?? fromURL
        let name = (group(match, source, 1) ?? creator).map(trim)
        return NextCreatorParts(
            name: name?.isEmpty == false ? name : nil,
            handle: handle.flatMap { $0.isEmpty ? nil : "@" + $0 })
    }

    private static let linkPattern = regex(#"https?://[^\s<>"')\]]+|(?<![A-Za-z0-9_@])@[A-Za-z0-9_]{1,15}"#)
    private static let linkPrefix = regex(#"^https?://(www\.)?"#)
    private static let trailingSlash = regex(#"/\z"#)

    /// A post's text split so its links and @mentions can be drawn as links.
    static func linkParts(_ text: String) -> [NextTextPart] {
        let whole = text as NSString
        var parts: [NextTextPart] = []
        var last = 0
        for match in matches(linkPattern, text) {
            var found = whole.substring(with: match.range)
            let mention = found.hasPrefix("@")
            if !mention { found = replace(trailingPunctuation, in: found, with: "") }
            if match.range.location > last {
                parts.append(NextTextPart(text: whole.substring(with: NSRange(location: last, length: match.range.location - last))))
            }
            if mention {
                parts.append(NextTextPart(text: found, href: "https://x.com/" + found.dropFirst()))
            } else {
                let shown = replace(trailingSlash, in: replace(linkPrefix, in: found, with: ""), with: "")
                parts.append(NextTextPart(text: shown, href: found))
            }
            last = match.range.location + (found as NSString).length
        }
        if last < whole.length { parts.append(NextTextPart(text: whole.substring(from: last))) }
        return parts
    }

    // MARK: - Helpers

    /// JavaScript's `Math.round`: halves go up.
    static func jsRound(_ value: Double) -> Double { (value + 0.5).rounded(.down) }

    /// JavaScript's `trim`.
    static func trim(_ value: String) -> String {
        value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
    }

    private static func pad(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }

    static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // The patterns are constants, so a failure here is a programming error.
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    static func matches(_ regex: NSRegularExpression, _ text: String) -> [NSTextCheckingResult] {
        regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    static func test(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// Replaces every match with a literal string.
    static func replace(_ regex: NSRegularExpression, in text: String, with literal: String) -> String {
        regex.stringByReplacingMatches(
            in: text, range: NSRange(location: 0, length: (text as NSString).length),
            withTemplate: NSRegularExpression.escapedTemplate(for: literal))
    }

    /// Reads a date as `new Date(iso)` does: a date alone is UTC midnight, a time without a zone is local.
    static func parseDate(_ iso: String, timeZone: TimeZone = .current) -> Date? {
        typealias Shared = NextBookmarkFormatters
        if let date = Shared.zonedFractional.date(from: iso) ?? Shared.zoned.date(from: iso) { return date }
        // The API writes zoned times; these are rare fallbacks.
        for format in Shared.plainFormats {
            let zone = format == "yyyy-MM-dd" ? Shared.utc : timeZone
            if let date = Shared.plain(format, zone).date(from: iso) { return date }
        }
        return nil
    }
}

/// The page's date formatters, made once and shared. A configured `DateFormatter` or
/// `ISO8601DateFormatter` is thread-safe to use; these are never changed once cached. (Each
/// "More from" row used to make two or three formatters per draw.)
enum NextBookmarkFormatters {
    static let utc = TimeZone(identifier: "UTC")!
    static let zonedFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    static let zoned: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    static let plainFormats = ["yyyy-MM-dd", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]
    nonisolated(unsafe) private static var calendars: [String: Calendar] = [:]

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        lock.withLock {
            if let known = calendars[timeZone.identifier] { return known }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            calendars[timeZone.identifier] = calendar
            return calendar
        }
    }

    /// "23 Nov" or "23 Nov 2025", as en-GB writes it, in `timeZone`.
    static func day(_ timeZone: TimeZone, withYear: Bool) -> DateFormatter {
        let calendar = calendar(timeZone)
        return cached("day \(withYear) \(timeZone.identifier)") {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_GB")
            formatter.calendar = calendar
            formatter.timeZone = timeZone
            formatter.setLocalizedDateFormatFromTemplate(withYear ? "dMMMy" : "dMMM")
            return formatter
        }
    }

    static func plain(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        cached("plain \(format) \(timeZone.identifier)") {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.dateFormat = format
            formatter.timeZone = timeZone
            return formatter
        }
    }

    private static func cached(_ key: String, make: () -> DateFormatter) -> DateFormatter {
        lock.withLock {
            if let known = formatters[key] { return known }
            let made = make()
            formatters[key] = made
            return made
        }
    }
}
