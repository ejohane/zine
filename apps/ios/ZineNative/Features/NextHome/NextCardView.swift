import SwiftUI

// Native item cards for screens on the new API, after `packages/next-ui` (ItemCard, cards.css) and
// the rules in `packages/next-design/DESIGN.md`. Every size is designed at a fixed outer size and
// drawn at `scale`, so a card is magnified whole and its proportions hold (the web uses `zoom`).

private typealias Ember = ZineNextTokens.Colors

enum NextCardSize: Equatable {
    /// The big card of a Home block. `stage` is the picture's height in points.
    case large(stage: CGFloat)
    /// A list row beside the big card.
    case row
    /// The inbox rail.
    case tile
}

/// Text style in designed units: size, line height, weight.
private struct CardFont {
    var size: CGFloat
    var line: CGFloat
    var weight: Font.Weight

    func font(_ scale: CGFloat) -> Font { .system(size: size * scale, weight: weight) }
    /// SwiftUI's own line height for the system font is about 1.2 times its size.
    func spacing(_ scale: CGFloat) -> CGFloat { max(0, line - size * 1.2) * scale }
}

private extension Text {
    func card(_ style: CardFont, _ scale: CGFloat, tracking: CGFloat = 0) -> some View {
        font(style.font(scale))
            .tracking(tracking * style.size * scale)
            .lineSpacing(style.spacing(scale))
    }
}

struct NextCardView: View {
    let item: NextCardItem
    let size: NextCardSize
    /// Points per designed unit.
    let scale: CGFloat
    /// Outer width in points.
    let width: CGFloat
    var now = Date()
    /// Where the bookmark page zooms from; nil draws no zoom source.
    var transition: Namespace.ID?
    /// The filter page the card is on.
    var page: NextContentFilter = .all
    let open: (NextCardItem, NextCardSourceID) -> Void

    /// Unique per card on screen: the same item can be both in a block and on the inbox rail, and on
    /// more than one filter page.
    var sourceID: NextCardSourceID {
        let placement: NextCardPlacement = switch size {
        case .large: .hero
        case .row: .row
        case .tile: .inbox
        }
        return NextCardSourceID(placement: placement, itemID: item.id, page: page)
    }

    var body: some View {
        Button { open(item, sourceID) } label: {
            content
                .frame(width: width, height: height, alignment: .topLeading)
                .contentShape(.rect)
        }
        .buttonStyle(NextCardButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Opens the original")
        .modifier(NextCardZoomSource(id: sourceID, namespace: transition))
    }

    var height: CGFloat {
        switch size {
        case let .large(stage):
            hasStage ? stage + NextCardDesign.largeText * scale : NextCardDesign.large * scale
        case .row: NextCardDesign.row * scale
        case .tile: NextCardDesign.tileHeight * scale
        }
    }

    private var isPost: Bool { item.kind == .post }
    private var hasStage: Bool {
        switch size {
        case .large: !isPost && item.hasPicture
        case .tile: !isPost
        case .row: false
        }
    }

    private var accessibilityLabel: String {
        let name = item.title ?? "Post by \(item.creator.name)"
        let footer = [NextCardFormat.left(item), NextCardFormat.rest(item, now: now)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        return [name, item.creator.name, footer].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    // MARK: Type

    /// Title, words, summary and avatar, by size. Home's big card takes the list rows' type
    /// (Erik, 2 Dec 2026), except an article with no picture, which stays text-led.
    private var titleFont: CardFont {
        switch size {
        case .large where item.kind == .article && !item.hasPicture: CardFont(size: 28, line: 30, weight: .bold)
        case .large, .row: CardFont(size: 16, line: 18, weight: .bold)
        case .tile: CardFont(size: 16, line: 19, weight: .bold)
        }
    }

    private var titleLines: Int {
        switch size {
        case .large: isPost ? 2 : (item.hasPicture ? 3 : 4)
        case .row: isPost ? 1 : 2
        case .tile: isPost ? 2 : 4
        }
    }

    private var summaryFont: CardFont {
        switch size {
        case .large, .row: CardFont(size: 13, line: 18, weight: .regular)
        case .tile: CardFont(size: 13, line: 17, weight: .regular)
        }
    }

    private var wordsFont: CardFont {
        switch size {
        case .large where isPost: CardFont(size: 15, line: 21, weight: .medium)
        case .large where !item.hasPicture: CardFont(size: 16, line: 23, weight: .regular)
        case .large, .row: CardFont(size: 14, line: 18, weight: .medium)
        case .tile: CardFont(size: 13, line: 18, weight: .medium)
        }
    }

    private var avatar: CGFloat { size == .tile ? 24 : 18 }
    private var footerHeight: CGFloat { size == .tile ? 28 : 26 }
    private var gap: CGFloat { size == .tile ? 10 : 12 }

    // MARK: Layout

    @ViewBuilder private var content: some View {
        switch size {
        case .row: rowContent
        case let .large(stage): stacked(stage: stage)
        case .tile: stacked(stage: width * 9 / 16)
        }
    }

    /// Large and tile: picture, title, creator, content, footer.
    private func stacked(stage: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasStage {
                NextCardStage(item: item, scale: scale, radius: size == .tile ? 12 : 14)
                    .frame(width: width, height: stage)
                    .padding(.bottom, gap * scale)
            }
            heading
            if isPost {
                postBody
            } else if let text = ownWords ?? item.description {
                fill(text, style: ownWords == nil ? summaryFont : wordsFont, muted: ownWords == nil,
                     top: !item.hasPicture && size != .tile ? gap : 4)
            } else {
                Spacer(minLength: 0)
            }
            footer
        }
    }

    /// An article without a picture shows its own text at full strength.
    private var ownWords: String? {
        guard !isPost, !item.hasPicture, case .large = size else { return nil }
        return item.body
    }

    /// A compact row: picture beside text, the footer across the whole width under both.
    private var rowContent: some View {
        let rowHeight = (84 - 26) * scale
        let plays = item.kind == .video || item.kind == .podcast
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14 * scale) {
                if plays { thumb(height: rowHeight) }
                VStack(alignment: .leading, spacing: 0) {
                    heading
                    if isPost {
                        fill(item.body ?? "", style: wordsFont, muted: false, top: 2)
                    } else if let summary = item.description {
                        fill(summary, style: summaryFont, muted: true, top: 2)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !plays { thumb(height: rowHeight) }
            }
            .frame(height: rowHeight)
            Spacer(minLength: 0)
            footer
        }
    }

    @ViewBuilder private func thumb(height: CGFloat) -> some View {
        if let url = item.pictureURL {
            let thumbWidth = item.kind == .video ? height * 16 / 9 : height
            CachedRemoteImage(url: url, targetSize: CGSize(width: thumbWidth, height: height)) {
                Ember.line
            }
            .frame(width: thumbWidth, height: height)
            .clipShape(.rect(cornerRadius: ZineNextTokens.Radius.thumb * scale))
        }
    }

    @ViewBuilder private var heading: some View {
        if let title = item.title {
            Text(title)
                .card(titleFont, scale, tracking: -0.03)
                .foregroundStyle(Ember.ink)
                .lineLimit(titleLines)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, (size == .row ? 2 : 6) * scale)
        }
        NextCreatorLine(creator: item.creator, avatar: avatar, scale: scale)
    }

    @ViewBuilder private var postBody: some View {
        let text = item.body ?? ""
        let isLarge = if case .large = size { true } else { false }
        let loud = isLarge && !item.hasPicture && text.count < 90
        let style = loud ? CardFont(size: 21, line: 28, weight: .medium) : wordsFont
        if let url = item.pictureURL {
            fill(text, style: style, muted: false, top: gap)
                .frame(maxHeight: size == .tile ? 3 * style.line * scale : 5 * style.line * scale, alignment: .top)
                .layoutPriority(1)
            CachedRemoteImage(url: url, targetSize: CGSize(width: width, height: width), contentMode: .fit) {
                Ember.line
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Ember.line)
            .clipShape(.rect(cornerRadius: ZineNextTokens.Radius.tag * scale))
            .padding(.top, 10 * scale)
        } else {
            fill(text, style: style, muted: false, top: gap)
        }
    }

    /// Text that takes whatever height is left, showing only the whole lines that fit.
    private func fill(_ text: String, style: CardFont, muted: Bool, top: CGFloat) -> some View {
        Text(text)
            .card(style, scale)
            .foregroundStyle(muted ? Ember.muted : Ember.ink)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, top * scale)
            .clipped()
    }

    private var footer: some View {
        let left = NextCardFormat.left(item)
        let rest = NextCardFormat.rest(item, now: now)
        return (
            Text(left ?? "").foregroundStyle(Ember.accentText).fontWeight(.bold)
                + Text(left != nil && !rest.isEmpty ? " · " : "")
                + Text(rest)
        )
        .font(.system(size: ZineNextTokens.TypeScale.meta.size * scale))
        .foregroundStyle(Ember.muted)
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: footerHeight * scale, maxHeight: footerHeight * scale,
               alignment: .leading)
        .padding(.top, size == .row ? 20 * scale : 0)
    }
}

/// The picture area of a video, podcast or article. A podcast cover is never cropped: it sits
/// whole on a blurred copy of itself. Without a picture a tile shows the creator's initial.
private struct NextCardStage: View {
    let item: NextCardItem
    let scale: CGFloat
    let radius: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Ember.line
                if let url = item.pictureURL {
                    if item.kind == .podcast {
                        CachedRemoteImage(url: url, targetSize: size) { Color.clear }
                            .frame(width: size.width * 1.4, height: size.height * 1.4)
                            .blur(radius: 18 * scale)
                            .brightness(-0.3)
                        CachedRemoteImage(url: url, targetSize: CGSize(width: size.height, height: size.height)) {
                            Color.clear
                        }
                        .frame(width: size.height, height: size.height)
                    } else {
                        CachedRemoteImage(url: url, targetSize: size) { Color.clear }
                            .frame(width: size.width, height: size.height)
                    }
                } else {
                    Text(item.creator.name.prefix(1).uppercased())
                        .font(.system(size: 34 * scale, weight: .bold))
                        .foregroundStyle(Ember.muted)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .clipShape(.rect(cornerRadius: radius * scale))
        .accessibilityHidden(true)
    }
}

struct NextCreatorLine: View {
    let creator: NextCardItem.Creator
    let avatar: CGFloat
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 8 * scale) {
            ZStack {
                Ember.raised
                Text(creator.name.prefix(1).uppercased())
                    .font(.system(size: avatar * 0.42 * scale, weight: .bold))
                    .foregroundStyle(Ember.onRaised)
                if let url = creator.avatarURL {
                    CachedRemoteImage(url: url, targetSize: CGSize(width: avatar * scale, height: avatar * scale)) {
                        Color.clear
                    }
                }
            }
            .frame(width: avatar * scale, height: avatar * scale)
            .clipShape(.circle)
            Text(creator.name)
                .font(.system(size: 13 * scale, weight: .medium))
                .foregroundStyle(Ember.ink)
                .lineLimit(1)
                .layoutPriority(1)
            if let handle = creator.handle {
                Text(handle)
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(Ember.muted)
                    .lineLimit(1)
            }
        }
        .frame(height: max(avatar, 18) * scale, alignment: .leading)
    }
}

/// The whole card is the zoom source, as on the older Home cards.
private struct NextCardZoomSource: ViewModifier {
    let id: NextCardSourceID
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

/// Cards have no box; a press dims the whole card a little.
private struct NextCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}
