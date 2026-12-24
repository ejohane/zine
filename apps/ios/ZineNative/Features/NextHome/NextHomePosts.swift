import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// Home's Posts page as a newspaper's front page of tweets (Erik, 24 Dec 2026): no cards, no
/// rules, ink on the page. A phone and a closed Duo read down one column; an opened Duo has a
/// smaller, tighter setting in two, one on each side of the fold, with each post built like a
/// tweet: photo on the left, name, handle and day on one line, words right beneath.
///
/// Its body is a run of views, so inside Home's lazy stack posts are laid out as they are reached.
/// The stack must have no spacing of its own: the gaps are designed per part.
struct NextHomePosts: View {
    let sections: [NextPostsSection]
    let layout: NextPostsLayout
    let transition: Namespace.ID?
    let open: (NextCardItem, NextCardSourceID) -> Void

    var body: some View {
        ForEach(sections) { section in
            heading(section)
            if let columns = layout.columns {
                // Named by its first post: a bare index repeats in every section, and the lazy stack then
                // draws only the first section's group.
                let places = Dictionary(uniqueKeysWithValues: section.posts.enumerated().map { ($0.element.id, $0.offset) })
                let groups = NextPostsPage.groups(section.posts, width: min(columns.left, columns.right))
                ForEach(Array(groups.enumerated()), id: \.element.first?.id) { index, group in
                    spread(group, section: section, places: places, columns: columns)
                        .padding(.top, index > 0 ? NextPostsLayout.columnPostGap : 0)
                }
            } else if section.kind == .watch {
                rail(section)
            } else {
                ForEach(Array(section.posts.enumerated()), id: \.element.id) { index, post in
                    button(post, in: section, at: index) { single(post) }
                        .padding(.top, index == 0 ? 0 : section.kind == .longReads ? 21 : 32)
                }
            }
        }
    }

    private var isWide: Bool { layout.columns != nil }

    private func heading(_ section: NextPostsSection) -> some View {
        let isFirst = section.id == sections.first?.id
        return Text(section.title)
            .font(.system(size: isWide ? 16 : 19, weight: .bold))
            .tracking(isWide ? -0.3 : -0.45)
            .foregroundStyle(Ember.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, isFirst ? 0 : isWide ? 28 : 46)
            .padding(.bottom, isWide ? 13 : 17)
            .accessibilityAddTraits(.isHeader)
    }

    private func button(
        _ post: NextHomePost, in section: NextPostsSection, at index: Int, @ViewBuilder label: () -> some View
    ) -> some View {
        NextHomePostButton(
            post: post, origin: NextOpenContext(surface: "home", section: section.title, position: index),
            transition: transition, open: open, label: label())
    }

    // MARK: One column

    @ViewBuilder private func single(_ post: NextHomePost) -> some View {
        if let headline = post.headline, post.media?.isVideo != true {
            VStack(alignment: .leading, spacing: 4) {
                words(headline, size: 15, line: 20, weight: .semibold, tracking: -0.2)
                HStack(spacing: 5) {
                    Text(post.card.creator.name).lineLimit(1)
                    state(post)
                }
                .font(.system(size: 13))
                .foregroundStyle(Ember.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                byline(post)
                if let headline = post.headline {
                    words(headline, size: 15, line: 20, weight: .semibold, tracking: -0.2)
                        .padding(.top, 7)
                } else {
                    text(post, lines: NextPostsPage.textLines, width: layout.content, size: 14.5, line: 21.5, gap: 9)
                        .padding(.top, 7)
                    article(post, size: 13, line: 19)
                        .padding(.top, 9)
                }
                if let media = post.media {
                    NextHomePostMedia(media: media, width: layout.content, radius: 14, play: 42)
                        .padding(.top, 11)
                }
            }
        }
    }

    /// The posts to watch, side by side and running off the page's edges.
    private func rail(_ section: NextPostsSection) -> some View {
        let width = min(300, layout.content)
        return ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(Array(section.posts.enumerated()), id: \.element.id) { index, post in
                    button(post, in: section, at: index) {
                        VStack(alignment: .leading, spacing: 0) {
                            if let media = post.media {
                                NextHomePostMedia(media: media, width: width, radius: 14, play: 42)
                                    .padding(.bottom, 13)
                            }
                            byline(post)
                            words(post.headline ?? post.paragraphs.joined(separator: " "), size: 14, line: 20)
                                .lineLimit(2)
                                .padding(.top, 6)
                        }
                        .frame(width: width, alignment: .topLeading)
                    }
                }
            }
            .scrollTargetLayout()
        }
        // From one edge of the page to the other, resting on the page's margin, so a tile that has
        // been swiped past leaves at the edge rather than being cut at the margin.
        .contentMargins(.horizontal, layout.margin, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .padding(.horizontal, -layout.margin)
    }

    private func byline(_ post: NextHomePost) -> some View {
        HStack(spacing: 8) {
            NextHomePostAvatar(creator: post.card.creator, side: 22)
            Text(post.card.creator.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .lineLimit(1)
                .layoutPriority(1)
            if let handle = post.card.creator.handle {
                Text(handle).font(.system(size: 13)).foregroundStyle(Ember.muted).lineLimit(1)
            }
            state(post).font(.system(size: 13))
        }
        .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
    }

    // MARK: Two columns

    private func spread(
        _ posts: [NextHomePost], section: NextPostsSection, places: [String: Int],
        columns: (left: CGFloat, right: CGFloat, gap: CGFloat)
    ) -> some View {
        let filled = NextPostsPage.columns(posts, width: min(columns.left, columns.right))
        return HStack(alignment: .top, spacing: columns.gap) {
            ForEach(0..<2, id: \.self) { side in
                let width = side == 0 ? columns.left : columns.right
                VStack(alignment: .leading, spacing: NextPostsLayout.columnPostGap) {
                    ForEach(filled[side]) { post in
                        button(post, in: section, at: places[post.id] ?? 0) { tweet(post, width: width) }
                    }
                }
                .frame(width: width, alignment: .topLeading)
            }
        }
    }

    private func tweet(_ post: NextHomePost, width: CGFloat) -> some View {
        let words = width - NextPostsLayout.gutter
        return HStack(alignment: .top, spacing: 9) {
            NextHomePostAvatar(creator: post.card.creator, side: 32)
            VStack(alignment: .leading, spacing: 0) {
                // A handle with no room for itself goes, rather than standing as "@h…".
                ViewThatFits(in: .horizontal) {
                    tweetByline(post, showsHandle: true)
                    tweetByline(post, showsHandle: false)
                }
                .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
                if let headline = post.headline {
                    self.words(headline, size: 13, line: 17, weight: .semibold, tracking: -0.1)
                        .padding(.top, 1)
                } else {
                    text(post, lines: post.media?.isVideo == true ? 3 : NextPostsPage.textLines, width: words,
                         size: 13, line: 17.5, gap: 6)
                        .padding(.top, 1)
                    article(post, size: 12, line: 16)
                        .padding(.top, 5)
                }
                if let media = post.media {
                    NextHomePostMedia(media: media, width: words, radius: 11, play: 34)
                        .padding(.top, 7)
                }
            }
            .frame(width: max(0, words), alignment: .topLeading)
        }
    }

    private func tweetByline(_ post: NextHomePost, showsHandle: Bool) -> some View {
        HStack(spacing: 4) {
            Text(post.card.creator.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .lineLimit(1)
                .layoutPriority(1)
            if showsHandle, let handle = post.card.creator.handle {
                Text(handle).lineLimit(1).fixedSize()
            }
            if let day = post.day {
                Text("· \(day)").lineLimit(1).fixedSize()
            }
            state(post)
        }
        .font(.system(size: 12.5))
        .foregroundStyle(Ember.muted)
    }

    // MARK: Parts

    private func words(_ text: String, size: CGFloat, line: CGFloat, weight: Font.Weight = .regular, tracking: CGFloat = 0) -> some View {
        Text(text)
            .font(.system(size: size, weight: weight))
            .tracking(tracking)
            .lineSpacing(max(0, line - size * 1.2))
            .foregroundStyle(Ember.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func text(
        _ post: NextHomePost, lines: Int, width: CGFloat, size: CGFloat, line: CGFloat, gap: CGFloat
    ) -> some View {
        let shown = NextHomePost.excerpt(
            post.paragraphs, lines: lines, width: NextPostsLayout.characters(width: width, size: size))
        if shown.isEmpty {
            if post.media == nil {
                Text("Shared a link").font(.system(size: size)).foregroundStyle(Ember.muted)
            }
        } else {
            VStack(alignment: .leading, spacing: gap) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, part in
                    words(part.text, size: size, line: line)
                        .lineLimit(part.lines)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The article a post carries, as one quiet line.
    @ViewBuilder private func article(_ post: NextHomePost, size: CGFloat, line: CGFloat) -> some View {
        if let title = post.article {
            HStack(alignment: .firstTextBaseline, spacing: size < 13 ? 5 : 7) {
                Image(systemName: "doc.text").font(.system(size: size - 1, weight: .medium))
                Text(title)
                    .font(.system(size: size, weight: .medium))
                    .lineSpacing(max(0, line - size * 1.2))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Ember.muted)
        }
    }

    @ViewBuilder private func state(_ post: NextHomePost) -> some View {
        if let state = post.state {
            Text("· \(state)").foregroundStyle(Ember.accentText).lineLimit(1).fixedSize()
        }
    }
}

/// A post as one button that zooms into its bookmark page.
private struct NextHomePostButton<Label: View>: View {
    let post: NextHomePost
    let origin: NextOpenContext
    let transition: Namespace.ID?
    let open: (NextCardItem, NextCardSourceID) -> Void
    let label: Label

    private var source: NextCardSourceID {
        NextCardSourceID(placement: .row, itemID: post.id, page: .posts, origin: origin)
    }

    var body: some View {
        Button {
            ActionRowHaptics.play()
            open(post.card, source)
        } label: {
            label.contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .modifier(NextCardZoomSource(id: source, namespace: transition))
        .nextItemShown(post.id, origin: origin)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home-post")
    }
}

private struct NextHomePostAvatar: View {
    let creator: NextCardItem.Creator
    let side: CGFloat

    var body: some View {
        ZStack {
            Ember.raised
            Text(creator.name.prefix(1).uppercased())
                .font(.system(size: side * 0.42, weight: .bold))
                .foregroundStyle(Ember.onRaised)
            if let url = creator.avatarURL {
                CachedRemoteImage(url: url, targetSize: CGSize(width: side, height: side)) { Color.clear }
            }
        }
        .frame(width: side, height: side)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

/// A post's video, with a play mark and its length, or its photo.
private struct NextHomePostMedia: View {
    let media: NextHomePost.Media
    let width: CGFloat
    let radius: CGFloat
    /// The play mark's width.
    let play: CGFloat

    var body: some View {
        let size = CGSize(width: max(0, width), height: max(0, width / NextPostsLayout.aspect(media)))
        CachedRemoteImage(url: media.url, targetSize: size) { Ember.line }
            .frame(width: size.width, height: size.height)
            .clipped()
            .overlay {
                if media.isVideo {
                    Image(systemName: "play.fill")
                        .font(.system(size: play * 0.42))
                        .foregroundStyle(.white)
                        .offset(x: play * 0.03)
                        .frame(width: play, height: play)
                        .background(.black.opacity(0.6), in: .circle)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let length = media.length {
                    Text(length)
                        .font(.system(size: play < 40 ? 10.5 : 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, play < 40 ? 5 : 6)
                        .padding(.vertical, play < 40 ? 2 : 3)
                        .background(.black.opacity(0.72), in: .rect(cornerRadius: 6))
                        .padding(play < 40 ? 6 : 8)
                }
            }
            .clipShape(.rect(cornerRadius: radius))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(media.isVideo ? ["Video", media.length].compactMap { $0 }.joined(separator: ", ") : "Photo")
    }
}
