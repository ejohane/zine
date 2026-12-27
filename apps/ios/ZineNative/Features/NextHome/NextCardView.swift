import Nuke
import SwiftUI
import UIKit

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
    /// A cell of a `grid` section: a small thumbnail beside a two-line title and one line of
    /// creator and length (Erik, 17 Dec 2026: "something a lot tighter").
    case compact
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
    /// A tile's height in designed units: its rail's (`NextTileDesign.railHeight`).
    var tileHeight: CGFloat = NextCardDesign.tileHeight
    /// A large card without a picture is only as tall as its text, for a card that stands alone
    /// (Pick for me); in a Home block it keeps the block's height.
    var hugsText = false
    /// A stage wider than a thumbnail shows it whole over a blur of itself, rather than cropped
    /// (Pick for me on the opened Duo).
    var showsWholePicture = false
    /// Fades under a finger. Not for a card that is swiped away: it would fade as each swipe starts.
    var dimsWhenPressed = true
    let open: (NextCardItem, NextCardSourceID) -> Void

    /// Unique per card on screen: the same item can be both in a block and on the inbox rail, and on
    /// more than one filter page.
    var sourceID: NextCardSourceID {
        let placement: NextCardPlacement = switch size {
        case .large: .hero
        case .row: .row
        case .tile: .inbox
        case .compact: .grid
        }
        return NextCardSourceID(placement: placement, itemID: item.id, page: page)
    }

    @Environment(\.nextOpenOrigin) private var origin

    var body: some View {
        Button {
            ActionRowHaptics.play()
            var source = sourceID
            source.origin = origin.isEmpty ? nil : origin
            open(item, source)
        } label: {
            content
                .frame(width: width, height: isHugging ? nil : height, alignment: .topLeading)
                .contentShape(.rect)
        }
        .buttonStyle(NextCardButtonStyle(dims: dimsWhenPressed))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Opens the original")
        .overlay(alignment: waitingAlignment) {
            if item.isWaiting { waitingSave }
        }
        .modifier(NextCardZoomSource(id: sourceID, namespace: transition))
        // Pictures further down the page start decoding as this card comes into view.
        .onAppear { [sourceID] in AppImagePrefetchQueue.shared.shown(page: "\(sourceID.page)", key: sourceID) }
    }

    /// A waiting card's save button: over a grid cell's thumbnail, else at the footer's end.
    private var waitingAlignment: Alignment { size == .compact ? .leading : .bottomTrailing }

    @ViewBuilder private var waitingSave: some View {
        if size == .compact {
            let thumb = NextCardPictures.compactThumb(scale: scale)
            NextWaitingSaveButton(itemID: item.id, diameter: 22)
                .offset(x: thumb.width - 37, y: -thumb.height / 2 + 15)
        } else {
            NextWaitingSaveButton(itemID: item.id, diameter: 26)
                .offset(x: 9, y: 9)
        }
    }

    var height: CGFloat {
        switch size {
        case let .large(stage):
            hasStage ? stage + NextCardDesign.largeText * scale : NextCardDesign.large * scale
        case .row: NextCardDesign.row * scale
        case .tile: tileHeight * scale
        case .compact: NextCardDesign.compact * scale
        }
    }

    private var isHugging: Bool { hugsText && !item.hasPicture }
    private var isPost: Bool { item.kind == .post }
    private var hasStage: Bool {
        switch size {
        case .large: !isPost && item.hasPicture
        case .tile: !isPost
        case .row, .compact: false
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
        case .tile: CardFont(size: NextTileDesign.titleSize, line: NextTileDesign.titleLine, weight: .bold)
        case .compact: CardFont(size: 13.5, line: 16.5, weight: .semibold)
        }
    }

    private var titleLines: Int {
        switch size {
        case .large: isPost ? 2 : (item.hasPicture ? 3 : 4)
        case .row: isPost ? 1 : 2
        case .tile: isPost ? 2 : NextTileDesign.titleLines
        case .compact: 2
        }
    }

    private var summaryFont: CardFont {
        switch size {
        case .large, .row, .compact: CardFont(size: 13, line: 18, weight: .regular)
        case .tile: CardFont(size: NextTileDesign.summarySize, line: NextTileDesign.summaryLine, weight: .regular)
        }
    }

    private var wordsFont: CardFont {
        switch size {
        case .large where isPost: CardFont(size: 15, line: 21, weight: .medium)
        case .large where !item.hasPicture: CardFont(size: 16, line: 23, weight: .regular)
        case .large, .row, .compact: CardFont(size: 14, line: 18, weight: .medium)
        case .tile: CardFont(size: 13, line: 18, weight: .medium)
        }
    }

    private var footerHeight: CGFloat { size == .tile ? NextTileDesign.footer : 26 }
    private var gap: CGFloat { size == .tile ? NextTileDesign.stageGap : 12 }

    // MARK: Layout

    @ViewBuilder private var content: some View {
        switch size {
        case .row: rowContent
        case let .large(stage): stacked(stage: stage)
        case .tile where isPost: stacked(stage: 0)
        case .tile: tileContent
        case .compact: compactContent
        }
    }

    /// A grid cell: a 16:9 thumbnail (the creator's initial when there is no picture), then the
    /// title over one muted line of creator and length, all centred on the thumbnail.
    private var compactContent: some View {
        let thumb = NextCardPictures.compactThumb(scale: scale)
        let left = NextCardFormat.state(item) ?? NextCardFormat.left(item)
        let meta = [item.creator.name, left ?? NextCardFormat.length(item)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(alignment: .center, spacing: 10 * scale) {
            NextCardStage(item: item, scale: scale, radius: 7, size: thumb)
                .frame(width: thumb.width, height: thumb.height)
            VStack(alignment: .leading, spacing: 3 * scale) {
                Text(item.title ?? item.body ?? "")
                    .card(titleFont, scale, tracking: -0.01)
                    .foregroundStyle(Ember.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(meta)
                    .font(.system(size: 11.5 * scale, weight: .medium))
                    .foregroundStyle(left != nil ? Ember.accentText : Ember.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }

    /// A rail tile: the creator sits right under the title however many lines it takes, then the
    /// description, then the footer at the tile's foot (Erik, 10 Dec 2026: no gap between a short
    /// title and the creator). The room a short title leaves goes to the description, which shows
    /// more lines; with no description it stays empty above the footer. All tiles stay one height
    /// with their footers level.
    private var tileContent: some View {
        let stage = width * 9 / 16
        let titleLines = NextTileTitleMeasure.titleLines(of: item.title ?? "", width: width, scale: scale)
        let summaryLines = NextTileDesign.summaryLines(afterTitleLines: titleLines)
        return VStack(alignment: .leading, spacing: 0) {
            NextCardStage(item: item, scale: scale, radius: 12, size: CGSize(width: width, height: stage))
                .frame(width: width, height: stage)
                .padding(.bottom, NextTileDesign.stageGap * scale)
            Text(item.title ?? "")
                .card(titleFont, scale, tracking: -0.03)
                .foregroundStyle(Ember.ink)
                .lineLimit(NextTileDesign.titleLines)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: NextTileDesign.title * scale, alignment: .topLeading)
                // Asked for no height, the capped frame hugs the title's own lines; otherwise the
                // VStack would stretch it to the whole three-line room and gap the creator line.
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, NextTileDesign.titleGap * scale)
            NextCreatorLine(creator: item.creator, avatar: NextCardPictures.avatar(size), scale: scale)
                .frame(height: NextTileDesign.creator * scale)
            if let description = item.description, !description.isEmpty {
                Text(description)
                    .card(summaryFont, scale)
                    .foregroundStyle(Ember.muted)
                    .lineLimit(summaryLines)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.top, NextTileDesign.summaryTop * scale)
            }
            Spacer(minLength: 0)
            footer
        }
    }

    /// Large and tile: picture, title, creator, content, footer.
    private func stacked(stage: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasStage {
                NextCardStage(
                    item: item, scale: scale, radius: size == .tile ? 12 : 14,
                    size: CGSize(width: width, height: stage), showsWholePicture: showsWholePicture)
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
                // Nothing to say under the title: the time and saved-ago sit right under the
                // creator rather than at the card's foot (Erik, 8 Dec 2026).
                footer
                    .padding(.top, 8 * scale)
                Spacer(minLength: 0)
            }
            if isPost || (ownWords ?? item.description) != nil {
                footer
            }
        }
    }

    /// An article without a picture shows its own text at full strength.
    private var ownWords: String? {
        guard !isPost, !item.hasPicture, case .large = size else { return nil }
        return item.body
    }

    /// A compact row: picture beside text, the footer across the whole width under both.
    private var rowContent: some View {
        let rowHeight = NextCardPictures.rowHeight(scale: scale)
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
            let thumb = NextCardPictures.rowThumb(item, height: height)
            CachedRemoteImage(url: url, targetSize: thumb) {
                Ember.line
            }
            .frame(width: thumb.width, height: thumb.height)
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
        NextCreatorLine(creator: item.creator, avatar: NextCardPictures.avatar(size), scale: scale)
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
            CachedRemoteImage(url: url, targetSize: NextCardPictures.postPicture(width: width), contentMode: .fit) {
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

    /// Text that takes whatever height is left, showing only the whole lines that fit. In a hugging
    /// card it takes its own height, up to about what a full-height card has room for.
    private func fill(_ text: String, style: CardFont, muted: Bool, top: CGFloat) -> some View {
        Text(text)
            .card(style, scale)
            .foregroundStyle(muted ? Ember.muted : Ember.ink)
            .multilineTextAlignment(.leading)
            .lineLimit(isHugging ? Int((NextCardDesign.large - 110) / style.line) : nil)
            .frame(maxWidth: .infinity, maxHeight: isHugging ? nil : .infinity, alignment: .topLeading)
            .padding(.top, top * scale)
            .clipped()
    }

    private var footer: some View {
        let left = NextCardFormat.state(item) ?? NextCardFormat.left(item)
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
    /// The stage's size in points; the pictures are decoded for it (`NextCardPictures.stage`).
    let size: CGSize
    var showsWholePicture = false

    /// The whole 16:9 thumbnail's size in a stage clearly wider than it; nil where it fills the stage.
    private var whole: CGSize? {
        let width = size.height * 16 / 9
        return showsWholePicture && size.width > width * 1.05 ? CGSize(width: width, height: size.height) : nil
    }

    var body: some View {
        ZStack {
            Ember.line
            if let url = item.pictureURL {
                if item.kind == .podcast {
                    // One decode for both: the blurred backdrop is the cover, enlarged.
                    let cover = NextCardPictures.podcastCover(stage: size)
                    CachedRemoteImage(url: url, targetSize: cover) { Color.clear }
                        .frame(width: size.width * 1.4, height: size.height * 1.4)
                        .blur(radius: 18 * scale)
                        .brightness(-0.3)
                    CachedRemoteImage(url: url, targetSize: cover) {
                        Color.clear
                    }
                    .frame(width: cover.width, height: cover.height)
                } else if let whole {
                    CachedRemoteImage(url: url, targetSize: whole) { Color.clear }
                        .frame(width: size.width * 1.2, height: size.height * 1.2)
                        .blur(radius: 18 * scale)
                        .brightness(-0.3)
                    CachedRemoteImage(url: url, targetSize: whole) { Color.clear }
                        .frame(width: whole.width, height: whole.height)
                        .clipped()
                } else {
                    CachedRemoteImage(url: url, targetSize: size) { Color.clear }
                        .frame(width: size.width, height: size.height)
                }
            } else {
                Text(item.creator.name.prefix(1).uppercased())
                    .font(.system(size: min(34 * scale, size.height * 0.45), weight: .bold))
                    .foregroundStyle(Ember.muted)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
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
struct NextCardZoomSource: ViewModifier {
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
    var dims = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(dims && configuration.isPressed ? 0.6 : 1)
    }
}

/// The pictures a card draws and the sizes it draws them at, in points. The card's views and
/// Home's prefetch (`NextHomePicturePrefetch`) both read them, so a prefetched picture is the
/// one the card asks for.
enum NextCardPictures {
    static func rowHeight(scale: CGFloat) -> CGFloat { (84 - 26) * scale }

    /// A grid cell's thumbnail: 16:9, 40 designed units high.
    static func compactThumb(scale: CGFloat) -> CGSize {
        CGSize(width: 40 * 16 / 9 * scale, height: 40 * scale)
    }

    /// A list row's thumbnail: 16:9 for a video, square otherwise.
    static func rowThumb(_ item: NextCardItem, height: CGFloat) -> CGSize {
        CGSize(width: item.kind == .video ? height * 16 / 9 : height, height: height)
    }

    /// A podcast's cover on its stage: a square as tall as the stage.
    static func podcastCover(stage: CGSize) -> CGSize {
        CGSize(width: stage.height, height: stage.height)
    }

    /// A post's own picture, fitted whole in a square as wide as the card.
    static func postPicture(width: CGFloat) -> CGSize { CGSize(width: width, height: width) }

    /// The creator's picture, in designed units.
    static func avatar(_ size: NextCardSize) -> CGFloat { size == .tile ? 24 : 18 }

    /// The picture area of a large card or tile, or nil when the card has none.
    static func stage(_ item: NextCardItem, size: NextCardSize, width: CGFloat) -> CGSize? {
        switch size {
        case let .large(stage): item.kind != .post && item.hasPicture ? CGSize(width: width, height: stage) : nil
        case .tile: item.kind != .post ? CGSize(width: width, height: width * 9 / 16) : nil
        case .row, .compact: nil
        }
    }

    /// Every request a card makes for its pictures, at `displayScale`.
    @MainActor static func requests(
        _ item: NextCardItem, size: NextCardSize, scale: CGFloat, width: CGFloat, displayScale: CGFloat
    ) -> [ImageRequest] {
        var wanted: [(URL, CGSize, AppImageSizing.Fit)] = []
        if let url = item.pictureURL {
            if let stage = stage(item, size: size, width: width) {
                wanted.append((url, item.kind == .podcast ? podcastCover(stage: stage) : stage, .fill))
            } else if size == .row {
                wanted.append((url, rowThumb(item, height: rowHeight(scale: scale)), .fill))
            } else if size == .compact {
                wanted.append((url, compactThumb(scale: scale), .fill))
            } else if item.kind == .post {
                wanted.append((url, postPicture(width: width), .fit))
            }
        }
        if size != .compact, let avatar = item.creator.avatarURL {
            let side = Self.avatar(size) * scale
            wanted.append((avatar, CGSize(width: side, height: side), .fill))
        }
        return wanted.compactMap { url, points, fit in
            AppImagePipeline.request(for: url, points: points, fit: fit, scale: displayScale, priority: .low)
        }
    }
}

/// A tile title's wrapped line count, measured with UIKit (kept out of `NextTileDesign`, which the
/// headless macOS core tests compile).
enum NextTileTitleMeasure {
    /// How many lines (1 to `titleLines`) a tile's title wraps to at this width and scale, measured
    /// with the font the tile draws it in.
    static func titleLines(of title: String, width: CGFloat, scale: CGFloat) -> Int {
        guard !title.isEmpty, width > 0 else { return 1 }
        let size = NextTileDesign.titleSize * scale
        let font = UIFont.systemFont(ofSize: size, weight: .bold)
        let spacing = max(0, NextTileDesign.titleLine - NextTileDesign.titleSize * 1.2) * scale
        let style = NSMutableParagraphStyle()
        style.lineSpacing = spacing
        let box = (title as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .kern: -0.03 * size, .paragraphStyle: style], context: nil)
        let lines = Int(((box.height + spacing) / (font.lineHeight + spacing)).rounded())
        return min(max(lines, 1), NextTileDesign.titleLines)
    }
}
