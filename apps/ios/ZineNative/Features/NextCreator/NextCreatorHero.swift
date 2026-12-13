import SwiftUI

// The creator page's hero: their picture enlarged and blurred, bleeding past the page's edges and
// fading into the page colour (read from the same picture), with the sharp picture on top (round
// for channels and accounts, a rounded square for shows and publications; a letter monogram when
// there is none), the name, a kind line with the platform's mark, the counts, one row of controls
// (a quiet circle, the one loud pill, a quiet circle) and a muted line about following.

struct NextCreatorHero: View {
    let store: NextCreatorStore
    let page: NextCreatorPage
    let palette: NextBookmarkPalette
    let metrics: NextBookmarkMetrics
    let client: NextAPIClient
    @Binding var searching: Bool

    @Environment(\.openURL) private var openURL

    private var record: NextCreatorRecord { page.record }
    private var imageURL: URL? { NextBookmarkView.https(record.imageUrl) }

    /// The sharp picture's side: show art and publications are a little larger than round avatars.
    private var avatarSide: CGFloat {
        switch (metrics.twoColumns, page.kind.roundAvatar) {
        case (false, true): 150
        case (false, false): 184
        case (true, true): 168
        case (true, false): 208
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: metrics.topInset + (metrics.twoColumns ? 64 : 4))
            NextCreatorAvatar(
                name: record.name, url: imageURL, side: avatarSide, round: page.kind.roundAvatar, palette: palette)
                .shadow(color: .black.opacity(0.28), radius: 24, y: 12)
                .padding(.bottom, 24)
            words
                .padding(.bottom, 24)
            controls
            note
                .padding(.top, 18)
        }
        .padding(.leading, metrics.leading)
        .padding(.trailing, metrics.twoColumns ? metrics.columnGap / 2 : metrics.trailing)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            NextCreatorBackdrop(
                name: record.name, url: imageURL, fadesTrailing: metrics.twoColumns, palette: palette)
                // Past the page's sides (under the system's controls), into the gap beside the
                // list on the opened Duo, and on below the words, where it fades.
                .padding(.leading, -metrics.bleedLeading)
                .padding(.trailing, metrics.twoColumns ? -metrics.columnGap / 2 : -metrics.bleedTrailing)
                .padding(.bottom, metrics.twoColumns ? -360 : -150)
        }
    }

    // MARK: Words

    private var words: some View {
        VStack(spacing: 6) {
            Text(record.name)
                .font(.system(size: metrics.twoColumns ? 30 : 27, weight: .semibold))
                .foregroundStyle(palette.ink)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                mark
                Text(page.kindLine(publication: store.publication))
                    .lineLimit(1)
            }
            .font(.system(size: 17))
            .foregroundStyle(palette.ink.opacity(0.9))
            .accessibilityElement(children: .combine)
            if record.counts.total > 0 || store.listsLoaded {
                Text(page.countsLine)
                    .font(.system(size: 15))
                    .foregroundStyle(palette.muted)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var mark: some View {
        let logo: ProviderLogo = switch page.mark {
        case let .asset(name): .asset(name)
        case let .symbol(name): .system(name)
        }
        return ProviderLogoView(logo: logo)
            .frame(width: 18, height: 18)
    }

    // MARK: Controls

    private var controls: some View {
        let controls = page.controls
        return HStack(spacing: metrics.isPhone ? 18 : 24) {
            side(controls.leading)
            pill(controls)
            side(controls.trailing)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func side(_ side: NextCreatorControls.Side) -> some View {
        switch side {
        case let .follow(following):
            NextBookmarkRoundButton(
                symbol: following ? "checkmark" : "plus", pressed: false, haptic: .heavy, palette: palette
            ) {
                Task { await store.toggleFollow() }
            }
            .accessibilityLabel(following ? "Following \(record.name). Unfollow" : "Follow \(record.name)")
            .accessibilityIdentifier("next-creator-follow")
        case .search:
            NextBookmarkRoundButton(symbol: "magnifyingglass", palette: palette) {
                searching = true
            }
            .accessibilityLabel("Search your saves from \(record.name)")
            .accessibilityIdentifier("next-creator-search")
        case .profile:
            NextBookmarkRoundButton(symbol: "arrow.up.right", palette: palette) {
                if let url = record.url.flatMap(URL.init(string:)) { openURL(url) }
            }
            .disabled(record.url == nil)
            .accessibilityLabel("Open \(record.name)'s profile")
            .accessibilityIdentifier("next-creator-profile")
        case .more:
            Menu {
                NextCreatorMenuItems(record: record, page: page, store: store, searching: $searching)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .frame(width: 47, height: 47)
                    .background(palette.bubble, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(ActionRowHapticButtonStyle())
            .accessibilityLabel("More")
            .accessibilityIdentifier("next-creator-more")
        }
    }

    @ViewBuilder private func pill(_ controls: NextCreatorControls) -> some View {
        let label = HStack(spacing: 10) {
            if let symbol = controls.pillSymbol {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium))
            }
            Text(controls.pillTitle)
                .font(.system(size: 17, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: metrics.isPhone ? 200 : 216, minHeight: 48)
        .foregroundStyle(palette.canvas)
        .background(Color.white, in: .capsule)
        .contentShape(.capsule)

        switch controls.pill {
        case .latest:
            if let latest = store.latest {
                NavigationLink {
                    NextBookmarkView(
                        itemID: latest.id, item: latest, client: client, cache: store.itemCache,
                        origin: NextOpenContext(surface: "creator", section: "Latest"))
                        .zineTabStackPage()
                } label: {
                    label
                }
                .buttonStyle(.nextBookmark)
                .layoutPriority(1)
                .accessibilityIdentifier("next-creator-latest")
            } else {
                label
                    .opacity(store.listsLoaded ? 0.5 : 1)
                    .layoutPriority(1)
                    .accessibilityAddTraits(.isButton)
            }
        case .profile:
            Button {
                if let url = record.url.flatMap(URL.init(string:)) { openURL(url) }
            } label: {
                label
            }
            .buttonStyle(.nextBookmark)
            .layoutPriority(1)
            .accessibilityIdentifier("next-creator-open-profile")
        }
    }

    @ViewBuilder private var note: some View {
        VStack(spacing: 10) {
            Text(page.followNote(publication: store.publication))
                .font(.system(size: 15))
                .foregroundStyle(palette.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)
            if let failure = store.failure {
                Text(failure)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if let notice = store.notice {
                Text(notice)
                    .font(.system(size: 14))
                    .foregroundStyle(palette.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// The items of the creator's "more" menus (the toolbar's, and the X account's circle).
struct NextCreatorMenuItems: View {
    let record: NextCreatorRecord
    let page: NextCreatorPage
    let store: NextCreatorStore
    @Binding var searching: Bool

    @Environment(\.openURL) private var openURL

    var body: some View {
        if let url = record.url.flatMap(URL.init(string:)) {
            Button {
                ActionRowHaptics.play()
                openURL(url)
            } label: {
                Label(page.kind == .account ? "Open on X" : "Open profile", systemImage: "arrow.up.right")
            }
            ShareLink(item: url) {
                Label("Share profile", systemImage: "square.and.arrow.up")
            }
        }
        Button {
            ActionRowHaptics.play()
            searching = true
        } label: {
            Label("Search saves", systemImage: "magnifyingglass")
        }
        if page.canFollow {
            Button {
                ActionRowHaptics.play(style: .heavy)
                Task { await store.toggleFollow() }
            } label: {
                if page.isFollowing {
                    Label("Unfollow", systemImage: "minus.circle")
                } else {
                    Label("Follow", systemImage: "plus.circle")
                }
            }
            .disabled(store.isFollowBusy)
        }
    }
}

/// A creator's picture, sharp: round or a rounded square; without one, their letter on a colour
/// worked out from their name.
struct NextCreatorAvatar: View {
    let name: String
    let url: URL?
    let side: CGFloat
    let round: Bool
    let palette: NextBookmarkPalette

    var body: some View {
        let shape = AnyShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: side * 0.08, style: .continuous)))
        Group {
            if let url {
                CachedRemoteImage(url: url, targetSize: CGSize(width: side, height: side)) {
                    palette.bubble
                }
            } else {
                NextCreatorMonogram(name: name, side: side)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay { shape.stroke(Color.white.opacity(0.12), lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

/// The letter on the creator's colour, a soft light from the top-left.
struct NextCreatorMonogram: View {
    let name: String
    let side: CGFloat

    var body: some View {
        let colour = NextBookmarkPalette.color(NextLibraryText.monogramColor(for: name))
        ZStack {
            colour
            LinearGradient(
                colors: [.white.opacity(0.22), .clear, .black.opacity(0.18)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(NextLibraryText.monogram(name))
                .font(.system(size: side * 0.46, weight: .semibold))
                .foregroundStyle(.white)
        }
    }
}

/// The picture, enlarged and blurred, edge to edge: no hard edge anywhere. It fades into the page
/// colour at its foot, and on the opened Duo also at its right edge beside the list. As the page
/// scrolls it drifts at about half the page's speed; pulled down, it stretches. Without a picture,
/// the monogram's colour does the same.
struct NextCreatorBackdrop: View {
    let name: String
    let url: URL?
    let fadesTrailing: Bool
    let palette: NextBookmarkPalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let moves = !reduceMotion
        Group {
            if let url {
                // A small decode, drawn large: blur costs no detail.
                CachedRemoteImage(url: url, targetSize: CGSize(width: 64, height: 64)) {
                    palette.bubble
                }
                .scaleEffect(1.35)
                .blur(radius: 46)
                .saturation(1.15)
                .overlay(Color.black.opacity(0.08))
            } else {
                let colour = NextBookmarkPalette.color(NextLibraryText.monogramColor(for: name))
                ZStack {
                    colour
                    RadialGradient(
                        colors: [.white.opacity(0.18), .clear], center: .init(x: 0.5, y: 0.25),
                        startRadius: 0, endRadius: 420)
                }
            }
        }
        .clipped()
        .mask { fade }
        .visualEffect { content, proxy in
            let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
            let pulled = max(0, y)
            let height = max(proxy.size.height, 1)
            return content
                .scaleEffect(moves && pulled > 0 ? 1 + pulled / height : 1, anchor: .bottom)
                .offset(y: moves && y < 0 ? -y * NextBookmarkBleedArtwork.drift : 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var fade: some View {
        let down = LinearGradient(
            stops: [
                .init(color: .black, location: 0), .init(color: .black, location: 0.42),
                .init(color: .black.opacity(0.55), location: 0.7), .init(color: .clear, location: 1),
            ],
            startPoint: .top, endPoint: .bottom)
        return Group {
            if fadesTrailing {
                down.mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0), .init(color: .black, location: 0.55),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .leading, endPoint: .trailing)
                }
            } else {
                down
            }
        }
    }
}
