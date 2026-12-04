import SwiftUI
import UIKit

// The parts of the bookmark page. Each draws what `NextBookmarkPage` decided, in the page's
// palette; sizes follow `apps/next-web/src/bookmark-page.css`.

// MARK: - First screen, left: the item and its buttons

struct NextBookmarkLead: View {
    let item: NextItem
    let page: NextBookmarkPage
    let posts: [NextPost]
    let store: NextBookmarkStore
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if page.kind == .post {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(posts) { post in
                        NextBookmarkPostView(
                            post: post, context: post.id != posts.last?.id, palette: palette, metrics: metrics)
                    }
                }
                .padding(.top, 4)
            } else {
                picture
                Text(page.title)
                    .font(.system(size: metrics.titleSize, weight: metrics.titleWeight))
                    .tracking(metrics.titleTracking)
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .accessibilityAddTraits(.isHeader)
                creatorRow
            }
            actions
                .padding(.top, page.kind == .post ? 10 : 6)
            if let failure = store.failure {
                NextBookmarkAlert(text: failure, palette: palette)
            } else if let notice = store.notice {
                Text(notice)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
            }
            if let summary = page.summaryUnderActions {
                Text(summary)
                    .font(.system(size: 15))
                    .lineSpacing(7)
                    .foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
        }
    }

    @ViewBuilder private var picture: some View {
        if let url = NextBookmarkView.https(item.content.thumbnail) {
            let podcast = page.kind == .podcast
            let width = podcast ? min(metrics.columnWidth, 380) : metrics.columnWidth
            let height = podcast ? width : width * 9 / 16
            CachedRemoteImage(url: url, targetSize: CGSize(width: width, height: height)) {
                palette.bubble
            }
            .frame(width: width, height: height)
            .clipShape(.rect(cornerRadius: ZineNextTokens.Radius.media))
            .padding(.top, 4)
            .accessibilityHidden(true)
        }
    }

    private var creatorRow: some View {
        HStack(spacing: 12) {
            if let avatar = NextBookmarkView.https(item.content.creatorImageUrl) {
                NextBookmarkAvatar(url: avatar, size: 40, palette: palette)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let creator = page.creator {
                    Text(creator)
                        .font(.system(size: 17, weight: .bold))
                        .tracking(-0.17)
                        .foregroundStyle(palette.ink)
                }
                metaLine
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var metaLine: Text {
        let rest = page.meta.joined(separator: " · ")
        guard let left = page.left else { return Text(rest) }
        return Text("\(left) left").foregroundStyle(palette.accentText).fontWeight(.bold)
            + Text(rest.isEmpty ? "" : " · " + rest)
    }

    private var actions: some View {
        let bookmarked = store.isBookmarked
        let finished = store.isFinished
        return HStack(spacing: metrics.isPhone ? 8 : 12) {
            NextBookmarkRoundButton(
                symbol: bookmarked ? "bookmark.fill" : "bookmark", pressed: bookmarked, haptic: .medium,
                palette: palette
            ) {
                store.setBookmarked(!bookmarked)
            }
            .accessibilityLabel(NextBookmarkPage.bookmarkLabel(bookmarked))
            .accessibilityIdentifier("next-bookmark-toggle")

            Button {
                if let url = URL(string: item.content.url) { openURL(url) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: sourceSymbol)
                        .font(.system(size: 17, weight: .semibold))
                    Text(page.actionLabel)
                        .font(.system(size: 16, weight: .bold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, metrics.isPhone ? 18 : 24)
                .frame(height: 52)
                .foregroundStyle(palette.canvas)
                .background(palette.ink, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.nextBookmark)
            .layoutPriority(1)
            .accessibilityLabel(page.actionLabel)
            .accessibilityIdentifier("next-bookmark-open")

            NextBookmarkRoundButton(symbol: "checkmark", pressed: finished, haptic: .medium, palette: palette) {
                store.setFinished(!finished)
            }
            .disabled(!store.canFinish)
            .accessibilityLabel(NextBookmarkPage.finishedLabel(finished))
            .accessibilityIdentifier("next-bookmark-finished")
        }
    }

    /// The main button's mark: YouTube's play box, a play triangle for anything else that plays,
    /// an arrow for anything read.
    private var sourceSymbol: String {
        if item.content.platform == "youtube" { return "play.rectangle.fill" }
        return page.kind == .video || page.kind == .podcast ? "play.fill" : "arrow.up.right"
    }
}

// MARK: - First screen, right: more from the creator, or what the item is about

struct NextBookmarkSide: View {
    let item: NextItem
    let page: NextBookmarkPage
    let everything: [NextSiblingGroup]
    let store: NextBookmarkStore
    let client: NextAPIClient
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics
    @Binding var expanded: NextBookmarkExpanded

    var body: some View {
        if page.expectSiblings {
            siblings
        } else {
            VStack(alignment: .leading, spacing: 28) {
                if page.showsGlanceInSide, let summary = page.summary {
                    VStack(alignment: .leading, spacing: 12) {
                        NextBookmarkHeading(text: "At a glance")
                        NextBookmarkProse(text: summary, palette: palette)
                    }
                }
                if page.hasAboutBlock {
                    NextBookmarkAbout(item: item, page: page, palette: palette, expanded: $expanded)
                }
            }
        }
    }

    private var siblings: some View {
        let short = NextBookmarkSiblings.orderSiblings(
            saved: store.savedSiblings, feed: store.feedSiblings, finished: store.finishedSiblings,
            currentId: item.id, limits: NextBookmarkPage.shortList)
        let count = { (groups: [NextSiblingGroup]) in groups.reduce(0) { $0 + $1.items.count } }
        let groups = expanded.siblings ? everything : short
        return VStack(alignment: .leading, spacing: 0) {
            NextBookmarkHeading(text: "More from \(page.creator ?? page.host)")
                .padding(.bottom, 8)
            if !store.siblingsLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 88)
            }
            ForEach(groups) { group in
                if let title = NextBookmarkPage.groupTitle(group.key) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 18)
                        .padding(.bottom, 8)
                        .overlay(alignment: .top) { NextBookmarkRule(palette: palette) }
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(group.items) { sibling in
                    row(sibling, key: group.key)
                }
            }
            if count(everything) > count(short) {
                NextBookmarkOutlineButton(
                    title: NextBookmarkPage.showAllSiblings(count(everything), showingAll: expanded.siblings),
                    palette: palette
                ) {
                    expanded.siblings.toggle()
                }
                .padding(.top, 14)
            }
        }
    }

    private func row(_ sibling: NextItem, key: NextSiblingGroup.Key) -> some View {
        let kind = NextBookmarkText.kindOf(sibling.content.type)
        let name = sibling.content.title ?? "this"
        return HStack(spacing: 12) {
            NavigationLink {
                NextBookmarkView(itemID: sibling.id, item: sibling, client: client)
            } label: {
                HStack(spacing: 14) {
                    if kind != .post {
                        let height: CGFloat = metrics.isPhone || metrics.width <= 760 ? 45 : 58
                        let width = kind == .podcast ? height : height * 16 / 9
                        Group {
                            if let url = NextBookmarkView.https(sibling.content.thumbnail) {
                                CachedRemoteImage(url: url, targetSize: CGSize(width: width, height: height)) {
                                    palette.bubble
                                }
                            } else {
                                palette.bubble
                            }
                        }
                        .frame(width: width, height: height)
                        .clipShape(.rect(cornerRadius: 8))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(NextBookmarkPage.siblingLabel(sibling, creator: page.creator))
                            .font(.system(size: 15, weight: .semibold))
                            .tracking(-0.15)
                            .foregroundStyle(palette.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        let meta = NextBookmarkPage.siblingMeta(sibling)
                        if !meta.isEmpty {
                            Text(meta)
                                .font(.system(size: 12))
                                .foregroundStyle(palette.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 11)
                .contentShape(.rect)
            }
            .buttonStyle(.nextBookmark)
            .opacity(key == .finished ? 0.6 : 1)

            switch key {
            case .feed:
                NextBookmarkRoundButton(symbol: "plus", outlined: true, size: 44, palette: palette) {
                    Task { await store.saveSibling(id: sibling.id) }
                }
                .disabled(store.isWorking)
                .accessibilityLabel("Save \(name)")
            case .saved:
                NextBookmarkRoundButton(symbol: "checkmark", outlined: true, size: 44, palette: palette) {
                    Task { await store.finishSibling(id: sibling.id) }
                }
                .disabled(store.isWorking)
                .accessibilityLabel("Mark \(name) as finished")
            case .finished:
                EmptyView()
            }
        }
        .overlay(alignment: .top) { NextBookmarkRule(palette: palette) }
    }
}

// MARK: - Below the first screen, on the band

struct NextBookmarkBelow: View {
    let item: NextItem
    let page: NextBookmarkPage
    let store: NextBookmarkStore
    let palette: NextBookmarkPalette
    @Binding var expanded: NextBookmarkExpanded

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 48) {
            if !page.chapters.isEmpty { chapters }
            if page.expectSiblings, page.hasAboutBlock {
                NextBookmarkAbout(item: item, page: page, palette: palette, expanded: $expanded)
            }
            if !page.people.isEmpty || !page.mentioned.isEmpty { mentions }
            if !page.links.isEmpty { links }
            NextBookmarkNotes(item: item, store: store, palette: palette)
                .id(item.id)
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chapters: some View {
        VStack(alignment: .leading, spacing: 12) {
            NextBookmarkHeading(text: "Chapters")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(page.chapters.enumerated()), id: \.offset) { _, chapter in
                    let href = NextBookmarkText.chapterURL(
                        item.content.url, platform: item.content.platform ?? "", seconds: chapter.startSeconds)
                    let row = HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(NextBookmarkText.chapterStamp(chapter.startSeconds))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(palette.muted)
                            .frame(width: 56, alignment: .leading)
                        Text(chapter.title)
                            .font(.system(size: 15, weight: .medium))
                            .tracking(-0.15)
                            .foregroundStyle(palette.ink)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 12)
                    .overlay(alignment: .top) { NextBookmarkRule(palette: palette) }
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

    private var mentions: some View {
        VStack(alignment: .leading, spacing: 12) {
            NextBookmarkHeading(text: "People and things mentioned")
            if !page.people.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 20)], alignment: .center, spacing: 20) {
                    ForEach(Array(page.people.enumerated()), id: \.offset) { _, person in
                        VStack(spacing: 10) {
                            Text(NextBookmarkText.initials(person.name))
                                .font(.system(size: 28, weight: .bold))
                                .tracking(-0.84)
                                .frame(width: 88, height: 88)
                                .background(palette.bubble, in: .circle)
                                .accessibilityHidden(true)
                            Text(person.name)
                                .font(.system(size: 15, weight: .bold))
                                .multilineTextAlignment(.center)
                        }
                    }
                }
                .padding(.top, 6)
            }
            if !page.mentioned.isEmpty {
                NextBookmarkChips(values: page.mentioned.map(\.name), palette: palette)
            }
        }
    }

    private var links: some View {
        let shown = expanded.links ? page.links : Array(page.links.prefix(NextBookmarkPage.linkLimit))
        return VStack(alignment: .leading, spacing: 12) {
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
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(link.host)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.muted)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 14)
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
            }
        }
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(page.footer)
                .font(.system(size: 13))
                .foregroundStyle(palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let url = URL(string: item.content.url), !page.host.isEmpty {
                Button { openURL(url) } label: {
                    HStack(spacing: 6) {
                        Text(page.host).font(.system(size: 14, weight: .semibold))
                        Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(palette.ink)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.nextBookmark)
            }
        }
        .padding(.top, 20)
        .overlay(alignment: .top) { NextBookmarkRule(palette: palette) }
    }
}

/// The description's prose, or the summary, and the topics.
struct NextBookmarkAbout: View {
    let item: NextItem
    let page: NextBookmarkPage
    let palette: NextBookmarkPalette
    @Binding var expanded: NextBookmarkExpanded

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NextBookmarkHeading(text: page.aboutHeading)
            if !page.about.isEmpty {
                if expanded.about, let full = page.fullDescription {
                    description(full)
                } else {
                    description(page.about, lines: 8)
                }
                if page.fullDescription != nil {
                    Button(expanded.about ? "Show less" : "Show the full description") {
                        expanded.about.toggle()
                    }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.ink)
                    .frame(minHeight: 44)
                    .buttonStyle(.nextBookmark)
                }
            } else if let summary = page.aboutBlockSummary {
                description(summary)
            }
            if !page.topics.isEmpty {
                NextBookmarkChips(values: page.topics, palette: palette)
                    .padding(.top, 4)
                    .accessibilityLabel("Topics: " + page.topics.joined(separator: ", "))
            }
        }
    }

    /// One size and spacing whether the description is cut short or shown in full.
    private func description(_ text: String, lines: Int? = nil) -> some View {
        Text(text)
            .font(.system(size: ZineNextTokens.TypeScale.body.size))
            .lineSpacing(8)
            .foregroundStyle(palette.ink)
            .lineLimit(lines)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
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

    var body: some View {
        CachedRemoteImage(url: url, targetSize: CGSize(width: size, height: size)) {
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
