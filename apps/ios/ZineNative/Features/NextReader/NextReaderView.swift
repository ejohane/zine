import SwiftUI

/// The full-screen reader: the whole screen becomes the article's text, on the reading surface
/// (black in dark mode). A tap shows or hides the floating controls: back at the top left, read
/// aloud, share and more at the top right, and the bookmark page's Complete button at the bottom
/// right (Erik, 31 Dec 2026; archive and delete are under More). They hide themselves once you
/// start scrolling down. The status bar hides with them. A swipe to the right goes back
/// (`NextReaderSwipeBack`).
///
/// On an iPhone Duo, whose status items sit in a side strip at the right edge (where the tab bar
/// stands on the app's main screens), the controls move into that strip instead of floating over
/// the text: back, then read aloud, share and more, under the status items, and Complete at its
/// foot (Erik, 12 Dec 2026: "move the controls to the right side"). They start
/// low enough to clear the status items while a Live Activity lengthens the island (Erik, 21 Dec
/// 2026: Back was hidden under the clock with music playing); see `NextHomeLayout.stripSettingsTop`.
///
/// The words come from `GET /v1/items/{id}/reader` (`NextReaderStore`). When there is no reader
/// version the reader closes and `onUnavailable` opens the article on its site instead.
struct NextReaderView: View {
    @State private var reader: NextReaderStore
    @State private var speech = NextReaderSpeech()
    /// The bookmark page's store, for finishing, archive and delete.
    let page: NextBookmarkStore
    let item: NextItem
    let onUnavailable: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.nextActivity) private var activity
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Self.textSizeKey) private var textSize = Self.defaultTextSize

    @State private var chromeVisible = true
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var visibleBlocks = Set<Int>()
    @State private var restored = false
    /// The block the reader is moving to on open; no position is sent until the page is there.
    @State private var restoreTarget: Int?
    /// Where each block laid out so far starts, down the page (`contentSpace`).
    @State private var blockTops = BlockTops()
    @State private var confirmingDelete = false
    /// What following the post's blog came to, shown once in an alert.
    @State private var followNote: String?
    @State private var lastOffset: CGFloat = 0
    /// A finger is moving the page, or it is still gliding from one. Only then does scrolling
    /// down hide the controls: the page also "moves" when the status bar comes back with them
    /// (its inset changes) or lays out again, and that used to hide them again at once, so a tap
    /// only flashed them (Erik, 12 Dec 2026).
    @State private var userScrolling = false

    /// Room under the status bar for the floating controls and a gap below them.
    static let controlsClearance: CGFloat = 4 + 48 + 20
    /// Above the title when the controls are in a side strip and nothing floats over the text.
    static let stripClearance: CGFloat = 28
    static let textSizeKey = "nextReaderTextSize"
    static let contentSpace = "nextReaderContent"
    static let defaultTextSize = 19.0
    static let textSizes = [16.0, 17.5, 19.0, 21.0, 23.5, 26.0]

    init(item: NextItem, page: NextBookmarkStore, onUnavailable: @escaping (URL) -> Void) {
        self.item = item
        self.page = page
        self.onUnavailable = onUnavailable
        _reader = State(initialValue: NextReaderStore(itemID: item.id, progress: item.progress, client: page.apiClient))
    }

    private var url: URL? { URL(string: item.content.url) }

    var body: some View {
        GeometryReader { proxy in
            let strip = Self.sideStrip(trailingInset: proxy.safeAreaInsets.trailing, height: proxy.size.height)
            screen(strip: strip ? proxy.safeAreaInsets : nil)
        }
        .modifier(NextReaderSwipeBack())
        .nextScreen("reader")
        .onAppear {
            let activity = activity, itemID = item.id
            reader.onMilestone = { percent, seconds in
                activity.progressed(itemID: itemID, surface: "reader", percent: percent, seconds: seconds)
            }
        }
    }

    /// A trailing safe area this wide on a screen this tall is a side strip with room for the
    /// controls: the Duo's, which holds its status items (and the tab bar on the main screens),
    /// as Home's Settings button reads it. A phone on its side has a wide trailing inset by its
    /// camera but is too short to stack them, so it keeps the floating controls.
    static func sideStrip(trailingInset: CGFloat, height: CGFloat) -> Bool {
        trailingInset >= NextHomeLayout.tabHeight && height >= stripMinHeight
    }

    /// The least height that stacks every control under the status items: back, the three
    /// reading buttons and Complete, with their gaps.
    static var stripMinHeight: CGFloat {
        NextHomeLayout.stripSettingsTop + 48 + 12 + (3 * 48 + 12) + 12 + 48 + 16 + 40
    }

    /// `strip` is the screen's safe area when the controls go in its side strip.
    private func screen(strip: EdgeInsets?) -> some View {
        ZStack {
            ZineTheme.canvas.ignoresSafeArea()
            switch reader.phase {
            case let .ready(document):
                article(document, inStrip: strip != nil)
            case .loading:
                ProgressView()
                    .controlSize(.large)
                    .tint(ZineTheme.secondaryText)
                    .accessibilityLabel("Loading the article")
            case let .failed(message):
                failure(message)
            case .unavailable:
                Color.clear
            }
        }
        .overlay(alignment: .top) { if chromeVisible, strip == nil { topControls.transition(.opacity) } }
        .overlay(alignment: .bottomTrailing) { if chromeVisible, strip == nil { bottomControls.transition(.opacity) } }
        .overlay { if chromeVisible, let strip { stripControls(insets: strip).transition(.opacity) } }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: chromeVisible)
        .statusBarHidden(!chromeVisible)
        .persistentSystemOverlays(chromeVisible ? .automatic : .hidden)
        .task {
            await reader.load()
            if case .unavailable = reader.phase, let url {
                // The article opens on its site once the reader has gone.
                onUnavailable(url)
                dismiss()
            }
        }
        // The reader can open without its bookmark page having asked (restored after a relaunch).
        .task(id: page.followableSite) { await page.loadSiteFollow() }
        .onChange(of: speech.currentBlock) { _, block in
            guard let block, !visibleBlocks.contains(block) else { return }
            withAnimation(reduceMotion ? nil : .easeInOut) { position.scrollTo(id: block, anchor: .top) }
        }
        .onDisappear {
            speech.stop()
            reader.flush()
        }
        // Leaving the app: the position goes now, so a relaunch after iOS stops Zine reopens here.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { reader.flush() }
        }
        // The blocks move with a new text size; those laid out again report where they are now.
        .onChange(of: textSize) { blockTops.tops = [:] }
        .confirmationDialog("Delete this article from Zine?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    if await page.deleteItem() { dismiss() }
                }
            }
        } message: {
            Text("It leaves your library and your notes on it are deleted. This can't be undone.")
        }
        .alert(
            followNote ?? "",
            isPresented: Binding(get: { followNote != nil }, set: { if !$0 { followNote = nil } })
        ) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: Article

    private func article(_ document: NextReaderDocument, inStrip: Bool) -> some View {
        GeometryReader { proxy in
            let columnWidth = min(proxy.size.width - 2 * horizontalMargin, 700)
            // The title starts below the status bar and the floating controls (4 pt down, 48 pt
            // tall), even though the page runs under them. The status bar's height is floored so
            // the text does not jump when it hides with the controls (an iPad's drops to zero).
            // With the controls in a side strip only a margin is left above it.
            let topInset = max(proxy.safeAreaInsets.top, 24) + (inStrip ? Self.stripClearance : Self.controlsClearance)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(document)
                        .padding(.bottom, 32)
                    LazyVStack(alignment: .leading, spacing: textSize * 1.05) {
                        ForEach(Array(document.blocks.enumerated()), id: \.offset) { index, block in
                            NextReaderBlockView(block: block, textSize: textSize, isSpeaking: speech.currentBlock == index)
                                .id(index)
                                .onScrollVisibilityChange(threshold: 0.2) { visible in
                                    if visible { visibleBlocks.insert(index) } else { visibleBlocks.remove(index) }
                                }
                                .onGeometryChange(for: CGFloat.self) { proxy in
                                    proxy.frame(in: .named(Self.contentSpace)).minY
                                } action: { top in
                                    blockTops.tops[index] = top
                                }
                        }
                    }
                    .scrollTargetLayout()
                    footer(document)
                        .padding(.top, 40)
                }
                .frame(width: max(0, columnWidth), alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.top, topInset)
                .padding(.bottom, 120)
                .coordinateSpace(.named(Self.contentSpace))
                .contentShape(Rectangle())
                .onTapGesture { chromeVisible.toggle() }
            }
            .scrollPosition($position)
            .scrollIndicators(chromeVisible ? .automatic : .hidden)
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: ReaderScroll.self) { geometry in
                ReaderScroll(
                    offset: geometry.contentOffset.y + geometry.contentInsets.top,
                    content: geometry.contentSize.height,
                    visible: geometry.containerSize.height)
            } action: { _, scroll in
                scrolled(scroll)
            }
            .onScrollPhaseChange { _, phase in
                userScrolling = phase == .interacting || phase == .decelerating
            }
        }
    }

    private var horizontalMargin: CGFloat { sizeClass == .regular ? 48 : 22 }

    private func header(_ document: NextReaderDocument) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(document.title ?? item.content.title ?? "")
                .font(.system(size: textSize * 1.55, weight: .bold))
                .foregroundStyle(ZineTheme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            let facts = [document.creator ?? item.creatorName, url?.host().map(Self.site), document.readMinutes.map { "\($0) min read" }]
                .compactMap { $0 }
            if !facts.isEmpty {
                HStack(spacing: textSize * 0.45) {
                    if NextBookmarkView.https(document.creatorImageUrl) != nil {
                        authorPicture(document)
                    }
                    Text(facts.joined(separator: " · "))
                        .font(.system(size: textSize * 0.8, weight: .medium))
                        .foregroundStyle(ZineTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The author's picture before their name (Erik, 30 Dec 2026), growing with the text. One that
    /// cannot be drawn, such as a site's SVG icon, leaves their initial rather than an empty circle.
    private func authorPicture(_ document: NextReaderDocument) -> some View {
        NextPersonAvatar(
            name: document.creator ?? item.creatorName ?? "", imageURL: document.creatorImageUrl, side: textSize * 1.5
        )
        .overlay { Circle().strokeBorder(ZineTheme.border, lineWidth: 1) }
    }

    @ViewBuilder
    private func footer(_ document: NextReaderDocument) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider().overlay(ZineTheme.border)
            if document.isPreviewOnly {
                Text("This is the part the site shows without a subscription.")
                    .font(.system(size: textSize * 0.8))
                    .foregroundStyle(ZineTheme.secondaryText)
            }
            if let url {
                Button {
                    InAppBrowser.open(url)
                } label: {
                    Label(document.isPreviewOnly ? "Read the rest on \(Self.site(url.host() ?? ""))" : "Open on \(Self.site(url.host() ?? ""))", systemImage: "safari")
                        .font(.system(size: textSize * 0.8, weight: .semibold))
                        .foregroundStyle(ZineTheme.inlineLink)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 16) {
            Text(message)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(ZineTheme.secondaryText)
                .multilineTextAlignment(.center)
            Button("Try again") { Task { await reader.load() } }
                .buttonStyle(.bordered)
            if let url {
                Button("Open on the web") {
                    onUnavailable(url)
                    dismiss()
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ZineTheme.inlineLink)
            }
        }
        .padding(32)
    }

    // MARK: Scrolling

    /// Block positions, kept outside SwiftUI's state so a block's layout does not redraw the page.
    private final class BlockTops {
        var tops: [Int: CGFloat] = [:]
        /// The latest scroll offset.
        var offset: CGFloat = 0
        /// Waiting to see that the page stays at the block it opened at.
        var settling = false
    }

    private struct ReaderScroll: Equatable {
        var offset: CGFloat
        var content: CGFloat
        var visible: CGFloat
    }

    /// The position is kept as a fraction of the article's blocks, not of its height: a lazy
    /// stack only estimates the height of what it has not laid out yet (and pictures change
    /// size as they arrive), so a fraction of the height drifted each time it was saved and
    /// reopened somewhere else.
    private func scrolled(_ scroll: ReaderScroll) {
        let travel = scroll.content - scroll.visible
        let count = reader.document?.blocks.count ?? 0
        guard travel > 0, count > 0 else { return }
        if !restored {
            restored = true
            if let start = reader.startFraction {
                let block = min(count - 1, max(0, Int(start * Double(count))))
                restoreTarget = block
                position.scrollTo(id: block, anchor: .top)
                chromeVisible = false
                // Should the page never get there, positions resume anyway.
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    if restoreTarget == block { restoreTarget = nil }
                }
            }
            lastOffset = scroll.offset
            return
        }
        // Down hides the controls (as Safari does); they come back with a tap or at the very top.
        // Only your own scrolling counts: any other move just becomes the new starting point.
        if !userScrolling { lastOffset = scroll.offset }
        if userScrolling, scroll.offset > lastOffset + 24, scroll.offset > 60, chromeVisible, speech.state == .idle {
            chromeVisible = false
        } else if scroll.offset < 8, !chromeVisible {
            chromeVisible = true
        }
        if abs(scroll.offset - lastOffset) > 24 { lastOffset = scroll.offset }
        blockTops.offset = scroll.offset
        // Not while moving to the saved place, which would send where the page passed through
        // (it lands on an estimate, goes back to the top and then moves down): only once it has
        // stayed at the saved block for a moment.
        if let target = restoreTarget {
            if !blockTops.settling, isAt(target, travel: travel) {
                blockTops.settling = true
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    blockTops.settling = false
                    if restoreTarget == target, isAt(target, travel: travel) { restoreTarget = nil }
                }
            }
            return
        }
        let atTop = scroll.offset <= 0, atEnd = scroll.offset >= travel - 4
        let first = Self.firstBlock(at: scroll.offset, tops: blockTops.tops)
        // No block known at the top yet (just after a new text size): nothing to send.
        guard first != nil || atTop || atEnd else { return }
        reader.reached(Self.fraction(firstBlock: first, blockCount: count, atTop: atTop, atEnd: atEnd))
    }

    /// Whether the page is at `block`'s top, as far as it last scrolled (or at its very end).
    private func isAt(_ block: Int, travel: CGFloat) -> Bool {
        guard let top = blockTops.tops[block] else { return false }
        return abs(blockTops.offset - top) < 40 || blockTops.offset >= travel - 4
    }

    /// The block at the top of the screen: the last one starting at or above `offset`.
    static func firstBlock(at offset: CGFloat, tops: [Int: CGFloat]) -> Int? {
        tops.filter { $0.value <= offset + 1 }.max { $0.value < $1.value }?.key
    }

    /// How far through the article, in blocks: 0 at the top and 1 at the end.
    static func fraction(firstBlock: Int?, blockCount: Int, atTop: Bool, atEnd: Bool) -> Double {
        if atEnd { return 1 }
        guard !atTop, blockCount > 0, let first = firstBlock else { return 0 }
        // The block's middle, so a fraction rounded by the server still opens on this block.
        return (Double(first) + 0.5) / Double(blockCount)
    }

    /// The first block on screen, where read aloud starts.
    private var firstVisibleBlock: Int { visibleBlocks.min() ?? 0 }

    // MARK: Controls

    private var topControls: some View {
        HStack(alignment: .top) {
            backButton

            Spacer()

            HStack(spacing: 4) { readingButtons }
                .buttonStyle(.plain)
                .padding(.horizontal, 6)
                .modifier(Glass(shape: Capsule(), reduceTransparency: reduceTransparency))
        }
        .foregroundStyle(ZineTheme.primaryText)
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    /// The controls stacked in a Duo's side strip, centred across it: back, then read aloud,
    /// share and more just under the status items (where Home puts Settings), and Complete at the
    /// foot, where the tab bar stands on the main screens.
    private func stripControls(insets: EdgeInsets) -> some View {
        VStack(spacing: NextHomeLayout.stripButtonGap) {
            backButton
            VStack(spacing: 4) { readingButtons }
                .buttonStyle(.plain)
                .padding(.vertical, 6)
                .modifier(Glass(shape: Capsule(), reduceTransparency: reduceTransparency))
            Spacer(minLength: NextHomeLayout.stripButtonGap)
            finishButton
        }
        .foregroundStyle(ZineTheme.primaryText)
        .frame(width: insets.trailing)
        .padding(.top, max(insets.top, NextHomeLayout.stripSettingsTop))
        .padding(.bottom, max(insets.bottom, 8) + 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .ignoresSafeArea()
    }

    private var backButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 19, weight: .semibold))
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(Glass(shape: Circle(), reduceTransparency: reduceTransparency))
        .accessibilityLabel("Back")
        .accessibilityIdentifier("next-reader-back")
    }

    /// Read aloud, share and more.
    @ViewBuilder private var readingButtons: some View {
        if let document = reader.document {
            Button {
                speech.toggle(blocks: document.blocks, from: firstVisibleBlock)
            } label: {
                controlSymbol(speech.state == .speaking ? "pause.fill" : "play.fill")
            }
            .accessibilityLabel(speech.state == .speaking ? "Pause reading aloud" : "Read aloud")
            .accessibilityIdentifier("next-reader-play")
        }
        if let url {
            ShareLink(item: url) { controlSymbol("square.and.arrow.up") }
                .accessibilityLabel("Share")
        }
        moreMenu
    }

    private var moreMenu: some View {
        Menu {
            if let url {
                Button {
                    InAppBrowser.open(url)
                } label: {
                    Label("Open on the web", systemImage: "safari")
                }
            }
            if let site = page.followableSite {
                Button {
                    Task { followNote = await page.toggleSiteFollow() }
                } label: {
                    let following = page.siteFollow != nil
                    Label(
                        NextBookmarkPage.followSiteLabel(site, following: following),
                        systemImage: NextBookmarkPage.followSiteSymbol(following: following))
                }
                .accessibilityHint(page.siteFollow != nil ? "Unfollows it" : "")
                .disabled(page.isWorking)
                .accessibilityIdentifier("next-reader-follow-site")
            }
            if speech.state != .idle {
                Button {
                    speech.stop()
                } label: {
                    Label("Stop reading aloud", systemImage: "stop.fill")
                }
            }
            Section("Text size") {
                Button {
                    textSize = Self.step(textSize, by: -1)
                } label: {
                    Label("Smaller", systemImage: "textformat.size.smaller")
                }
                .disabled(textSize <= Self.textSizes.first!)
                Button {
                    textSize = Self.step(textSize, by: 1)
                } label: {
                    Label("Larger", systemImage: "textformat.size.larger")
                }
                .disabled(textSize >= Self.textSizes.last!)
            }
            Section {
                if NextBookmarkPage.canArchive(status: page.item?.status, isBookmarked: page.isBookmarked) {
                    Button {
                        page.setBookmarked(false)
                        dismiss()
                    } label: {
                        Label("Archive", systemImage: "archivebox")
                    }
                    .accessibilityIdentifier("next-reader-archive")
                }
                Button(role: .destructive) {
                    confirmingDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .accessibilityIdentifier("next-reader-delete")
            }
        } label: {
            controlSymbol("ellipsis")
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("next-reader-more")
    }

    private var bottomControls: some View {
        finishButton
            .padding(.trailing, 16)
            .padding(.bottom, 8)
    }

    /// The bookmark page's Complete button, with its colours, sparks and haptic. The glass behind
    /// it keeps the open tick readable over the text, as the other controls are. Like the page's,
    /// it stays put when tapped and a second tap undoes it.
    private var finishButton: some View {
        NextFinishButton(finished: page.isFinished, palette: NextBookmarkPalette(mode: .neutral)) {
            page.setFinished(!page.isFinished)
        }
        .disabled(!page.canFinish)
        .background {
            Color.clear
                .frame(width: 47, height: 47)
                .modifier(Glass(shape: Circle(), reduceTransparency: reduceTransparency))
        }
        .accessibilityLabel(NextBookmarkPage.finishedLabel(page.isFinished))
        .accessibilityIdentifier("next-reader-finished")
    }

    private func controlSymbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .medium))
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
    }

    static func step(_ size: Double, by direction: Int) -> Double {
        let index = textSizes.firstIndex { $0 >= size - 0.01 } ?? textSizes.count - 1
        return textSizes[min(textSizes.count - 1, max(0, index + direction))]
    }

    static func site(_ host: String) -> String {
        host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private struct Glass<S: Shape>: ViewModifier {
        let shape: S
        let reduceTransparency: Bool

        func body(content: Content) -> some View {
            if reduceTransparency {
                content.background(ZineTheme.raised, in: shape)
            } else if #available(iOS 26.0, *) {
                content.glassEffect(.regular.interactive(), in: shape)
            } else {
                content
                    .background(.regularMaterial, in: shape)
                    .overlay { shape.stroke(ZineTheme.border.opacity(0.6), lineWidth: 0.5) }
            }
        }
    }
}

/// One block of the article.
private struct NextReaderBlockView: View {
    let block: NextReaderBlock
    let textSize: Double
    let isSpeaking: Bool

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                if isSpeaking {
                    Capsule().fill(ZineTheme.brandAccent).frame(width: 3).offset(x: -12)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch block {
        case let .heading(level, spans):
            Text(NextReaderText.attributed(spans))
                .font(.system(size: textSize * (level == 1 ? 1.4 : level == 2 ? 1.25 : 1.1), weight: .bold))
                .foregroundStyle(ZineTheme.primaryText)
                .padding(.top, textSize * 0.6)
                .accessibilityAddTraits(.isHeader)
        case let .paragraph(spans):
            prose(spans)
        case let .quote(spans):
            HStack(alignment: .top, spacing: 14) {
                Rectangle().fill(ZineTheme.border).frame(width: 3)
                prose(spans).italic()
            }
            .fixedSize(horizontal: false, vertical: true)
        case let .list(ordered, items):
            VStack(alignment: .leading, spacing: textSize * 0.5) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, spans in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(ordered ? "\(index + 1)." : "•")
                            .font(.system(size: textSize).monospacedDigit())
                            .foregroundStyle(ZineTheme.secondaryText)
                        prose(spans)
                    }
                }
            }
        case let .image(url, caption):
            VStack(alignment: .leading, spacing: 8) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else if phase.error != nil {
                        EmptyView()
                    } else {
                        ZineTheme.surface.frame(height: 200)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                if let caption {
                    Text(caption)
                        .font(.system(size: textSize * 0.78))
                        .foregroundStyle(ZineTheme.secondaryText)
                }
            }
            .padding(.vertical, textSize * 0.3)
        case let .code(text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .font(.system(size: textSize * 0.78, design: .monospaced))
                    .foregroundStyle(ZineTheme.readerBodyText)
                    .padding(14)
            }
            .background(ZineTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        case .rule:
            HStack { Spacer(); Text("· · ·").foregroundStyle(ZineTheme.secondaryText); Spacer() }
        case .unknown:
            EmptyView()
        }
    }

    private func prose(_ spans: [NextReaderSpan]) -> some View {
        Text(NextReaderText.attributed(spans))
            .font(.system(size: textSize))
            .lineSpacing(textSize * 0.38)
            .foregroundStyle(ZineTheme.readerBodyText)
            .tint(ZineTheme.inlineLink)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

/// Spans as styled text: italic, bold, code and tappable links.
enum NextReaderText {
    static func attributed(_ spans: [NextReaderSpan]) -> AttributedString {
        var result = AttributedString()
        for span in spans {
            var part = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.em == true { intent.insert(.emphasized) }
            if span.strong == true { intent.insert(.stronglyEmphasized) }
            if span.code == true { intent.insert(.code) }
            if !intent.isEmpty { part.inlinePresentationIntent = intent }
            if let href = span.href, let url = URL(string: href) {
                part.link = url
                part.foregroundColor = ZineTheme.inlineLink
            }
            result += part
        }
        return result
    }
}
