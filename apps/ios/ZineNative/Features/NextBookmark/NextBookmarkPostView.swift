import SwiftUI

/// One post, drawn in Zine's own style: who wrote it, its words as written, then its pictures
/// whole. A post it replies to is drawn the same way above it, smaller and quieter, joined by a
/// rule down the side.
struct NextBookmarkPostView: View {
    let post: NextPost
    let context: Bool
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics
    /// How much narrower than the column the post is drawn (its card's padding).
    var inset: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            byline
            if let headline = post.headline, !context {
                Text(headline)
                    .font(.system(size: metrics.headlineSize, weight: metrics.titleWeight))
                    .tracking(metrics.headlineTracking)
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            if !post.text.isEmpty {
                Text(words)
                    .font(.system(size: context ? 15 : (post.headline == nil ? 16 : 15)))
                    .lineSpacing(context ? 4 : 5)
                    .foregroundStyle(context ? palette.muted : palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if !post.pictures.isEmpty {
                NextBookmarkPostPictures(
                    pictures: Array(post.pictures.prefix(4)), maxHeight: context ? 260 : 560,
                    width: max(0, metrics.columnWidth - inset - (context ? 20 : 0)), palette: palette)
            }
            if post.headline != nil, !context {
                Text("These are its opening lines. The rest is on X.")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
            }
        }
        .padding(.leading, context ? 18 : 0)
        .padding(.bottom, context ? 22 : 0)
        .overlay(alignment: .leading) {
            if context {
                Rectangle().fill(palette.line).frame(width: 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var byline: some View {
        HStack(spacing: 12) {
            if let avatar = post.avatarURL {
                NextBookmarkAvatar(url: avatar, size: context ? 28 : 40, palette: palette)
            }
            let meta = NextBookmarkPage.postByline(post)
            if context {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let name = post.name {
                        Text(name).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    }
                    Text(meta).font(.system(size: 13)).foregroundStyle(palette.muted).lineLimit(1)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    if let name = post.name {
                        Text(name).font(.system(size: 17, weight: .bold)).tracking(-0.17).lineLimit(1)
                    }
                    if !meta.isEmpty {
                        Text(meta).font(.system(size: 13)).foregroundStyle(palette.muted).lineLimit(1)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The words with their links and @mentions as links, underlined and quieter.
    private var words: AttributedString {
        var result = AttributedString()
        for part in NextBookmarkText.linkParts(post.text) {
            var run = AttributedString(part.text)
            if let href = part.href, let url = URL(string: href) {
                run.link = url
                run.swiftUI.foregroundColor = palette.muted
                run.underlineStyle = .single
            }
            result += run
        }
        return result
    }
}

/// A post's pictures: one keeps its own shape and is never enlarged past the column; two to four
/// sit in a grid of squares.
private struct NextBookmarkPostPictures: View {
    let pictures: [NextPost.Picture]
    let maxHeight: CGFloat
    let width: CGFloat
    let palette: NextBookmarkPalette

    var body: some View {
        Group {
            if pictures.count == 1, let picture = pictures.first {
                single(picture)
            } else {
                let side = max(0, (width - 6) / 2)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(pictures, id: \.url) { picture in
                        CachedRemoteImage(url: picture.url, targetSize: CGSize(width: side, height: side)) {
                            palette.bubble
                        }
                        .frame(height: side)
                        .frame(maxWidth: .infinity)
                        .clipped()
                    }
                }
            }
        }
        .clipShape(.rect(cornerRadius: ZineNextTokens.Radius.media))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func single(_ picture: NextPost.Picture) -> some View {
        let ratio = picture.width.flatMap { w in picture.height.map { h in h > 0 ? w / h : 16 / 9 } } ?? 16 / 9
        let shownWidth = min(width, picture.width ?? width, maxHeight * ratio)
        CachedRemoteImage(
            url: picture.url, targetSize: CGSize(width: shownWidth, height: shownWidth / ratio), contentMode: .fit
        ) {
            palette.bubble
        }
        .frame(width: shownWidth, height: shownWidth / ratio)
        .background(palette.bubble)
    }
}
