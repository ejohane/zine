import SwiftUI
import UIKit

// The parts of the bookmark page after the hero. Each draws what `NextBookmarkPage` decided, in
// the page's palette: the list beside the hero (chapters or more from the creator, then links and
// the small facts), and the full-width band below (people, cards, glance, topics, your notes).
// Lists are rows on hairlines, never boxes.

// MARK: - Beside the hero

struct NextBookmarkSide: View {
    let item: NextItem
    let layout: NextBookmarkLayout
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
                case .chapters: chapters
                case .siblings: siblings
                case .links: links
                case .glance: NextBookmarkGlance(page: page, palette: palette)
                case .topics: NextBookmarkTopics(page: page, palette: palette)
                case .facts: facts
                case .people, .siblingCards, .notes: EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: Chapters

    private static let stampWidth: CGFloat = 60

    private var chapters: some View {
        VStack(alignment: .leading, spacing: 4) {
            NextBookmarkHeading(text: "Chapters")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(page.chapters.enumerated()), id: \.offset) { _, chapter in
                    let href = NextBookmarkText.chapterURL(
                        item.content.url, platform: item.content.platform ?? "", seconds: chapter.startSeconds)
                    let row = HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(NextBookmarkText.chapterStamp(chapter.startSeconds))
                            .font(.system(size: 14).monospacedDigit())
                            .foregroundStyle(palette.muted)
                            .frame(width: Self.stampWidth, alignment: .trailing)
                        Text(chapter.title)
                            .font(.system(size: 16))
                            .foregroundStyle(palette.ink)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 13)
                    .frame(minHeight: 44)
                    .overlay(alignment: .bottom) {
                        NextBookmarkRule(palette: palette).padding(.leading, Self.stampWidth + 12)
                    }
                    if let href, let url = URL(string: href) {
                        Button { openURL(url) } label: { row.contentShape(.rect) }
                            .buttonStyle(.nextBookmark)
                    } else {
                        row
                    }
                }
            }
        }
    }

    // MARK: More from the creator

    private var siblings: some View {
        let groups = expanded.siblings ? layout.everything : layout.short
        return VStack(alignment: .leading, spacing: 0) {
            NextBookmarkHeading(text: "More from \(page.creator ?? page.host)")
                .padding(.bottom, 4)
            if !store.siblingsLoaded {
                // Rows of about the real ones' size, so the list arriving does not move what is
                // below it by much.
                NextBookmarkPlaceholderRows(palette: palette, metrics: metrics, count: 3, heading: false)
                    .transition(.opacity)
            }
            ForEach(groups) { group in
                if let title = NextBookmarkPage.groupTitle(group.key) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 20)
                        .padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(group.rows) { sibling in
                    row(sibling)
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

    /// Date line, bold title and the row's one action on the left; the picture on the right.
    private func row(_ row: NextSiblingRow) -> some View {
        let sibling = row.item
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                NavigationLink {
                    NextBookmarkView(itemID: sibling.id, item: sibling, client: client, cache: store.itemCache)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        if !row.meta.isEmpty {
                            Text(row.meta)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.muted)
                                .lineLimit(1)
                        }
                        Text(row.label)
                            .font(.system(size: 16, weight: .bold))
                            .tracking(-0.16)
                            .foregroundStyle(palette.ink)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.nextBookmark)
                NextBookmarkSiblingAction(sibling: sibling, key: row.key, store: store, palette: palette)
            }
            if row.kind != .post {
                NavigationLink {
                    NextBookmarkView(itemID: sibling.id, item: sibling, client: client, cache: store.itemCache)
                } label: {
                    NextBookmarkThumbnail(
                        url: NextBookmarkView.https(sibling.content.thumbnail), size: thumbnailSize(row.kind),
                        palette: palette)
                }
                .buttonStyle(.nextBookmark)
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) { NextBookmarkRule(palette: palette) }
        .opacity(row.key == .finished ? 0.6 : 1)
    }

    private func thumbnailSize(_ kind: NextBookmarkKind) -> CGSize {
        let height: CGFloat = metrics.isPhone ? 64 : 80
        return CGSize(width: kind == .podcast ? height : height * 16 / 9, height: height)
    }

    // MARK: Links

    private var links: some View {
        let shown = expanded.links ? page.links : Array(page.links.prefix(NextBookmarkPage.linkLimit))
        return VStack(alignment: .leading, spacing: 4) {
            NextBookmarkHeading(text: "Links from the description")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown, id: \.url) { link in
                    Button {
                        if let url = URL(string: link.url) { openURL(url) }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(link.label)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(palette.ink)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(link.host)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.muted)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 13)
                        .frame(minHeight: 44)
                        .overlay(alignment: .bottom) { NextBookmarkRule(palette: palette) }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.nextBookmark)
                }
            }
            if page.links.count > NextBookmarkPage.linkLimit {
                NextBookmarkOutlineButton(
                    title: NextBookmarkPage.showAllLinks(page.links.count, showingAll: expanded.links),
                    palette: palette
                ) {
                    expanded.links.toggle()
                }
                .padding(.top, 12)
            }
        }
    }

    // MARK: Facts

    /// How it arrived and where it is, and the source, small and muted under the list.
    private var facts: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !page.footer.isEmpty {
                Text(page.footer)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let url = URL(string: item.content.url), !page.host.isEmpty {
                Button { openURL(url) } label: {
                    HStack(spacing: 5) {
                        Text(page.host).font(.system(size: 13, weight: .semibold))
                        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(palette.muted)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.nextBookmark)
                .accessibilityLabel("Open \(page.host)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A sibling's one action: save it from the feed, or mark a save finished. A finished one has none.
struct NextBookmarkSiblingAction: View {
    let sibling: NextItem
    let key: NextSiblingGroup.Key
    let store: NextBookmarkStore
    let palette: NextBookmarkPalette

    var body: some View {
        let name = sibling.content.title ?? "this"
        switch key {
        case .feed:
            NextBookmarkPillButton(symbol: "plus", title: "Save", palette: palette) {
                Task { await store.saveSibling(id: sibling.id) }
            }
            .disabled(store.isWorking)
            .accessibilityLabel("Save \(name)")
        case .saved:
            NextBookmarkPillButton(symbol: "checkmark", title: "Finish", palette: palette) {
                Task { await store.finishSibling(id: sibling.id) }
            }
            .disabled(store.isWorking)
            .accessibilityLabel("Mark \(name) as finished")
        case .finished:
            EmptyView()
        }
    }
}

// MARK: - The band below

/// Full-width sections on the darker band. Carousels run to the page's edges; everything else
/// keeps the page's margins.
struct NextBookmarkBand: View {
    let item: NextItem
    let layout: NextBookmarkLayout
    let store: NextBookmarkStore
    let client: NextAPIClient
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics

    private var page: NextBookmarkPage { layout.page }

    var body: some View {
        VStack(alignment: .leading, spacing: 44) {
            ForEach(page.bandSections, id: \.self) { section in
                switch section {
                case .people: people
                case .siblingCards: cards
                case .glance: margined(NextBookmarkGlance(page: page, palette: palette))
                case .topics: margined(NextBookmarkTopics(page: page, palette: palette))
                case .notes:
                    margined(
                        NextBookmarkNotes(item: item, store: store, palette: palette)
                            .id(item.id)
                            .frame(maxWidth: 620, alignment: .leading))
                case .chapters, .siblings, .links, .facts: EmptyView()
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

    private func carousel(spacing: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: spacing) { content() }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.leading, metrics.leading, for: .scrollContent)
        .contentMargins(.trailing, metrics.trailing, for: .scrollContent)
    }

    // MARK: People

    private var people: some View {
        let side: CGFloat = metrics.isPhone ? 96 : 128
        return VStack(alignment: .leading, spacing: 16) {
            margined(NextBookmarkHeading(text: page.mentionsHeading))
            carousel(spacing: metrics.isPhone ? 16 : 24) {
                ForEach(Array(page.mentions.enumerated()), id: \.offset) { _, mention in
                    VStack(spacing: 10) {
                        // Only the item's creator has a picture in the data; the rest keep initials.
                        if mention.isCreator, let picture = NextBookmarkView.https(item.content.creatorImageUrl) {
                            NextBookmarkAvatar(url: picture, size: side, palette: palette)
                        } else {
                            Text(mention.initials)
                                .font(.system(size: side * 0.36, weight: .bold))
                                .tracking(-side * 0.01)
                                .foregroundStyle(palette.ink)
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
                            Text(mention.role)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.muted)
                                .lineLimit(1)
                        }
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: side + 12)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: More from, as cards

    private var cards: some View {
        let rows = layout.everything.flatMap(\.rows)
        let width: CGFloat = metrics.isPhone ? 200 : 240
        return VStack(alignment: .leading, spacing: 16) {
            margined(NextBookmarkHeading(text: "More from \(page.creator ?? page.host)"))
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
                NextBookmarkView(itemID: sibling.id, item: sibling, client: client, cache: store.itemCache)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    NextBookmarkThumbnail(
                        url: NextBookmarkView.https(sibling.content.thumbnail),
                        size: CGSize(width: width, height: row.kind == .podcast ? width : width * 9 / 16),
                        palette: palette)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.label)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if !row.meta.isEmpty {
                            Text(row.meta)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.muted)
                                .lineLimit(1)
                        }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.nextBookmark)
            NextBookmarkSiblingAction(sibling: sibling, key: row.key, store: store, palette: palette)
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
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 3).fill(palette.bubble).frame(width: 110, height: 12)
                        RoundedRectangle(cornerRadius: 4).fill(palette.bubble).frame(height: 16)
                        RoundedRectangle(cornerRadius: 4).fill(palette.bubble).frame(width: 140, height: 16)
                        Capsule().fill(palette.bubble).frame(width: 82, height: 30).padding(.vertical, 7)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    RoundedRectangle(cornerRadius: 8).fill(palette.bubble)
                        .frame(width: (metrics.isPhone ? 64 : 80) * 16 / 9, height: metrics.isPhone ? 64 : 80)
                }
                .padding(.vertical, 16)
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

struct NextBookmarkHeading: View {
    let text: String

    var body: some View {
        let style = ZineNextTokens.TypeScale.title
        Text(text)
            .font(.system(size: style.size, weight: style.weight))
            .tracking(style.tracking)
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
        Rectangle().fill(palette.line).frame(height: ZineNextTokens.Size.rule)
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

    var body: some View {
        CachedRemoteImage(url: url, targetSize: CGSize(width: size, height: size), perfName: perfName) {
            palette.bubble
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .overlay { Circle().strokeBorder(palette.line, lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

/// A round button: filled when pressed (ink with the page colour inside), a soft fill otherwise,
/// or an outline for the rows of "More from".
struct NextBookmarkRoundButton: View {
    let symbol: String
    var pressed = false
    var outlined = false
    var size: CGFloat = 52
    var haptic: UIImpactFeedbackGenerator.FeedbackStyle = .light
    let palette: NextBookmarkPalette
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(pressed ? palette.canvas : palette.ink)
                .frame(width: size, height: size)
                .background {
                    if outlined {
                        Circle().strokeBorder(palette.outline, lineWidth: 1)
                    } else {
                        Circle().fill(pressed ? palette.ink : palette.bubble)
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

/// A small capsule with a mark and a word, as the references' row buttons; its target is 44 high.
struct NextBookmarkPillButton: View {
    let symbol: String
    let title: String
    let palette: NextBookmarkPalette
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .bold))
                Text(title).font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(palette.bubble, in: .capsule)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .opacity(isEnabled ? 1 : 0.5)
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
