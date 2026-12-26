import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// The Inbox tab on the new API, redesigned as one chronological list (Erik, 7 Dec 2026): a
/// heading per day, newest first, and rows after the bookmark page's "More from" rows. One column
/// on every screen held upright (Erik: no two columns); a wide screen on its side shows the list
/// with the chosen item's bookmark page beside it. Swipe right to save, left to archive, with
/// separate rounded squares as in iOS 26 rather than a colour across the row.
struct NextInboxView<Detail: View>: View {
    let client: NextAPIClient
    let tabReselection: Int
    let onContentChanged: () -> Void
    /// The bookmark page beside the list on a wide screen held sideways, in its own stack.
    @ViewBuilder let detail: (NextItem) -> Detail

    @State private var store: NextInboxStore
    @State private var openSwipeID: String?
    @State private var selectedID: String?
    @State private var isAtTop = true
    @State private var showsSources = false

    init(
        client: NextAPIClient, tabReselection: Int, onContentChanged: @escaping () -> Void,
        @ViewBuilder detail: @escaping (NextItem) -> Detail
    ) {
        self.client = client
        self.tabReselection = tabReselection
        self.onContentChanged = onContentChanged
        self.detail = detail
        _store = State(initialValue: NextInboxStore(client: client))
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            if Self.isSplit(size) {
                HStack(spacing: 0) {
                    list(width: 440, scale: 1, split: true)
                        .frame(width: 456)
                    selectedDetail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                list(width: size.width, scale: size.width >= 700 ? 1.2 : 1, split: false)
            }
        }
        .background(Ember.canvas.ignoresSafeArea())
        .nextScreen("inbox")
        .task { if !store.hasLoaded { await store.reload() } }
        .sheet(isPresented: $showsSources, onDismiss: { Task { await store.reload() } }) {
            NextSourcesSheet(client: client)
        }
        .alert("Couldn’t update inbox", isPresented: actionErrorBinding) {
            Button("OK", role: .cancel) { store.actionErrorMessage = nil }
        } message: {
            Text(store.actionErrorMessage ?? "Please try again.")
        }
    }

    /// Wide and on its side (an opened Duo or an iPad held sideways): list and page side by side.
    static func isSplit(_ size: CGSize) -> Bool { size.width >= 960 && size.width > size.height }

    // MARK: List

    private func list(width: CGFloat, scale: CGFloat, split: Bool) -> some View {
        // Full width, inside Home's page margins (Erik, 8 Dec 2026).
        let margin: CGFloat = width > 900 ? 48 : width > 520 ? 24 : 20
        let column = split ? width : max(0, width - 2 * margin)
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    header(scale: scale)
                        .id(NextInboxScrollAnchor.top)
                        .padding(.bottom, 4)
                    content(scale: scale, split: split)
                }
                .frame(width: column)
                .frame(maxWidth: .infinity)
                .padding(.leading, split ? 16 : 0)
            }
            .scrollContentBackground(.hidden)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top < 8
            } action: { _, atTop in
                isAtTop = atTop
            }
            .refreshable { await store.reload() }
            .onChange(of: tabReselection) {
                // A second tap on the tab returns to the top.
                if !isAtTop { withAnimation { reader.scrollTo(NextInboxScrollAnchor.top, anchor: .top) } }
            }
            .onScrollPhaseChange { _, phase in
                // Scrolling puts an open row's actions away.
                if phase == .interacting, openSwipeID != nil { closeSwipe() }
            }
        }
    }

    private func header(scale: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10 * scale) {
            Text("Inbox")
                .font(.system(size: 32 * scale, weight: .bold))
                .tracking(-1.28 * scale)
                .foregroundStyle(Ember.ink)
                .accessibilityAddTraits(.isHeader)
            if let count = store.countLabel {
                Text(count)
                    .font(.system(size: 17 * scale, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(Ember.accentText)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 12)
    }

    @ViewBuilder
    private func content(scale: CGFloat, split: Bool) -> some View {
        if store.items.isEmpty {
            Group {
                if !store.hasLoaded || store.isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else if let error = store.errorMessage {
                    ContentUnavailableView {
                        Label("Inbox unavailable", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try again") { Task { await store.reload() } }
                    }
                    .frame(minHeight: 320)
                } else {
                    ContentUnavailableView {
                        Label("All caught up", systemImage: "tray")
                    } description: {
                        Text("New videos, episodes, articles and posts from what you follow arrive here.")
                    } actions: {
                        Button("Follow podcasts and channels") { showsSources = true }
                            .buttonStyle(.bordered)
                            .tint(Ember.ink)
                            .accessibilityIdentifier("inbox-follow-sources")
                    }
                    .frame(minHeight: 320)
                }
            }
        } else {
            let positions = Dictionary(store.items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            ForEach(store.days) { day in
                Section {
                    ForEach(Array(day.items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Rectangle().fill(Ember.line).frame(height: 1)
                        }
                        row(item, scale: scale, split: split, position: positions[item.id])
                            .task { await store.loadMoreIfNeeded(after: item) }
                    }
                } header: {
                    NextInboxDayHeader(title: day.title, scale: scale)
                }
            }
            if store.isLoadingMore {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
            }
            Color.clear.frame(height: 24)
        }
    }

    private func row(_ item: NextItem, scale: CGFloat, split: Bool, position: Int?) -> some View {
        let origin = NextOpenContext(surface: "inbox", section: "Inbox", position: position)
        return NextInboxSwipeRow(
            id: item.id, url: URL(string: item.content.url), openID: $openSwipeID,
            onSave: { act { await store.save(item) } },
            onArchive: { act { await store.dismiss(item) } }
        ) {
            Group {
                if split {
                    Button {
                        ActionRowHaptics.play()
                        selectedID = item.id
                    } label: {
                        NextInboxRow(item: item, scale: scale, onSave: { act { await store.save(item) } })
                            .padding(.horizontal, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(selected?.id == item.id ? Ember.ink.opacity(0.07) : .clear))
                            .padding(.horizontal, -12)
                    }
                } else {
                    NavigationLink(value: NextBookmarkRoute(id: item.id, item: item, isPreview: true, origin: origin)) {
                        NextInboxRow(item: item, scale: scale, onSave: { act { await store.save(item) } })
                    }
                }
            }
            .buttonStyle(NextInboxRowButtonStyle())
        }
        .contextMenu {
            Button { act { await store.save(item) } } label: { Label("Save", systemImage: "bookmark") }
            Button { act { await store.dismiss(item) } } label: { Label("Archive", systemImage: "archivebox") }
            if item.reason?.followedName != nil {
                // A follow brought something that isn't them: it leaves, and that show stops.
                Button { act { await store.notAnAppearance(item) } } label: {
                    Label(NextFollowText.notAnAppearance, systemImage: "person.crop.circle.badge.xmark")
                }
            }
            if let url = URL(string: item.content.url) { ShareLink(item: url) }
        }
        .accessibilityAction(named: "Save") { act { await store.save(item) } }
        .accessibilityAction(named: "Archive") { act { await store.dismiss(item) } }
        .nextItemShown(item.id, origin: origin)
    }

    // MARK: Side by side

    /// The chosen item, else the first; the next one takes its place when it leaves the list.
    private var selected: NextItem? {
        store.items.first { $0.id == selectedID } ?? store.items.first
    }

    @ViewBuilder private var selectedDetail: some View {
        if let item = selected {
            detail(item).id(item.id)
        } else {
            Ember.canvas
        }
    }

    // MARK: Actions

    private func act(_ action: @escaping () async -> Void) {
        ActionRowHaptics.play()
        closeSwipe()
        Task {
            await action()
            onContentChanged()
        }
    }

    private func closeSwipe() {
        withAnimation(.snappy) { openSwipeID = nil }
    }

    private var actionErrorBinding: Binding<Bool> {
        Binding(get: { store.actionErrorMessage != nil }, set: { if !$0 { store.actionErrorMessage = nil } })
    }
}

/// The list's top, scrolled to when the tab is tapped again. (A generic view can't hold a static.)
private enum NextInboxScrollAnchor {
    static let top = "next-inbox-top"
}

/// A day's heading. It stays at the top while its day scrolls under it, as a frosted pill like
/// Home's filter tabs.
private struct NextInboxDayHeader: View {
    let title: String
    let scale: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 13 * scale, weight: .bold))
                .foregroundStyle(Ember.ink)
                .padding(.horizontal, 14 * scale)
                .frame(height: 32 * scale)
                .modifier(Pill(reduceTransparency: reduceTransparency))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.top, 14 * scale)
        .padding(.bottom, 4 * scale)
    }

    private struct Pill: ViewModifier {
        let reduceTransparency: Bool

        func body(content: Content) -> some View {
            if reduceTransparency {
                content.background(Ember.bubble, in: Capsule())
            } else if #available(iOS 26.0, *) {
                content.glassEffect(.regular.tint(Ember.canvas.opacity(0.5)), in: Capsule())
            } else {
                content
                    .background(.regularMaterial, in: Capsule())
                    .overlay { Capsule().stroke(Ember.outline.opacity(0.5), lineWidth: 0.5) }
            }
        }
    }
}

/// One inbox row: when it arrived, the title, the creator, the picture on the right, then the
/// length and a bookmark to save it.
struct NextInboxRow: View {
    let item: NextItem
    var scale: CGFloat = 1
    let onSave: () -> Void

    private var s: CGFloat { scale }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14 * s) {
                VStack(alignment: .leading, spacing: 0) {
                    if let time = NextInboxFeed.timeLabel(item) {
                        Text(time)
                            .font(.system(size: 13 * s, weight: .semibold))
                            .foregroundStyle(Ember.muted)
                            .padding(.bottom, 3 * s)
                    }
                    Text(NextInboxFeed.title(item))
                        .font(.system(size: 16 * s, weight: .bold))
                        .tracking(-0.32 * s)
                        .foregroundStyle(Ember.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let creator = item.creatorName {
                        HStack(spacing: 6 * s) {
                            CreatorAvatar(
                                imageUrl: item.content.creatorImageUrl.flatMap(URL.init(string:)),
                                creator: creator,
                                contentType: NextInbox.contentType(item.content.type) ?? .article,
                                size: 18 * s)
                            Text(creator)
                                .font(.system(size: 13 * s, weight: .medium))
                                .foregroundStyle(Ember.muted)
                                .lineLimit(1)
                        }
                        .padding(.top, 6 * s)
                    }
                    if let name = item.reason?.followedName {
                        NextFollowReasonLine(name: name, found: item.reason?.foundLine, scale: s)
                            .padding(.top, 6 * s)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                picture
                    .padding(.top, 4 * s)
            }
            HStack {
                if let length = NextInboxFeed.lengthLabel(item) {
                    HStack(spacing: 6 * s) {
                        Image(systemName: NextInboxFeed.isPlayable(item) ? "play.fill" : "book")
                            .font(.system(size: 10 * s, weight: .bold))
                        Text(length)
                            .font(.system(size: 13 * s, weight: .semibold))
                    }
                    .foregroundStyle(Ember.ink)
                    .padding(.horizontal, 11 * s)
                    .frame(height: 28 * s)
                    .background(Ember.bubble, in: Capsule())
                }
                Spacer(minLength: 0)
                Button(action: onSave) {
                    Image(systemName: "bookmark")
                        .font(.system(size: 17 * s, weight: .medium))
                        .foregroundStyle(Ember.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.trailing, -12)
                .accessibilityLabel("Save")
            }
            .frame(height: 30 * s)
            .padding(.top, 10 * s)
        }
        .padding(.vertical, 14 * s)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var picture: some View {
        let height = 64 * s
        let type = item.content.type
        let url = item.content.thumbnail.flatMap(URL.init(string:))
        let isPost = type == "post" || type == "thread"
        let width = !isPost && (type == "video" || type == "short_video") ? height * 16 / 9 : height
        if isPost || url == nil {
            ZStack {
                Ember.bubble
                if isPost, let creator = item.creatorName {
                    CreatorAvatar(
                        imageUrl: item.content.creatorImageUrl.flatMap(URL.init(string:)), creator: creator,
                        contentType: .post, size: height * 0.42)
                } else {
                    Image(systemName: (NextInbox.contentType(type) ?? .article).systemImage)
                        .font(.system(size: 16 * s))
                        .foregroundStyle(Ember.muted)
                }
            }
            .frame(width: height, height: height)
            .clipShape(.rect(cornerRadius: 10 * s))
        } else {
            CachedRemoteImage(url: url, targetSize: CGSize(width: width, height: height)) {
                Ember.bubble
            }
            .frame(width: width, height: height)
            .clipShape(.rect(cornerRadius: 10 * s))
        }
    }
}

private struct NextInboxRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

// MARK: Swipe

/// A row that swipes right to show an orange Save square and left to show More and Archive. A
/// long swipe either way does the action at once. The actions are separate rounded squares
/// beside the row, not a colour across it (Erik, after iOS 26).
struct NextInboxSwipeRow<Content: View>: View {
    let id: String
    let url: URL?
    @Binding var openID: String?
    let onSave: () -> Void
    let onArchive: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var offset: CGFloat = 0
    @State private var dragStart: CGFloat = 0
    @State private var width: CGFloat = 400
    @State private var pastCommit = false

    private static var square: CGFloat { 64 }
    private static var gap: CGFloat { 8 }
    private var leadingRest: CGFloat { Self.square + Self.gap * 2 }
    private var trailingRest: CGFloat { -(Self.square * 2 + Self.gap * 3) }
    private var commitDistance: CGFloat { width * 0.55 }

    var body: some View {
        content()
            .background(Ember.canvas)
            .overlay {
                // While its actions show, a tap on the row puts them away instead of opening it.
                if offset != 0 {
                    Color.clear.contentShape(.rect).onTapGesture { withAnimation(.snappy) { openID = nil; offset = 0 } }
                }
            }
            .offset(x: offset)
            .background(alignment: .leading) {
                if offset > 0 {
                    square("Save", system: "bookmark.fill", fill: Ember.accent, ink: Ember.onAccent, action: onSave)
                        .padding(.leading, Self.gap)
                        .opacity(min(1, offset / leadingRest))
                        .scaleEffect(min(1, 0.6 + 0.4 * offset / leadingRest))
                }
            }
            .background(alignment: .trailing) {
                if offset < 0 {
                    HStack(spacing: Self.gap) {
                        moreSquare
                        square("Archive", system: "archivebox", fill: Ember.outline, ink: .white, action: onArchive)
                    }
                    .padding(.trailing, Self.gap)
                    .opacity(min(1, -offset / -trailingRest))
                    .scaleEffect(min(1, 0.6 + 0.4 * offset / trailingRest), anchor: .trailing)
                }
            }
            .clipped()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .gesture(NextInboxHorizontalPan(onChanged: dragged, onEnded: ended))
            .onChange(of: openID) { _, open in
                if open != id, offset != 0 { withAnimation(.snappy) { offset = 0 } }
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: pastCommit) { _, new in new }
    }

    private func square(
        _ title: String, system: String, fill: Color, ink: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: system).font(.system(size: 19, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(ink)
            .frame(width: Self.square, height: Self.square)
            .background(fill, in: .rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var moreSquare: some View {
        Menu {
            if let url {
                ShareLink(item: url)
                Button { UIPasteboard.general.url = url } label: { Label("Copy Link", systemImage: "link") }
            }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: "ellipsis").font(.system(size: 19, weight: .semibold))
                Text("More").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Ember.ink)
            .frame(width: Self.square, height: Self.square)
            .background(Ember.bubble, in: .rect(cornerRadius: 18))
        }
        .accessibilityLabel("More")
    }

    private func dragged(_ translation: CGFloat) {
        if openID != id { openID = id; dragStart = 0 } else if translation == 0 { dragStart = offset }
        var next = dragStart + translation
        // A little give past the far edge.
        let limit = width * 0.9
        if abs(next) > limit { next = (next > 0 ? 1 : -1) * (limit + (abs(next) - limit) * 0.2) }
        offset = next
        pastCommit = abs(offset) > commitDistance
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat) {
        let projected = offset + velocity * 0.15
        if offset > commitDistance {
            withAnimation(.snappy) { offset = width }
            onSave()
        } else if offset < -commitDistance {
            withAnimation(.snappy) { offset = -width }
            onArchive()
        } else if projected > leadingRest * 0.6 {
            withAnimation(.snappy) { offset = leadingRest }
        } else if projected < trailingRest * 0.6 {
            withAnimation(.snappy) { offset = trailingRest }
        } else {
            withAnimation(.snappy) { offset = 0 }
            if openID == id { openID = nil }
        }
        dragStart = offset
        pastCommit = false
    }
}

/// A pan that only starts when the finger moves sideways, so the list still scrolls (and, in Pick
/// for me, the sheet still pulls down).
struct NextInboxHorizontalPan: UIGestureRecognizerRepresentable {
    let onChanged: (CGFloat) -> Void
    let onEnded: (CGFloat, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let x = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began: onChanged(0)
        case .changed: onChanged(x)
        case .ended, .cancelled, .failed: onEnded(x, recognizer.velocity(in: recognizer.view).x)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.4
        }
    }
}
