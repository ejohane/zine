import SwiftUI
import UIKit

// The parts of the bookmark page after the hero. Each draws what `NextBookmarkPage` decided, in
// the page's palette: the list beside the hero (chapters, more from the creator, a show's
// episodes, an article's opening, a post), and the full-width band below (people, cards, links,
// glance, topics, About, Information, your notes). Lists are generous rows on hairlines with a
// quiet "•••", never boxes.

// MARK: - Beside the hero

struct NextBookmarkSide: View {
    let item: NextItem
    let layout: NextBookmarkLayout
    /// A post and its thread, when the page is a post's.
    let posts: [NextPost]
    let store: NextBookmarkStore
    let client: NextAPIClient
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics
    @Binding var expanded: NextBookmarkExpanded

    @Environment(\.openURL) private var openURL

    private var page: NextBookmarkPage { layout.page }

    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            ForEach(page.sideSections, id: \.self) { section in
                switch section {
                case .chapters: NextBookmarkChapters(item: item, page: page, palette: palette)
                case .siblings: siblings
                case .opening: NextBookmarkOpening(item: item, page: page, palette: palette)
                case .post: NextBookmarkPostCard(posts: posts, palette: palette, metrics: metrics)
                case .postLinks:
                    let links = NextBookmarkPage.postLinks(posts)
                    if !links.isEmpty {
                        NextBookmarkLinks(
                            heading: "Links", links: links, palette: palette, showingAll: $expanded.links)
                    }
                case .glance: NextBookmarkGlance(page: page, palette: palette)
                case .topics: NextBookmarkTopics(page: page, palette: palette)
                case .books:
                    NextBookmarkBooks(heading: "Books", books: page.books.books, store: store, client: client, palette: palette)
                case .cameFrom: NextBookmarkCameFrom(sources: page.books.from, store: store, client: client, palette: palette)
                case .links, .people, .siblingCards, .about, .information, .notes, .booksBeside: EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: More from the creator, or a show's episodes

    private var siblings: some View {
        let groups = expanded.siblings ? layout.everything : layout.short
        return VStack(alignment: .leading, spacing: 0) {
            NextBookmarkHeading(text: page.siblingsHeading)
                .padding(.bottom, 4)
            if !store.siblingsLoaded {
                // Rows of about the real ones' size, so the list arriving does not move what is
                // below it by much.
                NextBookmarkPlaceholderRows(palette: palette, metrics: metrics, count: 3, heading: false)
                    .transition(.opacity)
            }
            ForEach(groups) { group in
                if let title = NextBookmarkPage.groupTitle(group.key, kind: page.kind) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 20)
                        .padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(group.rows) { sibling in
                    if page.kind == .podcast {
                        NextBookmarkEpisodeRow(row: sibling, store: store, client: client, palette: palette)
                    } else {
                        NextBookmarkSiblingRow(
                            row: sibling, store: store, client: client, palette: palette, metrics: metrics)
                    }
                }
            }
            if layout.everythingCount > layout.shortCount {
                NextBookmarkOutlineButton(
                    title: NextBookmarkPage.showAllSiblings(layout.everythingCount, showingAll: expanded.siblings),
                    palette: palette
                ) {
                    expanded.siblings.toggle()
                }
                .padding(.top, 16)
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.siblingsLoaded)
    }
}

/// A row of "More from", as an album's track list: the picture, a strong title over a muted line,
/// and a quiet "•••", on a hairline that starts at the words.
struct NextBookmarkSiblingRow: View {
    let row: NextSiblingRow
    let store: NextBookmarkStore
    let client: NextAPIClient
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics

    var body: some View {
        let sibling = row.item
        let picture = row.kind == .post ? nil : thumbnailSize
        HStack(alignment: .center, spacing: 14) {
            NavigationLink {
                NextBookmarkView(itemID: sibling.id, item: sibling, client: client, cache: store.itemCache, origin: NextOpenContext(surface: "bookmark"))
                    .zineTabStackPage()
            } label: {
                HStack(alignment: .center, spacing: 14) {
                    if let picture {
                        NextBookmarkThumbnail(
                            url: NextBookmarkView.https(sibling.content.thumbnail), size: picture, palette: palette)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.label)
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(palette.ink)
                            .lineLimit(row.kind == .post ? 3 : 2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if !row.meta.isEmpty {
                            Text(row.meta)
                                .font(.system(size: 14))
                                .foregroundStyle(palette.muted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.nextBookmark)
            NextBookmarkRowMenu(sibling: sibling, key: row.key, store: store, palette: palette)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            NextBookmarkRule(palette: palette).padding(.leading, picture.map { $0.width + 14 } ?? 0)
        }
        .opacity(row.key == .finished ? 0.6 : 1)
    }

    private var thumbnailSize: CGSize {
        let height: CGFloat = metrics.isPhone ? 56 : 64
        return CGSize(width: row.kind == .video ? height * 16 / 9 : height, height: height)
    }
}

/// A show's episode, as a podcast app lists them: how recent it is, a bold title, three muted lines
/// of its description, then its length as a play pill (it opens the episode where it plays) and a
/// quiet "•••".
struct NextBookmarkEpisodeRow: View {
    let row: NextSiblingRow
    let store: NextBookmarkStore
    let client: NextAPIClient
    let palette: NextBookmarkPalette

    @Environment(\.openURL) private var openURL
    @Environment(\.recordNextOpen) private var recordOpen

    var body: some View {
        let sibling = row.item
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink {
                NextBookmarkView(itemID: sibling.id, item: sibling, client: client, cache: store.itemCache, origin: NextOpenContext(surface: "bookmark"))
                    .zineTabStackPage()
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    if !row.when.isEmpty {
                        Text(row.when)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.muted)
                    }
                    Text(row.label)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let blurb = row.blurb {
                        Text(blurb)
                            .font(.system(size: 15))
                            .foregroundStyle(palette.muted)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.nextBookmark)
            HStack(spacing: 12) {
                Button {
                    if let url = URL(string: sibling.content.url) {
                        recordOpen(sibling, NextOpenContext(surface: "bookmark").toLink(platform: sibling.content.platform))
                        openURL(url)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill").font(.system(size: 11, weight: .medium))
                        Text(row.length ?? "Play").font(.system(size: 14, weight: .medium)).monospacedDigit()
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(palette.bubble, in: .capsule)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.nextBookmark)
                .accessibilityLabel("Play \(row.label)" + (row.length.map { ", \($0)" } ?? ""))
                Spacer(minLength: 0)
                NextBookmarkRowMenu(sibling: sibling, key: row.key, store: store, palette: palette)
            }
        }
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) { NextBookmarkRule(palette: palette) }
        .opacity(row.key == .finished ? 0.6 : 1)
    }
}

/// A row's or card's quiet "•••": open it where it lives, save it from your feed or mark a save
/// finished, share it.
struct NextBookmarkRowMenu: View {
    let sibling: NextItem
    let key: NextSiblingGroup.Key
    let store: NextBookmarkStore
    let palette: NextBookmarkPalette

    @Environment(\.openURL) private var openURL
    @Environment(\.recordNextOpen) private var recordOpen

    var body: some View {
        let name = sibling.content.title ?? "this"
        let url = URL(string: sibling.content.url)
        Menu {
            if let url {
                Button {
                    ActionRowHaptics.play()
                    recordOpen(sibling, NextOpenContext(surface: "bookmark").toLink(platform: sibling.content.platform))
                    openURL(url)
                } label: {
                    Label(
                        NextBookmarkText.actionLabel(platform: sibling.content.platform ?? "", url: sibling.content.url),
                        systemImage: "arrow.up.right")
                }
            }
            switch key {
            case .feed:
                Button {
                    ActionRowHaptics.play()
                    Task { await store.saveSibling(id: sibling.id) }
                } label: {
                    Label("Save", systemImage: "bookmark")
                }
                .disabled(store.isWorking)
            case .saved:
                Button {
                    ActionRowHaptics.celebrate()
                    Task { await store.finishSibling(id: sibling.id) }
                } label: {
                    Label("Mark as finished", systemImage: "checkmark")
                }
                .disabled(store.isWorking)
            case .finished:
                EmptyView()
            }
            if let url {
                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(palette.muted)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(ActionRowHapticButtonStyle())
        .accessibilityLabel("More for \(name)")
    }
}

/// Chapters, each a row that opens the video at that moment where it can.
struct NextBookmarkChapters: View {
    let item: NextItem
    let page: NextBookmarkPage
    let palette: NextBookmarkPalette

    @Environment(\.openURL) private var openURL
    @Environment(\.recordNextOpen) private var recordOpen
    @Environment(\.nextOpenOrigin) private var origin

    private static let stampWidth: CGFloat = 60

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            NextBookmarkHeading(text: "Chapters")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(page.chapters.enumerated()), id: \.offset) { _, chapter in
                    let href = NextBookmarkText.chapterURL(
                        item.content.url, platform: item.content.platform ?? "", seconds: chapter.startSeconds)
                    let row = HStack(alignment: .center, spacing: 12) {
                        Text(chapter.title)
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(palette.ink)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 5) {
                            if href != nil {
                                Image(systemName: "play.fill").font(.system(size: 9, weight: .medium))
                            }
                            Text(NextBookmarkText.chapterStamp(chapter.startSeconds))
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                        }
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(palette.bubble, in: .capsule)
                    }
                    .padding(.vertical, 10)
                    .frame(minHeight: 50)
                    .overlay(alignment: .bottom) { NextBookmarkRule(palette: palette) }
                    if let href, let url = URL(string: href) {
                        Button {
                            recordOpen(item, origin.to(.platform))
                            openURL(url)
                        } label: { row.contentShape(.rect) }
                            .buttonStyle(.nextBookmark)
                            .accessibilityLabel("\(chapter.title), at \(NextBookmarkText.chapterStamp(chapter.startSeconds))")
                    } else {
                        row
                    }
                }
            }
        }
    }
}

/// An article's opening paragraphs, in the reading size, fading out over their last lines, then a
/// wide Continue button that opens the rest where it was published.
struct NextBookmarkOpening: View {
    let item: NextItem
    let page: NextBookmarkPage
    let palette: NextBookmarkPalette

    @Environment(\.openURL) private var openURL
    @Environment(\.recordNextOpen) private var recordOpen
    @Environment(\.nextOpenOrigin) private var origin

    var body: some View {
        if let opening = page.opening {
            VStack(alignment: .leading, spacing: 20) {
                NextBookmarkProse(text: opening, palette: palette)
                    .textSelection(.enabled)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0), .init(color: .black, location: 0.78),
                                .init(color: .black.opacity(0.25), location: 1),
                            ],
                            startPoint: .top, endPoint: .bottom)
                    }
                NextBookmarkWideButton(symbol: "book", title: "Continue reading", palette: palette) {
                    if let url = URL(string: item.content.url) {
                        recordOpen(item, origin.to(.safari))
                        openURL(url)
                    }
                }
                .accessibilityLabel("Continue reading on \(page.source ?? page.host)")
            }
        }
    }
}

/// The post, drawn as a card: the thread it belongs to above it, quieter, then the post itself.
struct NextBookmarkPostCard: View {
    let posts: [NextPost]
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics

    private static let inset: CGFloat = 18

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(posts) { post in
                NextBookmarkPostView(
                    post: post, context: post.id != posts.last?.id, palette: palette, metrics: metrics,
                    inset: Self.inset * 2)
            }
        }
        .padding(Self.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bubble, in: .rect(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20).strokeBorder(palette.line, lineWidth: ZineNextTokens.Size.rule)
        }
    }
}

// MARK: - The band below

/// Links as rows on hairlines: the first `NextBookmarkPage.linkLimit` with "Show all N links" for
/// the rest. The description's links on the band; a post's under it.
struct NextBookmarkLinks: View {
    let heading: String
    let links: [NextEpisodeLink]
    let palette: NextBookmarkPalette
    @Binding var showingAll: Bool

    @Environment(\.openURL) private var openURL

    var body: some View {
        let shown = showingAll ? links : Array(links.prefix(NextBookmarkPage.linkLimit))
        return VStack(alignment: .leading, spacing: 4) {
            NextBookmarkHeading(text: heading)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown, id: \.url) { link in
                    Button {
                        if let url = URL(string: link.url) { openURL(url) }
                    } label: {
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(link.label)
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(link.host)
                                    .font(.system(size: 14))
                                    .foregroundStyle(palette.muted)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.muted)
                        }
                        .padding(.vertical, 12)
                        .frame(minHeight: 50)
                        .overlay(alignment: .bottom) { NextBookmarkRule(palette: palette) }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.nextBookmark)
                }
            }
            if links.count > NextBookmarkPage.linkLimit {
                NextBookmarkOutlineButton(
                    title: NextBookmarkPage.showAllLinks(links.count, showingAll: showingAll), palette: palette
                ) {
                    showingAll.toggle()
                }
                .padding(.top, 12)
            }
        }
    }
}

/// A show's whole description, as a show page's About.
struct NextBookmarkAbout: View {
    let page: NextBookmarkPage
    let palette: NextBookmarkPalette

    var body: some View {
        if let about = page.aboutText {
            VStack(alignment: .leading, spacing: 12) {
                NextBookmarkHeading(text: "About")
                NextBookmarkProse(text: about, palette: palette)
                    .textSelection(.enabled)
            }
        }
    }
}

/// The item's facts in a loose grid, label over value, as a show page's Information.
struct NextBookmarkInformation: View {
    let page: NextBookmarkPage
    let palette: NextBookmarkPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            NextBookmarkHeading(text: "Information")
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: 24, alignment: .topLeading)],
                alignment: .leading, spacing: 18
            ) {
                ForEach(page.information, id: \.self) { fact in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(fact.label)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.muted)
                        Text(fact.value)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(palette.ink)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Full-width sections on the darker band. Carousels run to the page's edges; everything else
/// keeps the page's margins.
struct NextBookmarkBand: View {
    let item: NextItem
    let layout: NextBookmarkLayout
    let store: NextBookmarkStore
    let client: NextAPIClient
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics
    @Binding var expanded: NextBookmarkExpanded

    private var page: NextBookmarkPage { layout.page }

    var body: some View {
        VStack(alignment: .leading, spacing: 44) {
            ForEach(page.bandSections, id: \.self) { section in
                switch section {
                case .people: people
                case .siblingCards: cards
                case .chapters:
                    margined(NextBookmarkChapters(item: item, page: page, palette: palette).frame(maxWidth: 620))
                case .links:
                    margined(
                        NextBookmarkLinks(
                            heading: "Links from the description", links: page.links, palette: palette,
                            showingAll: $expanded.links)
                            .frame(maxWidth: 620, alignment: .leading))
                case .glance: margined(NextBookmarkGlance(page: page, palette: palette))
                case .topics: margined(NextBookmarkTopics(page: page, palette: palette))
                case .about: margined(NextBookmarkAbout(page: page, palette: palette))
                case .information: margined(NextBookmarkInformation(page: page, palette: palette))
                case .notes:
                    margined(
                        NextBookmarkNotes(item: item, store: store, palette: palette)
                            .id(item.id)
                            .frame(maxWidth: 620, alignment: .leading))
                case .books, .booksBeside:
                    margined(
                        NextBookmarkBooks(
                            heading: section == .books ? "Books" : "Named beside it",
                            books: section == .books ? page.books.books : page.booksBeside, store: store,
                            client: client, palette: palette)
                            .frame(maxWidth: 620, alignment: .leading))
                case .siblings, .opening, .post, .postLinks, .cameFrom: EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func margined(_ content: some View) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, metrics.leading)
            .padding(.trailing, metrics.trailing)
    }

    /// `lazy`: cards load as they scroll in. People are few, and an eager row sizes each circle's
    /// name and role in full (a lazy one cut the role under a two-line name).
    private func carousel(
        spacing: CGFloat, lazy: Bool = true, @ViewBuilder _ content: () -> some View
    ) -> some View {
        ScrollView(.horizontal) {
            if lazy {
                LazyHStack(alignment: .top, spacing: spacing) { content() }
            } else {
                HStack(alignment: .top, spacing: spacing) { content() }
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.leading, metrics.leading, for: .scrollContent)
        .contentMargins(.trailing, metrics.trailing, for: .scrollContent)
    }

    // MARK: People

    private var people: some View {
        let side: CGFloat = metrics.twoColumns ? 128 : 96
        return VStack(alignment: .leading, spacing: 16) {
            margined(NextBookmarkHeading(text: page.mentionsHeading))
            carousel(spacing: metrics.isPhone ? 16 : 24, lazy: false) {
                ForEach(Array(page.mentions.enumerated()), id: \.offset) { _, mention in
                    if let personID = mention.personID {
                        // Someone the People tab knows opens their person page.
                        NavigationLink {
                            NextPersonView(id: personID, name: mention.name, client: client, cache: store.itemCache)
                                .zinePushedDestinationChrome()
                        } label: {
                            personCircle(mention, side: side)
                        }
                        .buttonStyle(.nextBookmark)
                        .accessibilityHint("Opens \(mention.name)'s page")
                        .accessibilityIdentifier("next-bookmark-person")
                    } else {
                        personCircle(mention, side: side)
                    }
                }
            }
        }
    }

    private func personCircle(_ mention: NextBookmarkMention, side: CGFloat) -> some View {
        VStack(spacing: 10) {
            // A person the People tab knows shows their photo; the item's creator the creator's
            // picture; the rest keep initials.
            if let picture = NextBookmarkView.https(mention.imageURL)
                ?? (mention.isCreator ? NextBookmarkView.https(item.content.creatorImageUrl) : nil) {
                NextBookmarkAvatar(url: picture, size: side, palette: palette)
            } else {
                Text(mention.initials)
                    .font(.system(size: side * 0.3, weight: .medium))
                    .foregroundStyle(palette.ink.opacity(0.85))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .frame(width: side, height: side)
                    .background(palette.avatarFill, in: .circle)
                    .accessibilityHidden(true)
            }
            VStack(spacing: 2) {
                Text(mention.name)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(mention.role)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: side + 12)
        .accessibilityElement(children: .combine)
    }

    // MARK: More from, as cards

    private var cards: some View {
        let rows = layout.everything.flatMap(\.rows)
        let width: CGFloat = metrics.isPhone ? 200 : 240
        return VStack(alignment: .leading, spacing: 16) {
            margined(NextBookmarkHeading(text: page.siblingsHeading))
            carousel(spacing: 16) {
                if !store.siblingsLoaded {
                    // Cards of the real ones' size while the list is on its way.
                    ForEach(0..<3, id: \.self) { _ in
                        NextBookmarkPlaceholderCard(width: width, palette: palette)
                    }
                }
                ForEach(rows) { row in
                    card(row, width: width)
                }
            }
        }
    }

    private func card(_ row: NextSiblingRow, width: CGFloat) -> some View {
        let sibling = row.item
        return VStack(alignment: .leading, spacing: 8) {
            NavigationLink {
                NextBookmarkView(itemID: sibling.id, item: sibling, client: client, cache: store.itemCache, origin: NextOpenContext(surface: "bookmark"))
                    .zineTabStackPage()
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    if row.kind != .post {
                        NextBookmarkThumbnail(
                            url: NextBookmarkView.https(sibling.content.thumbnail),
                            size: CGSize(width: width, height: row.kind == .podcast ? width : width * 9 / 16),
                            palette: palette)
                    }
                    Text(row.label)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(row.kind == .post ? 5 : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: width, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.nextBookmark)
            HStack(spacing: 0) {
                Text(row.meta)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                NextBookmarkRowMenu(sibling: sibling, key: row.key, store: store, palette: palette)
                    .padding(.vertical, -10)
                    .padding(.trailing, -12)
            }
        }
        .frame(width: width, alignment: .leading)
        .opacity(row.key == .finished ? 0.6 : 1)
    }
}

/// Grey rows of about a "More from" row's size: what the list beside the hero holds while the
/// item or the list is on its way, so their arrival moves little.
struct NextBookmarkPlaceholderRows: View {
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics
    var count = 3
    /// A heading-sized bar first, as the section that will replace it starts with one.
    var heading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if heading {
                RoundedRectangle(cornerRadius: 4).fill(palette.bubble)
                    .frame(width: 160, height: 18)
                    .padding(.vertical, 7)
                    .padding(.bottom, 4)
            }
            ForEach(0..<count, id: \.self) { _ in
                HStack(alignment: .center, spacing: 14) {
                    RoundedRectangle(cornerRadius: 8).fill(palette.bubble)
                        .frame(width: (metrics.isPhone ? 56 : 64) * 16 / 9, height: metrics.isPhone ? 56 : 64)
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 4).fill(palette.bubble).frame(height: 16)
                        RoundedRectangle(cornerRadius: 3).fill(palette.bubble).frame(width: 110, height: 12)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) { NextBookmarkRule(palette: palette) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// A grey card of a "More from" card's size.
struct NextBookmarkPlaceholderCard: View {
    let width: CGFloat
    let palette: NextBookmarkPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 8).fill(palette.bubble).frame(width: width, height: width * 9 / 16)
            RoundedRectangle(cornerRadius: 4).fill(palette.bubble).frame(width: width * 0.8, height: 15)
            RoundedRectangle(cornerRadius: 3).fill(palette.bubble).frame(width: width * 0.5, height: 12)
        }
        .frame(width: width, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// Zine's summary, when the hero shows the creator's own description.
struct NextBookmarkGlance: View {
    let page: NextBookmarkPage
    let palette: NextBookmarkPalette

    var body: some View {
        if let glance = page.glance {
            VStack(alignment: .leading, spacing: 12) {
                NextBookmarkHeading(text: "At a glance")
                NextBookmarkProse(text: glance, palette: palette)
                    .textSelection(.enabled)
            }
        }
    }
}

struct NextBookmarkTopics: View {
    let page: NextBookmarkPage
    let palette: NextBookmarkPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NextBookmarkHeading(text: "Topics")
            NextBookmarkChips(values: page.topics, palette: palette)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Topics: " + page.topics.joined(separator: ", "))
        }
    }
}

/// Your notes on the item, and a field to add one.
struct NextBookmarkNotes: View {
    let item: NextItem
    let store: NextBookmarkStore
    let palette: NextBookmarkPalette
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NextBookmarkHeading(text: "Your notes")
            if item.context.isEmpty {
                Text("Nothing yet. A line about why you kept this helps you find it later.")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(item.context) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.text)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            if entry.origin == "inferred" {
                                Text("Added by Zine")
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.muted)
                            }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                TextField(
                    "", text: $note,
                    prompt: Text("Add a thought for later").foregroundStyle(palette.muted),
                    axis: .vertical
                )
                .lineLimit(2...8)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.ink)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(palette.bubble, in: .rect(cornerRadius: ZineNextTokens.Radius.media))
                .overlay {
                    RoundedRectangle(cornerRadius: ZineNextTokens.Radius.media)
                        .strokeBorder(palette.outline, lineWidth: 1)
                }
                .disabled(store.isWorking)
                .accessibilityLabel("Add a thought for later")
                .accessibilityIdentifier("next-bookmark-note")
                NextBookmarkOutlineButton(
                    title: store.isSavingNote ? "Saving…" : "Keep this note", palette: palette
                ) {
                    let text = note
                    Task {
                        if await store.addNote(text) { note = "" }
                    }
                }
                .disabled(store.isWorking || note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("next-bookmark-keep-note")
            }
        }
    }
}

// MARK: - Small parts

/// A section's heading: 19pt semibold at the system's spacing, a step under the title token's
/// tight bold, as Music and Podcasts head their sections.
struct NextBookmarkHeading: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 19, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

struct NextBookmarkProse: View {
    let text: String
    let palette: NextBookmarkPalette
    var lines: Int?

    var body: some View {
        let style = ZineNextTokens.TypeScale.reading
        Text(text)
            .font(.system(size: style.size, weight: style.weight))
            .lineSpacing(style.size * (style.lineHeight - 1.2))
            .foregroundStyle(palette.ink)
            .lineLimit(lines)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 620, alignment: .leading)
    }
}

struct NextBookmarkRule: View {
    let palette: NextBookmarkPalette

    var body: some View {
        Rectangle().fill(palette.line.opacity(0.65)).frame(height: ZineNextTokens.Size.rule)
    }
}

struct NextBookmarkAlert: View {
    let text: String
    let palette: NextBookmarkPalette

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.bubble, in: .rect(cornerRadius: ZineNextTokens.Radius.media))
            .accessibilityAddTraits(.updatesFrequently)
    }
}

struct NextBookmarkAvatar: View {
    let url: URL
    let size: CGFloat
    let palette: NextBookmarkPalette
    /// Times the picture under `-next-perf-log` (`CachedRemoteImage.perfName`).
    var perfName: String? = nil
    /// A site's icon: often a dark mark on nothing, drawn for a white page, so it stands on white.
    var isIcon = false

    var body: some View {
        CachedRemoteImage(url: url, targetSize: CGSize(width: size, height: size), perfName: perfName) {
            palette.bubble
        }
        .frame(width: size, height: size)
        .background(isIcon ? Color.white : .clear)
        .clipShape(.circle)
        .overlay { Circle().strokeBorder(palette.line, lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

/// A round button: a soft tinted circle, a shade brighter with a heavier (or filled) symbol when
/// pressed, so only the Open pill beside it is solid (Erik, 6 Dec 2026); or an outline for the
/// rows of "More from".
struct NextBookmarkRoundButton: View {
    let symbol: String
    var pressed = false
    var outlined = false
    var size: CGFloat = 47
    var haptic: UIImpactFeedbackGenerator.FeedbackStyle = .heavy
    let palette: NextBookmarkPalette
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: pressed ? .bold : .medium))
                .foregroundStyle(palette.ink)
                .frame(width: size, height: size)
                .background {
                    if outlined {
                        Circle().strokeBorder(palette.outline, lineWidth: 1)
                    } else {
                        Circle().fill(pressed ? palette.ink.opacity(0.24) : palette.bubble)
                    }
                }
                .contentShape(.circle)
        }
        .buttonStyle(NextBookmarkButtonStyle(haptic: haptic))
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityAddTraits(pressed ? .isSelected : [])
    }
}

struct NextBookmarkOutlineButton: View {
    let title: String
    let palette: NextBookmarkPalette
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.ink)
                .padding(.horizontal, 18)
                .frame(height: 44)
                .overlay { Capsule().strokeBorder(palette.outline, lineWidth: 1) }
                .contentShape(.capsule)
        }
        .buttonStyle(.nextBookmark)
        .opacity(isEnabled ? 1 : 0.5)
    }
}

/// A wide soft capsule with a mark and a word, as a show page's "Show Website".
struct NextBookmarkWideButton: View {
    let symbol: String
    let title: String
    let palette: NextBookmarkPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                Text(title).font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(palette.ink)
            .frame(maxWidth: 360, minHeight: 50)
            .background(palette.bubble, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.nextBookmark)
    }
}

/// A list row's or card's picture: rounded, with a hairline edge, a soft fill while it loads or
/// when there is none.
struct NextBookmarkThumbnail: View {
    let url: URL?
    let size: CGSize
    let palette: NextBookmarkPalette

    var body: some View {
        Group {
            if let url {
                CachedRemoteImage(url: url, targetSize: size) { palette.bubble }
            } else {
                palette.bubble
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(palette.line, lineWidth: ZineNextTokens.Size.rule)
        }
        .accessibilityHidden(true)
    }
}

struct NextBookmarkChips: View {
    let values: [String]
    let palette: NextBookmarkPalette

    var body: some View {
        NextBookmarkFlow(spacing: 8) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                Text(value)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(palette.bubble, in: .capsule)
            }
        }
    }
}

/// Lays its children out in rows, wrapping to the next row when one is full.
struct NextBookmarkFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                let width = min(size.width, bounds.width)
                subviews[index].place(
                    at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: size.height))
                x += width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let width = min(size.width, maxWidth)
            let needed = current.indices.isEmpty ? width : current.width + spacing + width
            if needed > maxWidth, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? width : current.width + spacing + width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
