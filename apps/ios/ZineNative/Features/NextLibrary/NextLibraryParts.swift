import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

// The Library page's pieces: shelf rows, item rows with type-shaped thumbnails, the row menu,
// creator avatars, collection mosaics, Continue cards and tag chips. Neutral colours throughout
// (Home's canvas); rules and thumbnails reuse the bookmark page's with its neutral palette.

enum NextLibraryStyle {
    static let palette = NextBookmarkPalette(mode: .neutral)
    /// Section titles: semibold and smaller than the page title.
    static let sectionTitle = Font.system(size: 22, weight: .semibold)
    static let pageTitle = Font.system(size: 34, weight: .bold)
}

// MARK: Headers

/// A section's title with an optional trailing control ("See all 96 >", the sort menu).
struct NextLibrarySectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(NextLibraryStyle.sectionTitle)
                .foregroundStyle(Ember.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            trailing()
        }
    }
}

extension NextLibrarySectionHeader where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// "See all 96 >", muted.
struct NextLibrarySeeAllLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 16))
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
        }
        .foregroundStyle(Ember.muted)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

// MARK: Shelves

/// A shelf: accent glyph, title, count and chevron, on a faint rule that starts at the title.
struct NextLibraryShelfRow: View {
    let shelf: NextLibraryShelf
    let count: String?
    var showsRule = true

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: shelf.symbol)
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(Ember.accent)
                .frame(width: 30, alignment: .center)
                .padding(.trailing, 16)
            HStack(spacing: 10) {
                Text(shelf.title)
                    .font(.system(size: 18))
                    .foregroundStyle(Ember.ink)
                Spacer(minLength: 8)
                if let count {
                    Text(count)
                        .font(.system(size: 17))
                        .monospacedDigit()
                        .foregroundStyle(Ember.muted)
                        .contentTransition(.numericText())
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Ember.muted)
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if showsRule { NextBookmarkRule(palette: NextLibraryStyle.palette) }
            }
        }
        .frame(height: 54)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(count.map { "\(shelf.title), \($0)" } ?? shelf.title)
    }
}

// MARK: Item rows

/// A thin progress bar laid over a picture's foot.
struct NextLibraryProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.35))
                Capsule().fill(.white).frame(width: max(4, proxy.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: ZineNextTokens.Size.progress)
        .shadow(color: .black.opacity(0.25), radius: 2)
        .accessibilityHidden(true)
    }
}

/// A row's picture, shaped by type in a 16:9 slot: video and articles fill it, show art is a
/// square in its middle, a post is a soft tile with its author's small round avatar.
struct NextLibraryThumbnail: View {
    let row: NextLibraryRow
    let slot: CGSize

    var body: some View {
        let palette = NextLibraryStyle.palette
        ZStack {
            switch row.shape {
            case .wide:
                NextBookmarkThumbnail(url: NextBookmarkView.https(row.picture), size: slot, palette: palette)
                    .overlay(alignment: .bottom) { progress(width: slot.width) }
            case .square:
                NextBookmarkThumbnail(
                    url: NextBookmarkView.https(row.picture), size: CGSize(width: slot.height, height: slot.height),
                    palette: palette)
                    .overlay(alignment: .bottom) { progress(width: slot.height) }
            case .avatarTile:
                RoundedRectangle(cornerRadius: 8)
                    .fill(Ember.bubble)
                    .frame(width: slot.width, height: slot.height)
                    .overlay {
                        NextLibraryCreatorAvatar(
                            name: row.item.creatorName ?? row.title, imageURL: row.picture, round: true,
                            size: (slot.height * 0.46).rounded())
                    }
                    .overlay(alignment: .bottom) { progress(width: slot.width) }
            }
        }
        .frame(width: slot.width, height: slot.height)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func progress(width: CGFloat) -> some View {
        if let fraction = row.progress {
            NextLibraryProgressBar(fraction: fraction)
                .padding(.horizontal, 8)
                .padding(.bottom, 7)
                .frame(width: width)
        }
    }
}

/// A Library row: the picture, a title, the creator and a meta line, and a quiet "•••", on a rule
/// that starts where the words do. Opens the bookmark page.
struct NextLibraryItemRow: View {
    let row: NextLibraryRow
    let metrics: NextLibraryMetrics
    let client: NextAPIClient
    let cache: NextItemCache?
    var showsRule = true

    var body: some View {
        let slot = metrics.thumbnail(.wide)
        HStack(alignment: .center, spacing: 0) {
            NavigationLink {
                NextBookmarkView(itemID: row.id, item: row.item, client: client, cache: cache)
                    .zineTabStackPage()
            } label: {
                HStack(alignment: .center, spacing: 16) {
                    NextLibraryThumbnail(row: row, slot: slot)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.title)
                            .font(.system(size: 17))
                            .foregroundStyle(Ember.ink)
                            .lineLimit(row.shape == .avatarTile ? 3 : 2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 1)
                        if let creator = row.creator {
                            Text(creator)
                                .font(.system(size: 15))
                                .foregroundStyle(Ember.muted)
                                .lineLimit(1)
                        }
                        if !row.meta.isEmpty {
                            Text(row.meta)
                                .font(.system(size: 15))
                                .foregroundStyle(Ember.muted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: slot.height, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.nextBookmark)
            NextLibraryRowMenu(item: row.item, client: client, cache: cache)
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            if showsRule {
                NextBookmarkRule(palette: NextLibraryStyle.palette).padding(.leading, slot.width + 16)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// A day heading inside "Recently saved".
struct NextLibraryGroupTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Ember.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Grey rows of about a real row's size, while the first read is on its way.
struct NextLibraryPlaceholderRows: View {
    let metrics: NextLibraryMetrics
    var count = 4

    var body: some View {
        let slot = metrics.thumbnail(.wide)
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { _ in
                HStack(spacing: 16) {
                    RoundedRectangle(cornerRadius: 8).fill(Ember.bubble).frame(width: slot.width, height: slot.height)
                    VStack(alignment: .leading, spacing: 8) {
                        Capsule().fill(Ember.bubble).frame(height: 12)
                        Capsule().fill(Ember.bubble).frame(width: 120, height: 10)
                    }
                }
                .padding(.vertical, 14)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: The row menu

/// A row's "•••": open the original, then what fits the item (save from the inbox, finish an open
/// save, take it out of the archive or put it there), then share. Each change lands on the server,
/// then is announced (`NextItemChange`) so every list showing it reads again.
struct NextLibraryRowMenu: View {
    let item: NextItem
    let client: NextAPIClient
    let cache: NextItemCache?

    @Environment(\.openURL) private var openURL
    @Environment(\.recordNextOpen) private var recordOpen

    var body: some View {
        let url = URL(string: item.content.url)
        Menu {
            if let url {
                Button {
                    ActionRowHaptics.play()
                    recordOpen(item)
                    openURL(url)
                } label: {
                    Label(
                        NextBookmarkText.actionLabel(platform: item.content.platform ?? "", url: item.content.url),
                        systemImage: "arrow.up.right")
                }
            }
            if item.status != "saved" {
                action("Save", "bookmark", openSave: item.progress.completedAt == nil) { try await client.setStatusSaved(itemID: item.id) }
            } else {
                if item.progress.completedAt == nil {
                    action("Mark as finished", "checkmark", openSave: false) { try await client.setCompleted(itemID: item.id, true) }
                } else {
                    action("Mark as unfinished", "arrow.uturn.backward", openSave: !item.archived) {
                        try await client.setCompleted(itemID: item.id, false)
                    }
                }
                if item.archived {
                    action("Unarchive", "tray.and.arrow.up", openSave: item.progress.completedAt == nil) { try await client.setArchived(itemID: item.id, false) }
                } else {
                    action("Archive", "archivebox", openSave: false) { try await client.setArchived(itemID: item.id, true) }
                }
            }
            if let url {
                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Ember.muted)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(ActionRowHapticButtonStyle())
        .accessibilityLabel("More for \(item.content.title ?? "this item")")
    }

    /// `openSave`: whether the item is an open save once the change lands.
    private func action(
        _ title: String, _ symbol: String, openSave: Bool, _ work: @escaping @Sendable () async throws -> Void
    ) -> some View {
        let change = NextItemChange(id: item.id, isOpenSave: openSave, isWaitingInInbox: false)
        return Button {
            ActionRowHaptics.play()
            Task { await NextLibraryActions.run(change, cache: cache, work) }
        } label: {
            Label(title, systemImage: symbol)
        }
    }
}

@MainActor
enum NextLibraryActions {
    /// Runs a change to an item, then forgets the cached copy and announces what it is now, so
    /// every list showing it reads again. A success tap when it lands; a warning on failure (the
    /// item stays as it was).
    static func run(_ change: NextItemChange, cache: NextItemCache?, _ work: @Sendable () async throws -> Void) async {
        let feedback = UINotificationFeedbackGenerator()
        do {
            try await work()
            feedback.notificationOccurred(.success)
            cache?.invalidate(change.id)
            change.post()
        } catch {
            feedback.notificationOccurred(.warning)
        }
    }
}

// MARK: Creators

/// A creator's picture: round for channels and accounts, a rounded square for shows and
/// publications, a letter on the creator's own colour when there is no picture.
struct NextLibraryCreatorAvatar: View {
    let name: String
    let imageURL: String?
    let round: Bool
    let size: CGFloat

    var body: some View {
        let shape = AnyShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: size * 0.16)))
        Group {
            if let url = NextBookmarkView.https(imageURL) {
                CachedRemoteImage(url: url, targetSize: CGSize(width: size, height: size)) { monogram }
            } else {
                monogram
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.stroke(Ember.line, lineWidth: 0.5) }
        .accessibilityHidden(true)
    }

    private var monogram: some View {
        ZStack {
            NextBookmarkPalette.color(NextLibraryText.monogramColor(for: name))
            Text(NextLibraryText.monogram(name))
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(.white)
        }
    }
}

/// A creator in the rail or the grid: picture, name, "38 saved". Opens their page.
struct NextLibraryCreatorCell: View {
    let record: NextCreatorRecord
    let size: CGFloat
    let client: NextAPIClient

    var body: some View {
        NextCreatorLink(name: record.name, seed: record, imageURL: record.imageUrl, client: client) {
            VStack(spacing: 8) {
                NextLibraryCreatorAvatar(
                    name: record.name, imageURL: record.imageUrl,
                    round: NextLibraryCreatorText.isRound(kind: record.kind, platform: record.platform), size: size)
                VStack(spacing: 2) {
                    Text(record.name)
                        .font(.system(size: 15))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(1)
                    Text(NextLibraryCreatorText.saved(record))
                        .font(.system(size: 14))
                        .foregroundStyle(Ember.muted)
                        .lineLimit(1)
                }
            }
            .frame(width: size + 16)
            .contentShape(.rect)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Collections

/// A collection's 2x2 mosaic of its first members' pictures, rounded as one.
struct NextLibraryMosaic: View {
    let tile: NextLibraryCollectionTile
    let side: CGFloat

    var body: some View {
        let gap: CGFloat = 2
        let cell = max(0, (side - gap) / 2)
        let pictures = tile.pictures
        VStack(spacing: gap) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { column in
                        let index = row * 2 + column
                        let picture = pictures.indices.contains(index) ? pictures[index] : nil
                        Group {
                            if let url = NextBookmarkView.https(picture) {
                                CachedRemoteImage(url: url, targetSize: CGSize(width: cell, height: cell)) { Ember.bubble }
                            } else {
                                Ember.bubble
                            }
                        }
                        .frame(width: cell, height: cell)
                        .clipped()
                    }
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: ZineNextTokens.Radius.media))
        .accessibilityHidden(true)
    }
}

/// A collection tile: the mosaic, its name and "12 items". Opens its items.
struct NextLibraryCollectionCell: View {
    let tile: NextLibraryCollectionTile
    let side: CGFloat
    let filter: NextContentFilter
    let client: NextAPIClient
    let cache: NextItemCache?

    var body: some View {
        NavigationLink {
            NextLibraryListView(
                title: tile.name, source: .collection(tile.collection.id), filter: filter, client: client, cache: cache)
                .zineTabStackPage()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                NextLibraryMosaic(tile: tile, side: side)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tile.name)
                        .font(.system(size: 16))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(1)
                    Text(tile.countLabel)
                        .font(.system(size: 14))
                        .foregroundStyle(Ember.muted)
                }
            }
            .frame(width: side, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Continue

/// A started item to pick up: its picture with the progress bar, title and creator.
struct NextLibraryContinueCard: View {
    let item: NextItem
    let width: CGFloat
    let client: NextAPIClient
    let cache: NextItemCache?

    var body: some View {
        let row = NextLibraryRow(item: item)
        let height = (width * 9 / 16).rounded()
        NavigationLink {
            NextBookmarkView(itemID: item.id, item: item, client: client, cache: cache)
                .zineTabStackPage()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Group {
                    if let url = NextBookmarkView.https(row.picture), row.shape != .avatarTile {
                        CachedRemoteImage(url: url, targetSize: CGSize(width: width, height: height)) { Ember.bubble }
                    } else {
                        ZStack {
                            Ember.bubble
                            NextLibraryCreatorAvatar(
                                name: item.creatorName ?? row.title, imageURL: row.picture, round: true, size: 40)
                        }
                    }
                }
                .frame(width: width, height: height)
                .clipShape(.rect(cornerRadius: 10))
                .overlay(alignment: .bottom) {
                    if let fraction = row.progress {
                        NextLibraryProgressBar(fraction: fraction).padding(.horizontal, 10).padding(.bottom, 9)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title)
                        .font(.system(size: 16))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let creator = row.creator {
                        Text(creator)
                            .font(.system(size: 14))
                            .foregroundStyle(Ember.muted)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: width, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Tags

/// A tag chip; the "All 31" chip is outlined.
struct NextLibraryChip: View {
    let text: String
    var outlined = false

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Ember.ink)
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background {
                if outlined {
                    Capsule().strokeBorder(Ember.outline, lineWidth: 1)
                } else {
                    Capsule().fill(Ember.bubble)
                }
            }
            .contentShape(.capsule)
    }
}
