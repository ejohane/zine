import SwiftUI

/// The creator page (docs/design/creator-library/SPEC.md, "Creator page"), laid out as the
/// bookmark page: a hero (their picture enlarged and blurred, bleeding in from the edges and
/// colouring the page, the sharp picture, name, kind and counts, one row of controls) beside the
/// list of their items (New, Saved, Finished), then full width Topics, Information and other
/// creators on their top topic. Two columns on the opened Duo; a phone or the closed Duo stacks
/// them. The page is always tinted (dark, white words), as the tinted bookmark page.
struct NextCreatorView: View {
    let name: String
    let seed: NextCreatorRecord?
    let imageURL: String?
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var store: NextCreatorStore
    @State private var tint: NextPageTint.Color?
    @State private var searching = false
    @State private var appearedAt: Date?
    /// Whether the hero has scrolled out from under the bars: only then does the system's soft
    /// scroll edge come back.
    @State private var pastHero = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
#if DEBUG
    /// `-next-creator-scroll <points>`: where the page scrolls to once open, for screenshots.
    @State private var debugPosition = ScrollPosition()
#endif

    /// `seed`: the record when the opener already has it (Library's Creators rail); `imageURL`: the
    /// creator's picture when the opener knows only that (the bookmark page's creator line), so
    /// the hero and page colour show at the first frame.
    init(name: String, seed: NextCreatorRecord? = nil, imageURL: String? = nil, client: NextAPIClient, cache: NextItemCache? = nil) {
        self.name = name
        self.seed = seed
        self.imageURL = imageURL
        self.client = client
        self.cache = cache
        let store = NextCreatorStore(name: name, seed: seed, imageURL: imageURL, client: client, cache: cache)
        _store = State(initialValue: store)
        _tint = State(initialValue: Self.tintSource(store.record).flatMap(NextBookmarkTintReader.cached))
    }

    /// The picture the page takes its colour from.
    static func tintSource(_ record: NextCreatorRecord?) -> URL? {
        NextBookmarkView.https(record?.imageUrl)
    }

    private var tintSource: URL? { Self.tintSource(store.record) }

    /// Their picture's colour; without a picture (once that is known), their monogram's.
    private var palette: NextBookmarkPalette {
        if let record = store.record, tintSource == nil, store.phase == .loaded || seed != nil {
            return NextBookmarkPalette(mode: .tinted(NextLibraryText.monogramTint(for: record.name)))
        }
        return NextBookmarkPalette(mode: .tinted(tint ?? NextPageTint.neutral))
    }

    var body: some View {
        let palette = palette
        GeometryReader { proxy in
            ScrollView {
                page(width: proxy.size.width, insets: proxy.safeAreaInsets, palette: palette)
            }
            .scrollIndicators(.hidden)
            // The hero's picture draws on past the page's sides, under the system's controls.
            .scrollClipDisabled()
#if DEBUG
            .scrollPosition($debugPosition)
            .task {
                guard let points = NextHomeDebugDriver.argument("-next-creator-scroll").flatMap(Double.init) else { return }
                try? await Task.sleep(for: .seconds(2.5))
                debugPosition.scrollTo(y: points)
            }
#endif
            .refreshable { await store.load() }
            .ignoresSafeArea(.container, edges: .top)
            .modifier(NextCreatorTopEdgeEffect(hidden: !pastHero))
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 8
            } action: { _, past in
                pastHero = past
            }
        }
        .background(palette.canvas.ignoresSafeArea())
        .modifier(NextCreatorBarBackground())
        .foregroundStyle(palette.ink)
        .environment(\.colorScheme, .dark)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        // After `.toolbar`, so Share and More are in the page's ink, not the tab's orange.
        .tint(palette.ink)
        .sheet(isPresented: $searching) {
            NextCreatorSearchSheet(store: store, client: client)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("next-creator-page")
        .nextScreen("creator")
        .task { await store.load() }
        .task(id: tintSource) { await loadTint(tintSource) }
        .onAppear { if appearedAt == nil { appearedAt = Date() } }
    }

    @ViewBuilder private func page(width: CGFloat, insets: EdgeInsets, palette: NextBookmarkPalette) -> some View {
        let metrics = NextBookmarkMetrics(
            width: width, topInset: insets.top, bleedLeading: insets.leading, bleedTrailing: insets.trailing)
        switch store.phase {
        case .gone:
            message("Nothing from \(name) is in your Zine any more.", palette: palette, metrics: metrics)
        case let .failed(text):
            message(text, palette: palette, metrics: metrics, retry: true)
        default:
            if let page = store.page {
                content(page, metrics: metrics, palette: palette)
            } else {
                message("Opening \(name)…", palette: palette, metrics: metrics)
            }
        }
    }

    private func content(_ page: NextCreatorPage, metrics: NextBookmarkMetrics, palette: NextBookmarkPalette) -> some View {
        let hero = NextCreatorHero(
            store: store, page: page, palette: palette, metrics: metrics, client: client, searching: $searching)
        let list = NextCreatorItemList(store: store, page: page, client: client, palette: palette, metrics: metrics)
        return VStack(alignment: .leading, spacing: 0) {
            Group {
                if metrics.twoColumns {
                    HStack(alignment: .top, spacing: 0) {
                        hero.frame(width: metrics.heroWidth, alignment: .top)
                        list
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(.leading, metrics.columnGap / 2)
                            .padding(.trailing, metrics.trailing)
                            .padding(.top, metrics.topInset + 20)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 64) {
                        hero
                        list
                            .padding(.leading, metrics.leading)
                            .padding(.trailing, metrics.trailing)
                    }
                }
            }
            .padding(.bottom, metrics.twoColumns ? 72 : 48)

            NextCreatorHosts(creator: page.record.name, client: client, cache: cache, palette: palette)
                .padding(.leading, metrics.leading)
                .padding(.trailing, metrics.trailing)

            if store.listsLoaded {
                NextCreatorLower(store: store, page: page, client: client, palette: palette, metrics: metrics)
                    .padding(.bottom, 80)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: store.listsLoaded)
    }

    // MARK: Toolbar

    /// Share and More as ordinary trailing bar items, as on the bookmark page; the system back
    /// button stays.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if let page = store.page {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let url = page.record.url.flatMap(URL.init(string:)) {
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("next-creator-share")
                }
                Menu {
                    NextCreatorMenuItems(record: page.record, page: page, store: store, searching: $searching)
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .accessibilityIdentifier("next-creator-toolbar-more")
            }
        }
    }

    private func message(
        _ text: String, palette: NextBookmarkPalette, metrics: NextBookmarkMetrics, retry: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(retry ? palette.ink : palette.muted)
            if retry {
                NextBookmarkOutlineButton(title: "Try again", palette: palette) {
                    Task { await store.load() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, metrics.leading)
        .padding(.trailing, metrics.trailing)
        .padding(.top, metrics.topInset + 22)
    }

    private func loadTint(_ url: URL?) async {
        guard let url else { return }
        if let known = NextBookmarkTintReader.cached(url) {
            tint = known
            return
        }
        guard let value = await NextBookmarkTintReader.tint(for: url), !Task.isCancelled else { return }
        let early = appearedAt.map { Date().timeIntervalSince($0) < 0.35 } ?? true
        withAnimation(reduceMotion ? nil : .easeInOut(duration: early ? 0.15 : 0.4)) { tint = value }
    }
}

/// Opens the creator page from anywhere a creator is shown, with the app's new API client (from
/// the environment unless given). The creator's picture, when known, starts its colour early.
/// "Hosted by": the people who host this show (docs/people.md), each opening their person page.
/// Nothing shows until a host is known, and nothing when the show has none.
private struct NextCreatorHosts: View {
    let creator: String
    let client: NextAPIClient
    let cache: NextItemCache?
    let palette: NextBookmarkPalette

    @State private var hosts: [NextPersonSummary] = []

    var body: some View {
        Group {
            if !hosts.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Hosted by")
                        .font(.system(size: 13, weight: .semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(palette.muted)
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(hosts) { person in
                                NavigationLink {
                                    NextPersonView(id: person.id, name: person.name, client: client, cache: cache)
                                        .zinePushedDestinationChrome()
                                } label: {
                                    VStack(spacing: 6) {
                                        NextPersonAvatar(name: person.name, imageURL: person.imageUrl, side: 56)
                                        Text(person.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(palette.ink)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.center)
                                            .frame(width: 76)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("next-creator-host")
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
                .padding(.bottom, 48)
            }
        }
        .task(id: creator) {
            let people = (try? await client.people(making: creator)) ?? []
            hosts = people.filter { person in
                person.makes.contains { $0.creator == creator && $0.role == "host" }
            }
        }
    }
}

struct NextCreatorLink<Label: View>: View {
    let name: String
    var seed: NextCreatorRecord? = nil
    var imageURL: String? = nil
    var client: NextAPIClient? = nil
    @ViewBuilder let label: () -> Label

    @Environment(\.nextAPIClient) private var environmentClient
    @Environment(\.nextItemCache) private var cache

    var body: some View {
        if let client = client ?? environmentClient {
            NavigationLink {
                NextCreatorView(name: name, seed: seed, imageURL: imageURL, client: client, cache: cache)
                    .zineTabStackPage()
            } label: {
                label()
            }
            .buttonStyle(.nextBookmark)
            .simultaneousGesture(TapGesture().onEnded {
                NextBookmarkTintReader.prewarm(NextBookmarkView.https(seed?.imageUrl ?? imageURL))
            })
            .accessibilityHint("Opens \(name)'s page")
        } else {
            label()
        }
    }
}

/// Before iOS 26 the bar's own background is hidden so the hero runs under it; on iOS 26 the bar
/// is already clear (as `NextBookmarkView`).
private struct NextCreatorBarBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content.toolbarBackground(.hidden, for: .navigationBar)
        }
    }
}

/// The system's soft scroll edge at the top (iOS 26), hidden while the hero runs under the bars.
private struct NextCreatorTopEdgeEffect: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(hidden, for: .top)
        } else {
            content
        }
    }
}
