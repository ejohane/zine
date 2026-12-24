import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// Whether the tabs show the app on the new API. On for everyone since the friends alpha (Erik,
/// 14 Dec 2026): the share sheet only saves to the new API, so the older Home would never show a
/// new account's saves. The key stays so a Debug build or a test can still turn it off.
enum NextHomePreference {
    static let key = "zine.nextHome.enabled"
    private static let migratedKey = "zine.nextApp.defaultOn.v1"

    /// Makes the new Home and the new bookmark page the default, once dropping a stored "off" left
    /// by the preview switches that Settings no longer shows. Call before any view reads them.
    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [key: true, NextBookmarkPreference.key: true])
        guard !defaults.bool(forKey: migratedKey) else { return }
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: NextBookmarkPreference.key)
        defaults.set(true, forKey: migratedKey)
    }
}

/// Home on the new API ("Spotlight", after `apps/next-web`): blocks of one big card beside its
/// rows, sides swapping from block to block. Under "All" with a published edition the page is built
/// from `GET /v1/home` (see `NextHomeFeed.page`): rails for the inbox, recently opened and the ones
/// that got away, the edited sections as headed blocks between them, then "Everything else";
/// without one, the saves in blocks with the inbox as a sideways rail after the first block and
/// old saves you missed as another after the third.
/// The filter pills float at the top as glass, with Settings beside them (on a Duo, in the side
/// strip under the status items, above the tab bar) and no bar behind them; under them each
/// filter is a page of its own, side by side, so a swipe moves to the next or previous filter,
/// and each page scrolls up under the pills.
///
/// The selection lives in `NextHomePager`. Only the filter row reads it; the pages never do, and
/// their inputs stay the same while the pager scrolls, so a drag redraws nothing in the feeds. The
/// pager reports its offset reduced to a page index, so the selection (and the haptic) changes
/// once, as the finger crosses the midpoint between two pages.
///
/// Cache first: with a `NextHomeCache`, every page starts with its cards as last seen. The page
/// shown and its neighbours are read again together when Home first appears and when the pager
/// settles on a page, never part-way through a drag; after that a page is read again only when it
/// is older than `NextHomeStore.freshness` as Home reappears or the app returns to the foreground.
struct NextHomeView: View {
    /// One store per filter, made once (on first use) and loaded lazily.
    @State private var stores: NextHomeStores
    @State private var pager = NextHomePager()
    @State private var picks: NextHomePicks
    /// The Pick for me sheet, by the filter it was opened on (the type can be changed in it).
    @State private var picking: NextHomePick?
    @State private var haptic = NextHomeSelectionHaptic()
    /// The tab bar's frame in the window, read only on an opened Duo (see `NextHomeTabBarReader`).
    @State private var tabBarFrame: CGRect?
    /// Whether Home has appeared before: a later appearance is a return (Back, a tab switch).
    @State private var hasAppeared = false
    /// Whether Home is on screen (not under a pushed page, not on another tab).
    @State private var isVisible = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// Opens a card on the new bookmark page, with the card it came from; without it a card opens
    /// the original.
    private let openBookmark: ((NextCardItem, NextCardSourceID) -> Void)?
    /// Opens Settings, from the round button at the end of the filter row.
    private let openSettings: (() -> Void)?
    /// The namespace the bookmark page zooms in, so each card is a zoom source.
    private let transition: Namespace.ID?
    /// Bumped each time the Home tab is tapped while Home is already showing: the page shown
    /// scrolls back to its top.
    private let tabReselection: Int

    /// `cache`: the signed-in user's copy of Home's last answers, shown before anything loads.
    init(
        client: NextAPIClient, cache: NextHomeCache? = nil, transition: Namespace.ID? = nil,
        openBookmark: ((NextCardItem, NextCardSourceID) -> Void)? = nil,
        openSettings: (() -> Void)? = nil, tabReselection: Int = 0
    ) {
        // Cheap: the stores themselves are made on first use, once per `@State`.
        _stores = State(initialValue: NextHomeStores(client: client, cache: cache))
        _picks = State(initialValue: NextHomePicks(client: client))
        self.transition = transition
        self.openBookmark = openBookmark
        self.openSettings = openSettings
        self.tabReselection = tabReselection
    }

    var body: some View {
        GeometryReader { proxy in
            let fold = Self.verticalFold(proxy)
            let layout = NextHomeLayout(pageWidth: proxy.size.width, fold: fold)
            // A side strip wide enough for the button (the Duo's, whatever its posture: it reports
            // no fold there): Settings moves into it, under the status items.
            let sideStrip = proxy.safeAreaInsets.trailing >= NextHomeLayout.tabHeight
            let home = proxy.frame(in: .global)
            let tabBar = Self.fixtureTabBar(proxy) ?? tabBarFrame
            // Pick for me, Settings, and the format pages' filter button, as many as fit above the
            // tab bar. Pick for me otherwise leads each page, and the other two stay in the row.
            let strip = !sideStrip ? .init() : NextHomeLayout.homeStrip(
                home: home, trailingInset: proxy.safeAreaInsets.trailing, tabBar: tabBar)
            NextHomePagerView(
                pager: pager, stores: stores.byFilter, layout: layout,
                // Pages are as wide as the safe area: with a bar at the side (the opened Duo's
                // tab bar) the next page would show under it.
                clipsSides: proxy.safeAreaInsets.leading > 0 || proxy.safeAreaInsets.trailing > 0,
                motion: motion, transition: transition,
                open: NextHomeOpen(bookmark: openBookmark, url: openURL),
                pick: strip.pick == nil ? { picking = picks[$0] } : nil,
                dragBegan: { haptic.prepare() },
                settled: {
                    NextPerf.endAfterFrame("home.filter.settled")
                    load(around: pager.selected)
                })
            // No bar behind the pills: they float over the pages, which start below them at rest
            // and scroll under them, softened at the top by `NextHomeTopFade`.
            .modifier(NextHomeTopBar {
                NextHomeFilterRow(
                    pager: pager, stores: stores.byFilter, layout: layout, motion: motion,
                    openSettings: strip.settings == nil ? openSettings : nil,
                    showsListOptions: strip.filter == nil, select: show)
                    .padding(.top, NextHomeLayout.tabsTop(safeAreaTop: proxy.safeAreaInsets.top))
                    .background { NextHomeTopFade() }
            })
            .overlay {
                if let pick = strip.pick {
                    NextHomeStripButton(center: pick) {
                        NextHomePickButton { picking = picks[pager.selected] }
                    }
                }
                if let openSettings, let settings = strip.settings {
                    NextHomeStripButton(center: settings) { NextHomeSettingsButton(action: openSettings) }
                }
                if let stripFilter = strip.filter {
                    NextHomeStripListOptions(
                        center: stripFilter, pager: pager, stores: stores.byFilter, motion: motion)
                }
            }
            .background {
                // Only a side strip needs to know where the tab bar is.
                if sideStrip { NextHomeTabBarReader(frame: $tabBarFrame, isShown: isVisible) }
            }
        }
        .background(Ember.canvas)
        .nextScreen("home")
        .sheet(item: $picking) { pick in
            NextHomePickSheet(picks: picks, start: pick.filter) { item, source in
                picking = nil
                NextHomeOpen(bookmark: openBookmark, url: openURL)(item, source)
            }
        }
        .onAppear {
            pager.onChange = { [haptic, stores] filter in
                haptic.play()
                // `-next-perf-log`: selection change (tap or swipe) to that page's cards drawn,
                // and to the pager coming to rest.
                NextPerf.begin("home.filter", detail: "filter=\(filter)", parts: ["shown.\(filter)"])
                NextPerf.begin("home.filter.settled", detail: "filter=\(filter)")
                if stores[filter]?.phase == .loaded { NextPerf.complete("home.filter", part: "shown.\(filter)") }
            }
            haptic.prepare()
            NextPerf.enterScreen("home")
            NextPerf.endAfterFrame("back.home")
            // Back from a page, or the Home tab again: read again only what has gone stale.
            if hasAppeared { load(around: pager.selected, maxAge: NextHomeStore.freshness) }
            hasAppeared = true
            isVisible = true
        }
        .onDisappear { isVisible = false }
        // The Home tab tapped again: the page shown (whichever filter) goes back to its top.
        .onChange(of: tabReselection) { stores[pager.selected]?.requestScrollToTop() }
        // Back in the foreground: the same, if Home is the screen showing. Under a pushed page Home
        // does nothing until it appears again.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, isVisible { load(around: pager.selected, maxAge: NextHomeStore.freshness) }
        }
        .task {
            NextPerf.beginFromLaunchOnce(
                "launch.home.loaded", parts: ["store.all", "store.articles"], waitsForImages: true)
            load(around: pager.selected)
#if DEBUG
            // Not tied to this task: Home disappears under every page the drive opens.
            Task { @MainActor in
                await NextHomeDebugDriver.perfDrive(select: show, open: openCard) {
                    stores[.all]?.fetchedAt != nil
                }
            }
            await NextHomeDebugDriver.run(select: show, open: openCard)
#endif
        }
    }

#if DEBUG
    /// Opens the card at `index` of the selected page, as a tap on it would (for the debug drivers).
    private func openCard(_ index: Int) {
        // The page's cards top to bottom, each with the placement it is drawn in.
        let filter = pager.selected
        var placed: [(NextCardItem, NextCardPlacement)] = []
        func add(_ block: NextHomeBlock) {
            placed.append((block.spread.hero, .hero))
            placed += block.spread.rows.map { ($0, NextCardPlacement.row) }
        }
        for element in stores[filter]?.elements ?? [] {
            switch element {
            case let .rail(_, _, cards): placed += cards.map { ($0, NextCardPlacement.inbox) }
            case let .grid(_, _, cards): placed += cards.map { ($0, NextCardPlacement.grid) }
            case let .section(_, _, blocks, more):
                blocks.forEach(add)
                placed += more.map { ($0, NextCardPlacement.grid) }
            case let .block(block, _): add(block)
            }
        }
        guard placed.indices.contains(index) else { return }
        let (item, placement) = placed[index]
        NextHomeOpen(bookmark: openBookmark, url: openURL)(
            item, NextCardSourceID(placement: placement, itemID: item.id, page: filter))
    }
#endif

    /// A fold running top to bottom, in this view's coordinates.
    private static func verticalFold(_ proxy: GeometryProxy) -> ClosedRange<CGFloat>? {
#if DEBUG
        // `-shell-vertical-fold` on a phone on its side: a fold down the middle of the screen, the
        // nearest a Simulator driven from the shell gets to an opened Duo's layout.
        if AppShellFixtureDriver.forcesVerticalFold, proxy.size.width > proxy.size.height {
            let frame = proxy.frame(in: .global)
            let middle = (frame.minX - proxy.safeAreaInsets.leading + frame.maxX
                + proxy.safeAreaInsets.trailing) / 2 - frame.minX
            return (middle - 6)...(middle + 6)
        }
#endif
        return NextHomeLayout.verticalFold(division: proxy.zineDivision)
    }

    /// `-shell-side-strip-fixture` (a phone on its side): a stand-in for a Duo's tab bar capsule at the bottom of the trailing safe area, so the Simulator shows where
    /// Settings goes on the strip. Nil in Release and without the argument.
    private static func fixtureTabBar(_ proxy: GeometryProxy) -> CGRect? {
#if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-shell-side-strip-fixture") else { return nil }
        let frame = proxy.frame(in: .global)
        let width: CGFloat = 56
        return CGRect(x: frame.maxX + (proxy.safeAreaInsets.trailing - width) / 2,
                      y: frame.maxY - 130, width: width, height: 120)
#else
        return nil
#endif
    }

    private var motion: Animation? { reduceMotion ? nil : .smooth }

    /// A tapped pill selects its filter at once (and plays the haptic) and slides the pages to it.
    private func show(_ filter: NextContentFilter) {
        pager.select(filter, animated: !reduceMotion)
        load(around: filter)
    }

    /// Reads a page and its neighbours together (at most three pages at a time), so the next swipe
    /// lands on cards: each page not yet read in this process, or (with `maxAge`) read longer ago
    /// than that. A page with a load on its way is left to it. Never called part-way through a
    /// drag. Not tied to the view's lifetime: swiping past a page must not cancel its load.
    private func load(around filter: NextContentFilter, maxAge: TimeInterval = .infinity) {
        let pages = pager.pages
        guard let index = pages.firstIndex(of: filter) else { return }
        for page in [index, index - 1, index + 1] where pages.indices.contains(page) {
            guard let store = stores[pages[page]], store.needsRefresh(maxAge: maxAge) else { continue }
            Task { await store.load() }
        }
    }
}

/// Opens a card: on the new bookmark page when Home has one, otherwise the original. Equal while
/// the choice is the same, so a new copy of it never redraws a page.
struct NextHomeOpen: Equatable {
    let bookmark: ((NextCardItem, NextCardSourceID) -> Void)?
    let url: OpenURLAction

    func callAsFunction(_ item: NextCardItem, _ source: NextCardSourceID) {
        if let bookmark {
            bookmark(item, source)
        } else {
            url(item.url)
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool { (lhs.bookmark == nil) == (rhs.bookmark == nil) }
}

/// The filter-change haptic, from UIKit's generator (the path the app's other haptics take), kept
/// prepared so it lands as the selection changes. The app's strong impact rather than the selection
/// tick: the tick is the faintest haptic there is and was not felt on the phone.
@MainActor
final class NextHomeSelectionHaptic {
    private let generator = UIImpactFeedbackGenerator(style: .heavy)

    func prepare() { generator.prepare() }

    func play() {
        generator.impactOccurred(intensity: 1)
        generator.prepare()
    }
}

// MARK: Filters

/// The pills, scrolling sideways when they do not fit (centred when they do, as on the web), then
/// Settings pinned after them, unless a Duo has it in the side strip. Each is its own piece of glass floating over the pages, with no bar behind them. The only part of Home that
/// reads the selection.
private struct NextHomeFilterRow: View {
    let pager: NextHomePager
    let stores: [NextContentFilter: NextHomeStore]
    let layout: NextHomeLayout
    let motion: Animation?
    let openSettings: (() -> Void)?
    /// Whether the format pages' filter button sits in this row (before Settings), rather than
    /// under Settings in a Duo's side strip.
    let showsListOptions: Bool
    let select: (NextContentFilter) -> Void

    var body: some View {
        let listOptions = showsListOptions ? NextHomeListOptionsMenu.store(for: pager.selected, in: stores) : nil
        let trailing = (openSettings == nil ? 0 : 1) + (listOptions == nil ? 0 : 1)
        let trailingWidth = CGFloat(trailing) * NextHomeLayout.tabHeight + CGFloat(max(0, trailing - 1)) * layout.tabGap + layout.margin
        HStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    NextHomeGlassGroup(spacing: layout.tabGap) {
                        HStack(spacing: layout.tabGap) {
                            ForEach(pager.pages, id: \.self) { filter in
                                pill(filter).id(filter)
                            }
                        }
                    }
                    .padding(.leading, layout.margin)
                    .padding(.trailing, layout.tabGap)
                    .frame(minWidth: max(0, layout.pageWidth - trailingWidth))
                }
                // Clipped at its sides only (a pill scrolled past must not show beside Settings),
                // so above and below the glass keeps its shadow and its press bounce.
                .scrollClipDisabled()
                .clipShape(NextHomeSidesOnly())
                .scrollIndicators(.hidden)
                // When the pills fit there is nothing to scroll: a finger that moves a little
                // during a tap must not start a bounce that cancels the tap.
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onChange(of: pager.selected) { _, filter in
                    withAnimation(motion) { reader.scrollTo(filter, anchor: .center) }
                }
                // A scroll asked for while the last one is still animating can be dropped (seen in
                // the Simulator when the selection changed several times in a row), so once the
                // selection has held for a moment, make sure its pill is in view.
                .task(id: pager.selected) {
                    try? await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled else { return }
                    withAnimation(motion) { reader.scrollTo(pager.selected, anchor: .center) }
                }
            }
            if let listOptions {
                NextHomeListOptionsMenu(store: listOptions)
                    .padding(.trailing, openSettings == nil ? layout.margin : layout.tabGap)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            if let openSettings {
                NextHomeSettingsButton(action: openSettings)
                    .padding(.trailing, layout.margin)
            }
        }
        .frame(height: NextHomeLayout.tabHeight)
        .animation(motion, value: listOptions == nil)
    }

    private func pill(_ filter: NextContentFilter) -> some View {
        NextFilterPill(filter: filter, selected: pager.selected == filter, layout: layout) { select(filter) }
            .accessibilityIdentifier("home-filter-\(filter.rawValue)")
    }
}

/// The round Settings button: at the end of the filter row, or in a Duo's side strip.
private struct NextHomeSettingsButton: View {
    let action: () -> Void

    var body: some View {
        // Plain-looking with a light tap of feedback on press, as the bookmark page's buttons.
        NextGlassCircleButton(symbol: "gearshape", label: "Settings", action: action)
            .accessibilityIdentifier("home-settings-button")
    }
}

/// A button in a Duo's side strip, under the status items and over the tab bar's capsule.
/// `center` is in window coordinates, past Home's own trailing edge.
private struct NextHomeStripButton<Label: View>: View {
    let center: CGPoint
    @ViewBuilder let button: () -> Label

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            button()
                .position(x: center.x - origin.x, y: center.y - origin.y)
        }
        .ignoresSafeArea()
    }
}

/// The filter button of a format page (Videos, Podcasts, Articles, Posts, Books): sort newest or oldest
/// first, and show finished and archived saves too (Erik, 10 Dec 2026). Under Settings in a Duo's
/// side strip, otherwise just before Settings at the end of the filter row. Not on "All", whose
/// page is the edition. Drawn as Settings is, and filled with ink while the page is not listed
/// the standard way, so a narrowed page never passes for the usual one.
private struct NextHomeListOptionsMenu: View {
    let store: NextHomeStore

    /// The selected page's store, when that page has the button.
    static func store(
        for filter: NextContentFilter, in stores: [NextContentFilter: NextHomeStore]
    ) -> NextHomeStore? {
        filter == .all ? nil : stores[filter]
    }

    var body: some View {
        let options = store.options
        Menu {
            Picker("Sort", selection: binding(\.sort)) {
                ForEach(NextHomeListOptions.Sort.allCases, id: \.self) { sort in
                    Text(sort.title).tag(sort)
                }
            }
            .pickerStyle(.inline)
            Section("Also show") {
                Toggle(isOn: binding(\.showsFinished)) { Label("Finished", systemImage: "checkmark.circle") }
                Toggle(isOn: binding(\.showsArchived)) { Label("Archived", systemImage: "archivebox") }
            }
            if !options.isStandard {
                Section {
                    Button("Reset", systemImage: "arrow.counterclockwise") { store.setOptions(.standard) }
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(options.isStandard ? Ember.ink : Ember.accent)
                .frame(width: NextHomeLayout.tabHeight, height: NextHomeLayout.tabHeight)
                .contentShape(.circle)
                .modifier(NextHomeGlass(shape: .circle, selected: !options.isStandard))
        }
        .menuIndicator(.hidden)
        .accessibilityLabel("Filter and sort")
        .accessibilityValue(options.summary)
        .accessibilityIdentifier("home-list-options-button")
    }

    private func binding<Value>(_ key: WritableKeyPath<NextHomeListOptions, Value>) -> Binding<Value> {
        Binding(
            get: { store.options[keyPath: key] },
            set: { value in
                var options = store.options
                options[keyPath: key] = value
                store.setOptions(options)
            })
    }
}

/// The filter button on a Duo: in the side strip under Settings, for the selected format page.
/// Reads the selection itself, so Home's body never does.
private struct NextHomeStripListOptions: View {
    let center: CGPoint
    let pager: NextHomePager
    let stores: [NextContentFilter: NextHomeStore]
    let motion: Animation?

    var body: some View {
        let store = NextHomeListOptionsMenu.store(for: pager.selected, in: stores)
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            if let store {
                NextHomeListOptionsMenu(store: store)
                    .position(x: center.x - origin.x, y: center.y - origin.y)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .ignoresSafeArea()
        .animation(motion, value: store == nil)
    }
}

/// The filter row over the pages: it adds to their top safe area, so each page starts below it
/// at rest and scrolls up under it. A plain inset, not a system bar: nothing is drawn behind the
/// pills but `NextHomeTopFade` (see `NextHomeNoTopEdgeEffect`).
private struct NextHomeTopBar<Bar: View>: ViewModifier {
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        content
            .modifier(NextHomeNoTopEdgeEffect())
            .safeAreaInset(edge: .top, spacing: 0, content: bar)
    }
}

/// The pills' glass, sampled together. Spaced as the pills are, so neighbours never melt into
/// one another.
struct NextHomeGlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing / 2, content: content)
        } else {
            content()
        }
    }
}

/// One floating control's backing. Liquid Glass where the system has it, lightly frosted with the
/// canvas for the pills and Settings and tinted with Ember's ink for the selected pill, so the selection reads as solidly
/// as the ink pill did before, over any picture, light or dark. Reduce Transparency gets the
/// opaque Ember pills (ink, or bubble with a hairline); before Liquid Glass, a material.
struct NextHomeGlass<S: Shape>: ViewModifier {
    let shape: S
    let selected: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(selected ? Ember.ink : Ember.bubble, in: shape)
                .overlay { if !selected { shape.stroke(Ember.line, lineWidth: 1) } }
        } else if #available(iOS 26.0, *) {
            // The clear pills carry a little canvas in their glass: plain glass let a card's
            // title read through a pill's own label.
            //
            // The selected one is also filled with ink under its label, not only tinted: after
            // Back from a card the system redrew the glass without its tint, leaving the pill
            // clear with its canvas label unreadable on it (Erik, 13 Dec 2026). The fill does not
            // depend on the glass, so the selection stays ink whatever the glass does.
            content
                .background { if selected { shape.fill(Ember.ink) } }
                .glassEffect(
                    (selected ? Glass.regular.tint(Ember.ink) : .regular.tint(Ember.canvas.opacity(0.5))).interactive(),
                    in: shape)
        } else {
            content
                .background(selected ? AnyShapeStyle(Ember.ink) : AnyShapeStyle(.regularMaterial), in: shape)
                .overlay { shape.stroke(Ember.outline.opacity(0.5), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        }
    }
}

/// No system scroll edge at the top. Its soft style still drew a tinted band the width of the page,
/// with a hairline under it, behind the pills, at rest too: the bar Erik asked to lose (4 Dec
/// 2026), with visible ends where a side safe area clips the pages. `NextHomeTopFade` softens
/// the top instead, across the whole screen.
struct NextHomeNoTopEdgeEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

/// Behind the pills: the page blurring and fading into the canvas towards the top edge, across the
/// whole screen and with no edge of its own (a blur masked to nothing at the row's foot, under a
/// canvas wash), so the status bar and the pills stay legible over cards scrolled under them while
/// the cards still show through, softly, around the pills. Takes no touches.
struct NextHomeTopFade: View {
    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask {
                    LinearGradient(
                        stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.45),
                                .init(color: .clear, location: 1)],
                        startPoint: .top, endPoint: .bottom)
                }
            LinearGradient(
                stops: [
                    .init(color: Ember.canvas.opacity(0.85), location: 0),
                    .init(color: Ember.canvas.opacity(0.6), location: 0.5),
                    .init(color: Ember.canvas.opacity(0), location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea(edges: [.top, .horizontal])
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A pill dims while pressed, with no system highlight animation to wait for; the selection
/// haptic plays when the tap selects the filter.
struct NextHomePillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Reports the frame (in window coordinates) of the tab bar Home (or Library) sits in, so a Duo can put
/// Settings in the side strip with it. SwiftUI's `TabView` places its bar in the Duo's side strip
/// itself and says nothing about where; UIKit's tab bar controller behind it does. There the
/// `UITabBar` spans the whole strip, top to bottom, and the capsule is drawn elsewhere in the
/// window over it, so the capsule's frame is reported instead. Read on layout (a turn, a fold, the
/// strip appearing) and as the page comes back on screen, never while scrolling; nil without a tab
/// bar.
///
/// Each tab has its own stack, and a page pushed on it hides the tab bar. Back lays Home out again
/// while the bar is still hidden and shows it only after the pop, with no further layout here, so
/// one read on layout reported nil and Settings fell back to the filter row (Erik, 8 Dec 2026). A
/// hidden bar therefore keeps the frame last read, and every read is repeated as the system
/// settles.
struct NextHomeTabBarReader: UIViewRepresentable {
    @Binding var frame: CGRect?
    /// Whether the page is on screen: becoming true (Back, a tab switch) reads again.
    var isShown = true

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.report = { frame in
            if self.frame != frame { self.frame = frame }
        }
        view.isShown = isShown
    }

    final class Probe: UIView {
        var report: ((CGRect?) -> Void)?
        var isShown = true {
            didSet { if isShown, !oldValue { read() } }
        }
        /// Bumped by every read request, so only the latest one's reads report.
        private var request = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            read()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            read()
        }

        /// After this pass, once the tab bar has been laid out too, and again as a pop, a turn or a
        /// fold settles (see the type's note).
        private func read() {
            request += 1
            let current = request
            for delay in Self.settleReads {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.request == current, let window = self.window else { return }
                    switch Self.tabBar(in: window) {
                    case .shown(let frame): self.report?(frame)
                    case .none: self.report?(nil)
                    // Hidden under a page or on its way back: where it was still holds.
                    case .hidden: break
                    }
                }
            }
        }

        /// When a request's reads run, in seconds: the next turn of the run loop, then past the
        /// system's push, pop and rotation animations.
        static let settleReads: [TimeInterval] = [0, 0.3, 0.7, 1.2]

        /// The bar's visible capsule when the bar itself spans a side strip: the largest shown view
        /// in the window that lies within the bar's frame (a few points of slack), upright and
        /// shorter than the bar. The Duo draws it in the window's floating bar host, apart from the
        /// `UITabBar`, so the search is window-wide and names no private class. Nil when there is
        /// none (a bar along the bottom is its own capsule).
        private static func capsule(for bar: CGRect, in window: UIWindow) -> CGRect? {
            guard bar.height > bar.width else { return nil }
            let slack: CGFloat = 8
            var best: CGRect?
            var queue: [(UIView, Int)] = [(window, 0)]
            while !queue.isEmpty {
                let (view, depth) = queue.removeFirst()
                guard !view.isHidden, view.alpha > 0.01 else { continue }
                let frame = view.convert(view.bounds, to: nil)
                if frame.minX >= bar.minX - slack, frame.maxX <= bar.maxX + slack,
                   frame.minY >= bar.minY - slack, frame.maxY <= bar.maxY + slack,
                   frame.width >= 24, frame.height >= frame.width * 1.5, frame.height < bar.height - 1,
                   frame.width * frame.height > (best.map { $0.width * $0.height } ?? 0) {
                    best = frame
                }
                if depth < 40 { queue += view.subviews.map { ($0, depth + 1) } }
            }
            return best
        }

        enum Reading: Equatable {
            /// The shown bar's frame, or its capsule's in a side strip.
            case shown(CGRect)
            /// A bar, hidden for now (a pushed page covers it, or Back has not finished).
            case hidden
            /// No tab bar.
            case none
        }

        static func tabBar(in window: UIWindow) -> Reading {
            var queue = window.rootViewController.map { [$0] } ?? []
            while !queue.isEmpty {
                let controller = queue.removeFirst()
                if let tabs = controller as? UITabBarController {
                    let bar = tabs.tabBar
                    guard bar.window != nil, !bar.isHidden, bar.alpha > 0.01 else { return .hidden }
                    let frame = bar.convert(bar.bounds, to: nil)
                    return .shown(capsule(for: frame, in: window) ?? frame)
                }
                queue += controller.children
                if let presented = controller.presentedViewController { queue.append(presented) }
            }
            return .none
        }
    }
}

// MARK: Pages

/// One page per filter, side by side, following the finger and coming to rest one page per
/// swipe. A swipe that starts on a sideways rail scrolls the rail; the pill row floats above.
private struct NextHomePagerView: View {
    let pager: NextHomePager
    let stores: [NextContentFilter: NextHomeStore]
    let layout: NextHomeLayout
    let clipsSides: Bool
    let motion: Animation?
    let transition: Namespace.ID?
    let open: NextHomeOpen
    /// Opens Pick for me on a page's type, from the line that leads it; nil without that line.
    let pick: ((NextContentFilter) -> Void)?
    let dragBegan: () -> Void
    let settled: () -> Void

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(pager.pages, id: \.self) { filter in
                        if let store = stores[filter] {
                            NextHomePage(store: store, layout: layout, transition: transition, open: open, pick: pick)
                                .equatable()
                                .frame(width: layout.pageWidth)
                                .id(filter)
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            // Each page's leading edge is a resting place, one page per swipe. (`.paging` would
            // rest at multiples of the scroll view's whole width, which a side bar's safe area
            // makes wider than a page.)
            .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
            // Reduced to a page index and width, so the action runs only when the finger crosses
            // a midpoint (or the width changes), never every frame.
            .onScrollGeometryChange(for: NextHomePager.Probe.self) { geometry in
                pager.probe(
                    offset: geometry.contentOffset.x + geometry.contentInsets.leading,
                    pageWidth: layout.pageWidth,
                    visibleWidth: geometry.containerSize.width - geometry.contentInsets.leading
                        - geometry.contentInsets.trailing)
            } action: { _, probe in
                pager.scrolled(probe)
            }
            .onScrollPhaseChange { _, phase in
                switch phase {
                case .interacting:
                    pager.dragBegan()
                    dragBegan()
                case .idle:
                    pager.settled()
                    settled()
                default:
                    break
                }
            }
            .onChange(of: pager.scrollRequest) { _, request in
                guard let request else { return }
                if request.animated, let motion {
                    withAnimation(motion) { reader.scrollTo(request.page, anchor: .leading) }
                } else {
                    reader.scrollTo(request.page, anchor: .leading)
                }
            }
            .modifier(NextHomeSideClip(active: clipsSides))
        }
    }
}

/// Clips the pager at its sides only (a rectangle stretched far above and below), so the pages
/// still scroll under the bars above and below. A plain clip, not a mask, and only when there is a
/// side bar to keep the next page out from under.
private struct NextHomeSideClip: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content.clipShape(NextHomeSidesOnly())
        } else {
            content
        }
    }
}

/// A clip at the sides only: a rectangle stretched far above and below.
struct NextHomeSidesOnly: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: 0, dy: -10_000))
    }
}

/// The top of a Home page, for a second tap on the Home tab to scroll back to.
private enum NextHomePageTop {
    static let id = "next-home-page-top"
}

/// One filter's page of Home: its own vertical scroll, pull to refresh and paging.
/// Equatable on its inputs, none of which change while the pager scrolls, so a drag never redraws
/// a feed. It does not know whether it is selected; Home loads it.
private struct NextHomePage: View, Equatable {
    let store: NextHomeStore
    let layout: NextHomeLayout
    let transition: Namespace.ID?
    let open: NextHomeOpen
    let pick: ((NextContentFilter) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.store === rhs.store && lhs.layout == rhs.layout && lhs.transition == rhs.transition
            && lhs.open == rhs.open && (lhs.pick == nil) == (rhs.pick == nil)
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    // Where a second tap on the Home tab scrolls back to.
                    Color.clear.frame(height: 0).id(NextHomePageTop.id)
                    VStack(spacing: layout.pickLineGap) {
                        if let pick, store.phase == .loaded, !store.elements.isEmpty {
                            NextHomePickLine(filter: store.filter) { pick(store.filter) }
                        }
                        page(layout)
                    }
                        .padding(.horizontal, store.filter == .posts ? NextPostsLayout(layout).margin : layout.margin)
                        .padding(.top, pick == nil ? layout.tabsBottom : layout.pickLineGap)
                        .padding(.bottom, 44)
                }
            }
            .scrollIndicators(.hidden)
            .modifier(NextHomeNoTopEdgeEffect())
            .refreshable { await store.load() }
            .onChange(of: store.scrollToTopRequests) {
                if reduceMotion {
                    reader.scrollTo(NextHomePageTop.id, anchor: .top)
                } else {
                    withAnimation(.smooth) { reader.scrollTo(NextHomePageTop.id, anchor: .top) }
                }
            }
        }
    }

    /// A spinner only before anything is known (no cached copy and no answer yet); once a page
    /// has shown cards, a reload keeps them until the new ones arrive.
    @ViewBuilder private func page(_ layout: NextHomeLayout) -> some View {
        switch store.phase {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 240)
        case let .failed(message):
            notice(message, action: "Try again") { Task { await store.load() } }
        case .loaded:
            // Laid out by the store when its data changed; reading it costs nothing.
            let elements = store.elements
            if store.filter == .all {
                // Zines friends sent, and, while Home is thin, the ways to fill it.
                let thin = store.nextCursor == nil && store.saves.count < NextHomeStarter.threshold
                VStack(alignment: .leading, spacing: 0) {
                    NextReceivedZinesRail(layout: layout)
                    VStack(alignment: .leading, spacing: layout.blockGap) {
                        if !elements.isEmpty { feed(elements, layout: layout) }
                        if thin {
                            NextHomeStarter(
                                saves: store.saves.count, hasEdition: store.home?.editionId != nil,
                                reload: { await store.load() })
                        }
                    }
                }
            } else if elements.isEmpty {
                notice(store.options.emptyMessage)
            } else {
                feed(elements, layout: layout)
            }
        }
    }

    /// The page's elements, read only from what the store has loaded: with an edition, Home's
    /// sections and then the rest of the saves; without one, blocks with the rails between them.
    private func feed(_ elements: [NextHomeElement], layout: NextHomeLayout) -> some View {
        // The Posts page sets its own gaps.
        LazyVStack(alignment: .leading, spacing: store.filter == .posts ? 0 : layout.blockGap) {
            if store.filter == .all {
                // People lately sits a little way down the page, after Home's first two elements
                // (Erik, 19 Dec 2026: a few standouts sprinkled into Home).
                let split = min(2, elements.count)
                NextHomeElementsView(
                    elements: Array(elements.prefix(split)), layout: layout, transition: transition,
                    page: store.filter, open: open.callAsFunction)
                NextPeopleLatelyHome(layout: layout)
                NextHomeElementsView(
                    elements: Array(elements.dropFirst(split)), layout: layout, transition: transition,
                    page: store.filter, open: open.callAsFunction)
            } else if store.filter == .books {
                NextHomeBooks(
                    sections: NextHomeBookSection.sections(store.saves, options: store.options),
                    grid: NextBookGrid(width: layout.pageWidth), transition: transition, open: open.callAsFunction)
            } else if store.filter == .posts {
                NextHomePosts(
                    sections: NextPostsPage.sections(store.saves, options: store.options),
                    layout: NextPostsLayout(layout), transition: transition, open: open.callAsFunction)
            } else {
                NextHomeElementsView(
                    elements: elements, layout: layout, transition: transition, page: store.filter,
                    open: open.callAsFunction)
            }
            more
        }
        // A fresh copy that differs from the one shown (the cached page refreshed, a finished card
        // gone) moves into place briefly instead of jumping. Ids are stable, so nothing is re-made.
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: store.layoutRevision)
        .environment(\.nextHomeShownScope, NextHomeShownScope(
            surface: "home", editionId: store.filter == .all ? store.home?.editionId : nil,
            fallbackSection: store.filter == .all ? "Saves" : store.filter.title))
        // Books and posts are not drawn as cards; they load their own pictures.
        .nextHomePicturePrefetch(
            store.filter, elements: [.books, .posts].contains(store.filter) ? [] : elements, layout: layout)
        .onAppear {
            // `-next-perf-log`: this page's first cards are drawn.
            let filter = store.filter
            NextPerf.afterNextFrame {
                if filter == .all { NextPerf.sinceLaunchOnce("launch.home.first-content") }
                NextPerf.complete("home.filter", part: "shown.\(filter)")
            }
        }
    }

    @ViewBuilder private var more: some View {
        if let error = store.loadMoreError {
            notice(error, action: "Try again") { Task { await store.loadMore() } }
        } else if store.nextCursor != nil {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 56)
                .onAppear { Task { await store.loadMore() } }
        }
    }

    private func notice(_ message: String, action: String? = nil, perform: @escaping () -> Void = {}) -> some View {
        VStack(spacing: 14) {
            Text(message)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ember.muted)
                .multilineTextAlignment(.center)
            if let action {
                Button(action, action: perform)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .padding(.horizontal, 18)
                    .frame(height: 44)
                    .background(Ember.bubble, in: .capsule)
                    .buttonStyle(.zineHaptic)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }
}

extension NextContentFilter {
    var title: String {
        switch self {
        case .all: "All"
        case .articles: "Articles"
        case .videos: "Videos"
        case .podcasts: "Podcasts"
        case .posts: "Posts"
        case .books: "Books"
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .articles: "doc.text"
        case .videos: "play"
        case .podcasts: "headphones"
        case .posts: "text.bubble"
        case .books: "book.closed"
        }
    }
}
