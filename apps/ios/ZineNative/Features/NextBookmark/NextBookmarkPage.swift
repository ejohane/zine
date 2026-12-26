import Foundation

// What the native bookmark page shows and in which order, ported from apps/next-web
// (`BookmarkPage.tsx`). Foundation only, so the rules are tested headless; the SwiftUI views in
// this folder only draw what these return.

/// The parts of one item's page, worked out from the item and what is known of its creator's
/// other items.
struct NextBookmarkPage: Sendable {
    /// How many rows "More from" lists before "Show all".
    static let shortList = (cap: 5, total: 8)
    /// How many description links show before "Show all N links".
    static let linkLimit = 8
    /// The main button's one word; its mark says where it opens.
    static let openTitle = "Open"

    var kind: NextBookmarkKind
    var host: String
    /// The title, or the host when there is none.
    var title: String
    var creator: String?
    /// What is left of something started ("23 min"), shown in the accent colour.
    var left: String?
    /// The hero's facts: its length or reading time (unless something is left) and where it lives,
    /// as "1 hr 45 min · YouTube" or "12 min read · example.com".
    var meta: [String]
    /// "YouTube", "Spotify", "X", or the site's host.
    var source: String?
    /// The length ("1 hr 45 min") or reading time ("12 min read"), when known.
    var length: String?
    /// "1 Jun 2025", when the item says when it was published.
    var published: String?
    /// An article's opening paragraphs (`content.preview` on the item), for beside the hero.
    var opening: String?
    /// What VoiceOver reads for the main button: "Open in YouTube", "Open example.com".
    var actionLabel: String
    /// The platform's mark the main button shows before its one word, "Open".
    var sourceMark: NextBookmarkSourceMark
    var summary: String?
    /// The prose part of the description; empty for posts and items without one.
    var about: String
    /// The whole description when it says more than `about`, for "Show the full description".
    var fullDescription: String?
    var topics: [String]
    var chapters: [NextChapter]
    var people: [NextEntity]
    /// The people the creator line names, when it names several; empty for a single creator.
    var authors: [String]
    var mentioned: [NextEntity]
    var links: [NextEpisodeLink]
    /// Whether "More from {creator}" has, or may still get, rows.
    var expectSiblings: Bool
    /// The people in your People tab who make the creator or whom the item names, so their
    /// circles open their person pages. Empty until they are read.
    var known: [NextPersonSummary] = []
    /// Who it is shown as being by, when that is not simply its creator line: the person on their
    /// own site, or the site they wrote it for. Nil until it is read.
    var byline: NextByline? = nil
    /// The books a save names, or for a book: the saves it came from, and the others named there.
    var books = NextItemBooks()
    var booksBeside: [NextBook] = []

    init(item: NextItem, isFinished: Bool, siblingsLoaded: Bool, siblingCount: Int, now: Date = Date()) {
        let content = item.content
        kind = NextBookmarkText.kindOf(content.type)
        host = NextBookmarkText.hostOf(content.url)
        creator = item.creatorName
        // A post's stored title is often only its author or address: its words stand in.
        title = kind == .post ? Self.siblingLabel(item, creator: creator) : Self.trimmed(content.title) ?? host
        left = Self.left(item, isFinished: isFinished)
        length = kind == .article
            ? NextBookmarkText.readLabel(content.readMinutes)
            : kind == .post ? nil : NextBookmarkText.lengthLabel(content.durationSeconds)
        source = NextBookmarkText.sourceName(platform: content.platform ?? "", url: content.url)
        published = NextBookmarkText.dayLabel(content.publishedAt, now: now)
        meta = [left == nil ? length : nil, source].compactMap { $0 }
        opening = kind == .article ? Self.trimmed(content.preview) : nil
        actionLabel = NextBookmarkText.actionLabel(platform: content.platform ?? "", url: content.url)
        sourceMark = NextBookmarkText.sourceMark(platform: content.platform ?? "", url: content.url)
        summary = Self.trimmed(content.summary)
        about = kind == .post ? "" : NextBookmarkText.aboutText(content.description)
        let description = NextBookmarkText.trim(content.description ?? "")
        fullDescription = !about.isEmpty && description.utf16.count > about.utf16.count + 2 ? description : nil
        topics = content.topics ?? []
        let named = (content.chapters ?? []).filter { !$0.title.isEmpty }
        chapters = named.count > 1 ? named : []
        authors = (content.authors ?? []).count > 1 ? content.authors ?? [] : []
        people = (content.entities ?? []).filter { $0.kind == "person" }
        mentioned = (content.entities ?? []).filter { $0.kind != "person" }
        let found = NextBookmarkText.episodeLinks(content.description)
        links = found.count > 1 ? found : []
        let canLookUp = creator != nil && !(content.platform ?? "").isEmpty
        expectSiblings = siblingCount > 0 || (!siblingsLoaded && canLookUp)
    }

    // MARK: Layout

    /// The description under the hero's buttons, from one source so the page never says the same
    /// thing twice: the creator's description prose when there is some, else Zine's summary.
    var heroDescription: NextBookmarkDescription? {
        if !about.isEmpty { return NextBookmarkDescription(short: about, full: fullDescription, isSummary: false) }
        if let summary { return NextBookmarkDescription(short: summary, full: nil, isSummary: true) }
        return nil
    }

    /// Zine's summary as "At a glance", only when the hero shows the creator's description.
    var glance: String? { heroDescription?.isSummary == false ? summary : nil }

    /// The list beside the hero (below it on a narrow page), by kind:
    /// - a video: its chapters, else more from the channel;
    /// - a podcast: the show's other episodes, else its chapters;
    /// - an article: its opening paragraphs;
    /// - a post: the post itself (and its thread);
    /// - a book: nothing (the saves it came up in lead there).
    var sideList: NextBookmarkSideList {
        switch kind {
        case .video:
            if !chapters.isEmpty { return .chapters }
            return expectSiblings ? .siblings : .none
        case .podcast:
            if expectSiblings { return .siblings }
            return chapters.isEmpty ? .none : .chapters
        case .article:
            return opening != nil ? .opening : .none
        case .book:
            return .none
        case .post:
            return .post
        }
    }

    /// What sits beside the hero: the list. Without one, the glance and topics move up beside
    /// the hero; the description's links never do (Erik, 4 Dec 2026: they sit below). A post's
    /// own links follow it.
    var sideSections: [NextBookmarkSection] {
        let list = listSections
        if kind == .book { return (books.from.isEmpty ? [] : [.cameFrom]) + list }
        guard !books.books.isEmpty else { return list }
        // The books an article or a post names are often why it was kept: they lead beside an
        // article, and follow the post. Under a video or an episode they go to the band.
        switch kind {
        case .article: return [.books] + list
        case .post: return list + [.books]
        case .video, .podcast, .book: return list
        }
    }

    private var listSections: [NextBookmarkSection] {
        switch sideList {
        case .chapters: return [.chapters]
        case .siblings: return [.siblings]
        case .opening: return [.opening]
        case .post: return [.post, .postLinks]
        case .none: return [glance != nil ? .glance : nil, topics.isEmpty ? nil : .topics].compactMap { $0 }
        }
    }

    /// The full-width band below, in order, by kind. Each ends with the item's Information, then
    /// your notes.
    /// - video: people, more from the channel as cards (when chapters took the side), the
    ///   description's links, the glance, topics;
    /// - podcast: hosts and guests, chapters (when episodes took the side), the glance, topics,
    ///   About (the whole description), the description's links;
    /// - article: people, more from the author or site as cards, the glance, topics;
    /// - post: more from the account as cards, people, the glance, topics.
    var bandSections: [NextBookmarkSection] {
        let side = sideSections
        let mentions: NextBookmarkSection? = !people.isEmpty || !mentioned.isEmpty || !makers.isEmpty || !authors.isEmpty ? .people : nil
        let cards: NextBookmarkSection? = expectSiblings && !side.contains(.siblings) ? .siblingCards : nil
        let glanceBelow: NextBookmarkSection? = glance != nil && !side.contains(.glance) ? .glance : nil
        let topicsBelow: NextBookmarkSection? = !topics.isEmpty && !side.contains(.topics) ? .topics : nil
        let linksBelow: NextBookmarkSection? = links.isEmpty ? nil : .links
        var sections: [NextBookmarkSection?]
        switch kind {
        case .video:
            sections = [mentions, cards, linksBelow, glanceBelow, topicsBelow]
        case .podcast:
            let chaptersBelow: NextBookmarkSection? = !chapters.isEmpty && !side.contains(.chapters) ? .chapters : nil
            sections = [mentions, chaptersBelow, glanceBelow, topicsBelow, aboutText != nil ? .about : nil, linksBelow]
        case .article, .book:
            sections = [mentions, cards, linksBelow, glanceBelow, topicsBelow]
        case .post:
            sections = [cards, mentions, glanceBelow, topicsBelow]
        }
        if !books.books.isEmpty, !side.contains(.books) { sections.insert(.books, at: 0) }
        if kind == .book, !booksBeside.isEmpty { sections.insert(.booksBeside, at: 0) }
        sections.append(information.isEmpty ? nil : .information)
        sections.append(.notes)
        return sections.compactMap { $0 }
    }

    /// A podcast's whole description for About, when it has one.
    var aboutText: String? {
        guard kind == .podcast else { return nil }
        let text = fullDescription ?? about
        return text.isEmpty ? nil : text
    }

    /// The facts at the foot of the page, as a show page's Information: where it lives, who made
    /// it, when it was published and how long it is. How and when it was saved stay off the page
    /// (Erik, 4 Dec 2026).
    var information: [NextBookmarkFact] {
        let lengthName = kind == .article ? "Reading time" : "Length"
        let readTime = kind == .article ? length.map { $0.replacingOccurrences(of: " read", with: "") } : length
        return [
            source.map { NextBookmarkFact(label: "Source", value: $0) },
            creator.map {
                let word = Self.creatorWord(kind)
                return NextBookmarkFact(label: word == "Author" && !authors.isEmpty ? "Authors" : word, value: $0)
            },
            published.map { NextBookmarkFact(label: "Published", value: $0) },
            readTime.map { NextBookmarkFact(label: lengthName, value: $0) },
        ].compactMap { $0 }
    }

    static func creatorWord(_ kind: NextBookmarkKind) -> String {
        switch kind {
        case .video: "Channel"
        case .podcast: "Show"
        case .article, .book: "Author"
        case .post: "Account"
        }
    }

    /// The links in a post and its thread, each once, as rows under it: web addresses only, not
    /// @mentions or X's own links.
    static func postLinks(_ posts: [NextPost]) -> [NextEpisodeLink] {
        var seen = Set<String>()
        var links: [NextEpisodeLink] = []
        for post in posts {
            for part in NextBookmarkText.linkParts(post.text) {
                guard let href = part.href, !part.text.hasPrefix("@") else { continue }
                let host = NextBookmarkText.hostOf(href)
                if host.isEmpty || host == "x.com" || host == "twitter.com" || host == "t.co" || seen.contains(href) {
                    continue
                }
                seen.insert(href)
                links.append(NextEpisodeLink(label: part.text, url: href, host: host))
            }
        }
        return links
    }

    /// The people and things mentioned, people first, each with the line under its avatar. The
    /// item's hosts and owners always lead (Erik, 14 Dec 2026): the people who make the creator
    /// when the item does not name them itself, then anyone the item names who is its creator or
    /// makes it, then everyone else in the item's order. Anyone known from the People tab opens
    /// their person page and shows their photo; the item's own creator shows the creator's picture
    /// otherwise; everyone else keeps initials. One person shows once, however many spellings the
    /// item gives them.
    var mentions: [NextBookmarkMention] {
        // Several authors have a circle each, also while the People tab has not answered. The
        // item's one picture is none of theirs in particular, so they go without it.
        let joint = !authors.isEmpty
        var leading = makers.map { person in
            let make = person.makes.first { $0.creator == creator }
            return (key: person.id, mention: NextBookmarkMention(
                name: person.name, initials: NextBookmarkText.initials(person.name),
                role: make?.role == "host" ? "Host" : Self.creatorRole(kind),
                isCreator: make?.role != "host" && !joint, personID: person.id, imageURL: person.imageUrl))
        }
        let shown = Set((makers.map(\.name) + people.map(\.name)).map(Self.joinKey))
        for name in authors where !shown.contains(Self.joinKey(name)) {
            let person = knownPerson(named: name)
            leading.append((key: person?.id ?? "person:\(Self.nameKey(name))", mention: NextBookmarkMention(
                name: name, initials: NextBookmarkText.initials(name), role: Self.creatorRole(kind),
                personID: person?.id, imageURL: person?.imageUrl)))
        }
        // In the order the creator line gives them.
        leading = leading.enumerated().sorted {
            let left = authorIndex($0.element.mention.name), right = authorIndex($1.element.mention.name)
            return left == right ? $0.offset < $1.offset : left < right
        }.map(\.element)
        var named: [(key: String, mention: NextBookmarkMention)] = []
        var others: [(key: String, mention: NextBookmarkMention)] = []
        for entity in people + mentioned {
            let isPerson = Self.trimmed(entity.kind)?.lowercased() == "person"
            let person = isPerson ? knownPerson(named: entity.name) : nil
            let isCreator = Self.isCreator(entity, creator: creator)
            var role = Self.role(entity, creator: creator, kind: kind)
            let make = isCreator ? nil : person?.makes.first(where: { $0.creator == creator })
            let isAuthor = isPerson && authorIndex(entity.name) < authors.count
            if let make { role = make.role == "host" ? "Host" : Self.creatorRole(kind) } else if isAuthor { role = Self.creatorRole(kind) }
            let mention = NextBookmarkMention(
                name: entity.name, initials: NextBookmarkText.initials(entity.name), role: role,
                isCreator: isCreator, personID: person?.id, imageURL: person?.imageUrl)
            let nameKey = Self.nameKey(entity.name)
            let key = person?.id ?? "\(isPerson ? "person" : role):\(nameKey.isEmpty ? entity.name.lowercased() : nameKey)"
            if isCreator || make != nil || isAuthor { named.append((key, mention)) } else { others.append((key, mention)) }
        }
        var seen = Set<String>()
        return (leading + named + others).filter { seen.insert($0.key).inserted }.map(\.mention)
    }

    /// Where the creator line names someone, or past its end.
    private func authorIndex(_ name: String) -> Int {
        let key = Self.joinKey(name)
        return key.isEmpty ? authors.count : authors.firstIndex { Self.joinKey($0) == key } ?? authors.count
    }

    /// The known people who make the creator and whom the item does not name itself.
    var makers: [NextPersonSummary] {
        guard let creator else { return [] }
        let named = Set(people.compactMap { knownPerson(named: $0.name)?.id })
        return known.filter { person in
            person.makes.contains { $0.creator == creator } && !named.contains(person.id)
        }
    }

    /// The People tab's person a name stands for, matched as the API joins people
    /// (`apps/api/src/people-derive.ts`): the same name, the same name but for middle initials and
    /// quoted nicknames ("Robert C. Martin", "Robert 'Uncle Bob' Martin"), or their social handle
    /// run together ("Chris Willx" for @chriswillx, "Lil Dicky" for @lildickytweets).
    func knownPerson(named name: String) -> NextPersonSummary? {
        let key = Self.nameKey(name)
        guard !key.isEmpty else { return nil }
        if let person = known.first(where: { Self.nameKey($0.name) == key }) { return person }
        let joined = Self.joinKey(name)
        if let person = known.first(where: { Self.joinKey($0.name) == joined }) { return person }
        guard key.count >= 6 else { return nil }
        let forms = Set(Self.handleForms(key))
        return known.first { person in
            person.links.contains { link in
                forms.contains(String(link.handle.lowercased().unicodeScalars.filter {
                    ("a"..."z").contains($0) || ("0"..."9").contains($0)
                }))
            }
        }
    }

    /// `nameKey` with single-letter middle initials and quoted nicknames set aside (`joinKey` in
    /// `apps/api/src/people-derive.ts`), so "Robert C. Martin" is "Robert Martin".
    static func joinKey(_ name: String) -> String {
        let unquoted = name.replacingOccurrences(
            of: #"["“”][^"“”]+["“”]|(^|\s)['‘’][^'‘’]+['‘’](?=\s|$)"#, with: " ", options: .regularExpression)
        let words = unquoted.split(whereSeparator: \.isWhitespace).map { nameKey(String($0)) }.filter { !$0.isEmpty }
        let kept = words.enumerated().filter { $0.offset == 0 || $0.offset == words.count - 1 || $0.element.count > 1 }
        return kept.count >= 2 ? kept.map(\.element).joined() : nameKey(name)
    }

    /// The handles a name run together is usually spelled as (`HANDLE_FORMS` in the API).
    static func handleForms(_ key: String) -> [String] {
        [key, "real\(key)", "the\(key)", "its\(key)"]
            + ["tweets", "gram", "official", "ig", "hq", "tv", "yt", "pod", "x"].map { key + $0 }
    }

    /// A name as the API joins people by it: letters and digits only, case, accents and titles
    /// ("Dr.") ignored (`normName` in `apps/api/src/people-derive.ts`).
    static func nameKey(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        let untitled = folded.replacingOccurrences(
            of: #"\b(dr|prof|mr|mrs|ms|sir)\b\.?"#, with: " ", options: .regularExpression)
        return String(untitled.unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) })
    }

    /// The person names an item gives, to look up in the People tab.
    var personNames: [String] { people.map(\.name) }

    /// A person named as the item's creator, ignoring case and accents.
    static func isCreator(_ entity: NextEntity, creator: String?) -> Bool {
        guard trimmed(entity.kind)?.lowercased() == "person", let creator else { return false }
        return creator.compare(entity.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    var mentionsHeading: String {
        switch (people.isEmpty && makers.isEmpty && authors.isEmpty, mentioned.isEmpty) {
        case (false, true): kind == .podcast ? "Hosts & Guests" : "People"
        case (true, false): "Mentioned"
        default: "People & Mentions"
        }
    }

    /// The heading over the list of the creator's other items: a show's are its episodes.
    var siblingsHeading: String {
        kind == .podcast ? "Episodes" : "More from \(creator ?? host)"
    }

    /// The line under an avatar: the item's own creator by what they do on it, anyone else as
    /// mentioned, a thing by its kind ("Company").
    static func role(_ entity: NextEntity, creator: String?, kind: NextBookmarkKind) -> String {
        let entityKind = trimmed(entity.kind)?.lowercased()
        if entityKind == "person" {
            return isCreator(entity, creator: creator) ? creatorRole(kind) : "Mentioned"
        }
        guard let entityKind else { return "Mentioned" }
        let words = entityKind.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// What the person who makes the creator is on it.
    static func creatorRole(_ kind: NextBookmarkKind) -> String {
        switch kind {
        case .podcast: "Host"
        case .video: "Creator"
        case .article, .post, .book: "Author"
        }
    }

    /// The "more" menu offers Archive only for a save that is not archived yet; it does what the
    /// bookmark toggle's off does.
    static func canArchive(status: String?, isBookmarked: Bool) -> Bool {
        status == "saved" && isBookmarked
    }

    /// The blog to offer "Follow {site}" for: an article saved from the open web or Substack.
    /// Zine finds the blog's RSS feed from the post itself and follows it, so new posts arrive in
    /// Inbox and it shows under RSS & blogs (Erik, 21 Dec 2026). The site without "www.".
    static func followableSite(platform: String?, type: String, url: String) -> String? {
        guard platform == "web" || platform == "substack", NextBookmarkText.kindOf(type) == .article
        else { return nil }
        let host = NextBookmarkText.hostOf(url)
        return host.isEmpty ? nil : host
    }

    /// The menu's line for the blog: what a tap does, or once followed that it is (a tap unfollows).
    static func followSiteLabel(_ site: String, following: Bool) -> String {
        following ? "Following \(site)" : "Follow \(site)"
    }

    static func followSiteSymbol(following: Bool) -> String {
        following ? "checkmark" : "dot.radiowaves.up.forward"
    }

    static func unfollowSiteMessage(_ site: String) -> String { "You no longer follow \(site)." }

    /// What following the blog came to, in one line under the hero.
    static func followSiteMessage(_ result: NextFollowResult, site: String) -> String {
        if result.followed > 0 { return "Following \(site). New posts will arrive in Inbox." }
        if result.already > 0 { return "You already follow \(site)." }
        return "Zine couldn’t find a feed for \(site)."
    }

    /// The inline words that open and close the hero's description.
    static let moreLabel = "MORE"
    static let lessLabel = "LESS"

    // MARK: Words

    static func kindWord(_ kind: NextBookmarkKind) -> String {
        switch kind {
        case .video: "Video"
        case .podcast: "Podcast"
        case .article: "Article"
        case .post: "Post"
        case .book: "Book"
        }
    }

    /// What is left of something started and not finished, at least a minute.
    static func left(_ item: NextItem, isFinished: Bool) -> String? {
        guard !isFinished, let position = item.progress.position, position > 0,
              item.progress.unit == "seconds", let duration = item.content.durationSeconds, duration > 0
        else { return nil }
        return NextBookmarkText.lengthLabel(max(60, duration - position))
    }

    static func bookmarkLabel(_ bookmarked: Bool) -> String {
        bookmarked ? "Saved. Tap to archive" : "Save"
    }

    static func finishedLabel(_ finished: Bool) -> String {
        finished ? "Mark as not finished" : "Mark as finished"
    }

    static func groupTitle(_ key: NextSiblingGroup.Key, kind: NextBookmarkKind = .video) -> String? {
        if kind == .podcast {
            // New episodes lead; the saved ones then need a name of their own.
            switch key {
            case .feed: return "New"
            case .saved: return "Saved"
            case .finished: return "Finished"
            }
        }
        switch key {
        case .saved: return nil
        case .feed: return "From your feed, not saved"
        case .finished: return "Finished"
        }
    }

    /// What a "More from" row is called. Some older posts were stored with the author's name or
    /// the post's address as their title; those show the post's words instead.
    static func siblingLabel(_ sibling: NextItem, creator: String?) -> String {
        let title = trimmed(sibling.content.title)
        if let title, !title.hasPrefix("http://"), !title.hasPrefix("https://"), title != creator {
            return title
        }
        let firstLine = trimmed(sibling.content.description)?
            .components(separatedBy: "\n").first.flatMap { trimmed($0) }
        return firstLine ?? title ?? NextBookmarkText.hostOf(sibling.content.url)
    }

    /// Over a show's episode: how recent it is ("2d ago", "23 Nov").
    static func episodeWhen(_ sibling: NextItem, now: Date = Date()) -> String {
        NextBookmarkText.agoLabel(sibling.content.publishedAt ?? sibling.savedAt, now: now) ?? ""
    }

    /// "57 min · Saved 23 Nov".
    static func siblingMeta(_ sibling: NextItem, now: Date = Date()) -> String {
        let when = NextBookmarkText.dayLabel(sibling.savedAt ?? sibling.content.publishedAt, now: now)
        return [
            NextBookmarkText.lengthLabel(sibling.content.durationSeconds),
            when.map { sibling.savedAt != nil ? "Saved \($0)" : $0 },
        ].compactMap { $0 }.joined(separator: " · ")
    }

    /// An episode's description as plain prose for its row, without the links list after it.
    static func blurb(_ sibling: NextItem) -> String? {
        let text = NextBookmarkText.aboutText(sibling.content.description)
        return trimmed(text.isEmpty ? sibling.content.summary : text)
    }

    /// "@name · 23 Nov" over a post.
    static func postByline(_ post: NextPost, now: Date = Date()) -> String {
        [post.handle, NextBookmarkText.dayLabel(post.date, now: now)].compactMap { $0 }.joined(separator: " · ")
    }

    static func showAllSiblings(_ count: Int, showingAll: Bool) -> String {
        showingAll ? "Show fewer" : "Show all \(count)"
    }

    static func showAllLinks(_ count: Int, showingAll: Bool) -> String {
        showingAll ? "Show fewer" : "Show all \(count) links"
    }

    static func trimmed(_ value: String?) -> String? {
        let text = NextBookmarkText.trim(value ?? "")
        return text.isEmpty ? nil : text
    }
}

/// One "More from" row as drawn: its words worked out once per list, not on every draw.
struct NextSiblingRow: Identifiable, Equatable, Sendable {
    var item: NextItem
    var key: NextSiblingGroup.Key
    var kind: NextBookmarkKind
    var label: String
    /// "57 min · Saved 23 Nov"; empty when there is nothing to say.
    var meta: String
    /// An episode's "2d ago"; empty when unknown.
    var when: String = ""
    /// An episode's length for its play pill ("36 min").
    var length: String?
    /// An episode's description, for three muted lines under its title.
    var blurb: String?
    var id: String { item.id }
}

struct NextSiblingRowGroup: Identifiable, Equatable, Sendable {
    var key: NextSiblingGroup.Key
    var rows: [NextSiblingRow]
    var id: NextSiblingGroup.Key { key }
}

/// Everything the page draws from its item and lists, worked out together once per change of
/// either (the store keeps it), instead of on every draw of the page and of each row.
struct NextBookmarkLayout: Sendable {
    var page: NextBookmarkPage
    /// "More from" whole, and cut to `NextBookmarkPage.shortList`.
    var everything: [NextSiblingRowGroup]
    var short: [NextSiblingRowGroup]
    var everythingCount: Int
    var shortCount: Int

    init(
        item: NextItem, isFinished: Bool, siblingsLoaded: Bool, saved: [NextItem], feed: [NextItem],
        finished: [NextItem], people: [NextPersonSummary] = [], byline: NextByline? = nil, books: NextItemBooks = NextItemBooks(),
        booksBeside: [NextBook] = [], now: Date = Date()
    ) {
        let newFirst = NextBookmarkText.kindOf(item.content.type) == .podcast
        let all = NextBookmarkSiblings.orderSiblings(
            saved: saved, feed: feed, finished: finished, currentId: item.id, newFirst: newFirst)
        let cut = NextBookmarkSiblings.orderSiblings(
            saved: saved, feed: feed, finished: finished, currentId: item.id, limits: NextBookmarkPage.shortList,
            newFirst: newFirst)
        let count = all.reduce(0) { $0 + $1.items.count }
        page = NextBookmarkPage(item: item, isFinished: isFinished, siblingsLoaded: siblingsLoaded, siblingCount: count, now: now)
        page.known = people
        page.byline = byline
        page.books = books
        page.booksBeside = booksBeside
        let creator = page.creator
        var rows: [String: NextSiblingRow] = [:]
        func groups(_ list: [NextSiblingGroup]) -> [NextSiblingRowGroup] {
            list.map { group in
                NextSiblingRowGroup(key: group.key, rows: group.items.map { sibling in
                    if let known = rows[sibling.id], known.key == group.key { return known }
                    let row = NextSiblingRow(
                        item: sibling, key: group.key, kind: NextBookmarkText.kindOf(sibling.content.type),
                        label: NextBookmarkPage.siblingLabel(sibling, creator: creator),
                        meta: NextBookmarkPage.siblingMeta(sibling, now: now),
                        when: NextBookmarkPage.episodeWhen(sibling, now: now),
                        length: NextBookmarkText.lengthLabel(sibling.content.durationSeconds),
                        blurb: NextBookmarkPage.blurb(sibling))
                    rows[sibling.id] = row
                    return row
                })
            }
        }
        everything = groups(all)
        short = groups(cut)
        everythingCount = count
        shortCount = cut.reduce(0) { $0 + $1.items.count }
    }
}

/// The hero's description: `short` cut to two lines, `full` (when longer) shown on MORE.
struct NextBookmarkDescription: Equatable, Sendable {
    var short: String
    var full: String?
    /// Zine's summary standing in for a missing description.
    var isSummary: Bool

    /// What the description shows open.
    var expandedText: String { full ?? short }
}

enum NextBookmarkSideList: Equatable, Sendable {
    case chapters, siblings, opening, post, none
}

/// The sections of the page after the hero, beside it or in the band below.
enum NextBookmarkSection: Equatable, Sendable {
    case chapters, siblings, opening, post, postLinks, links, glance, topics, people, siblingCards, about
    case information, notes
    /// The books a save names; for a book, the saves it came up in and the others named there.
    case books, cameFrom, booksBeside
}

/// One line of the Information section: "Published", "1 Jun 2025".
struct NextBookmarkFact: Equatable, Hashable, Sendable {
    var label: String
    var value: String
}

/// One avatar in the people row.
struct NextBookmarkMention: Equatable, Sendable {
    var name: String
    var initials: String
    var role: String
    /// The item's own creator, whose circle shows the creator's picture when there is one.
    var isCreator = false
    /// Their person page, when the People tab knows them.
    var personID: String? = nil
    /// Their photo from the People tab.
    var imageURL: String? = nil
}

/// The hero's type, as on an album or show page: type carries the hierarchy (Erik, 6 Dec 2026:
/// "big, bold"). One size at every width, phone or the opened Duo's columns: the title at 24pt in
/// the title token's bold with its -0.03em tracking; the creator under it at 17pt, regular, with
/// their picture to its left. A post's headline inside its card stays at the reading size.
enum NextBookmarkTitleScale {
    /// The item's title: a step under the old 24pt bold, semibold at the system's own spacing,
    /// as Music and Podcasts set theirs (Erik, 6 Dec 2026: the page read heavy).
    static let titleSize: CGFloat = 20
    /// A post's headline inside its card (`ZineNextTokens.TypeScale.reading`).
    static let headlineSize: CGFloat = 17
    /// The creator's name under the title.
    static let creatorSize: CGFloat = 17
    /// The creator's picture to the left of their name.
    static let creatorAvatarSize: CGFloat = 28

    /// Tracking at `size` that keeps the token's em value (`baseTracking` points at `base`).
    static func tracking(base: CGFloat, baseTracking: CGFloat, size: CGFloat) -> CGFloat {
        base > 0 ? baseTracking / base * size : 0
    }
}

/// Whether a legacy entry point opens the new bookmark page.
enum NextBookmarkGateDecision: Equatable, Sendable {
    /// Show the previous detail view at once.
    case legacy
    /// Ask the new API for the item behind this link first.
    case resolve(String)

    /// Only a web link can be looked up; anything else, or the switch off, stays on the old page.
    static func start(enabled: Bool, hasClient: Bool, url: URL?) -> NextBookmarkGateDecision {
        guard enabled, hasClient, let url, let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host() != nil
        else { return .legacy }
        return .resolve(url.absoluteString)
    }

    enum Outcome: Equatable, Sendable {
        case legacy
        case page(NextItem)
    }

    /// The new page for an item the new API has; the old page for no match or a failure.
    static func finish(_ result: Result<NextItem?, Error>) -> Outcome {
        if case let .success(item?) = result { return .page(item) }
        return .legacy
    }
}

/// The two colour modes of the page, in plain values; `NextBookmarkPalette` turns them into colours.
enum NextBookmarkPaletteMode: Equatable, Sendable {
    /// The app's own day or night colours.
    case neutral
    /// White on the creator's colour, dark in day and night.
    case tinted(NextPageTint.Color)

    /// With the colour on, the page is near-black until (and unless) the picture gives a colour.
    static func resolve(colourOn: Bool, tint: NextPageTint.Color?) -> NextBookmarkPaletteMode {
        colourOn ? .tinted(tint ?? NextPageTint.neutral) : .neutral
    }
}

enum NextBookmarkPixels {
    /// The side of the square the picture is drawn into, as the web's canvas.
    static let side = 32

    /// Premultiplied RGBA, as Core Graphics draws it, back to the straight alpha a canvas's
    /// `getImageData` returns, rounding as browsers do.
    static func unpremultiplied(_ rgba: [UInt8]) -> [UInt8] {
        var out = rgba
        var i = 0
        while i + 3 < out.count {
            let alpha = Int(out[i + 3])
            if alpha == 0 {
                out[i] = 0; out[i + 1] = 0; out[i + 2] = 0
            } else if alpha < 255 {
                for c in i..<(i + 3) {
                    out[c] = UInt8(min(255, (Int(out[c]) * 255 + alpha / 2) / alpha))
                }
            }
            i += 4
        }
        return out
    }
}

/// Black bars baked into a cover (YouTube's 4:3 thumbnails of 16:9 videos), found from the cover
/// drawn into a small square of straight-alpha RGBA, so the hero can crop them off.
enum NextBookmarkLetterbox {
    /// The brightest a channel may be for a row to count as bar.
    static let darkest: UInt8 = 28

    /// The share of the picture's height taken by the bar at the top, and the same at the bottom:
    /// the smaller of the two runs of near-black rows, 0 when either edge has none or the bars
    /// would be most of the picture (a dark picture, not bars).
    static func barFraction(rgba: [UInt8], side: Int = NextBookmarkPixels.side) -> Double {
        guard side > 0, rgba.count >= side * side * 4 else { return 0 }
        func isBar(_ row: Int) -> Bool {
            let start = row * side * 4
            for i in stride(from: start, to: start + side * 4, by: 4) {
                if rgba[i] > darkest || rgba[i + 1] > darkest || rgba[i + 2] > darkest { return false }
            }
            return true
        }
        var top = 0
        while top < side, isBar(top) { top += 1 }
        var bottom = 0
        while bottom < side, isBar(side - 1 - bottom) { bottom += 1 }
        let bar = min(top, bottom)
        guard bar >= 2, bar * 3 <= side else { return 0 }
        return Double(bar) / Double(side)
    }

    /// How much to enlarge a cover, already filling its frame (aspect fill), so its bars fall
    /// outside it: only as much as the frame's own crop leaves short. A 4:3 cover with 16:9 inside
    /// in a 16:9 frame loses the bars to the fill alone, so it is barely enlarged; a taller frame
    /// needs more. 1 when there are no bars. Aspects are width over height.
    static func zoom(bars: Double, pictureAspect: Double, frameAspect: Double, margin: Double = 0.02) -> Double {
        guard bars > 0, pictureAspect > 0, frameAspect > 0 else { return 1 }
        // The share of the picture's height the fill keeps in the frame.
        let shown = min(1, pictureAspect / frameAspect)
        let allowed = 1 - 2 * min(0.3, bars + margin)
        return max(1, shown / allowed)
    }
}
