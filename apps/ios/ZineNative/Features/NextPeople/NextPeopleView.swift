import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// The People tab (Erik, 10 Dec 2026, from `people-mockups`): three sections, people only.
///
/// - Inner circle: the people you swapped zines with (a personal link someone opened joins you),
///   with what passed between you. Empty, it is the nudge to send a zine.
/// - Following: the people behind your subscriptions (a show with three hosts is three people).
/// - Network: everyone else behind your saves.
///
/// One column on a phone and on the opened Duo held upright; turned sideways, the circle sits on
/// the left and Following and Network on the right.
struct NextPeopleView: View {
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var overview: NextPeopleOverview?
    @State private var failure: String?
    @State private var zines: [NextZineSummary] = []
    @State private var shareItem: NextZineShareItem?
    @State private var openZineCode: NextZineLinkRequest?
    @State private var sendFailure: String?
    @State private var showsNoZines = false
    @State private var showsSources = false
    @State private var latelyReload = 0

    /// Opens on what People showed last; `load` refreshes behind it.
    init(client: NextAPIClient, cache: NextItemCache?) {
        self.client = client
        self.cache = cache
        _overview = State(initialValue: client.keptPeople())
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let layout = NextHomeLayout(pageWidth: width)
            // Two columns only on a wide page held sideways, as the bookmark and creator pages.
            let sideways = width >= 588 && width > proxy.size.height
            ScrollView {
                Group {
                    if sideways {
                        HStack(alignment: .top, spacing: 40) {
                            VStack(alignment: .leading, spacing: 0) {
                                title
                                circleSection(tile: 80)
                            }
                            .frame(width: min(460, (width - 2 * layout.margin) * 0.45), alignment: .topLeading)
                            VStack(alignment: .leading, spacing: 0) {
                                NextPeopleLatelySection(client: client, cache: cache, reload: latelyReload)
                                    .padding(.top, 22)
                                followingSection.padding(.top, 52)
                                NextPeopleSuggestionsSection(client: client, cache: cache, reload: latelyReload)
                                networkSection(columns: 4)
                                progressFooter
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    } else {
                        // Held upright, a wide page keeps its rows to a reading width.
                        VStack(alignment: .leading, spacing: 0) {
                            title
                            NextPeopleLatelySection(client: client, cache: cache, reload: latelyReload)
                            circleSection(tile: width >= 588 ? 96 : 76)
                            followingSection
                            NextPeopleSuggestionsSection(client: client, cache: cache, reload: latelyReload)
                            networkSection(columns: width >= 588 ? 6 : 4)
                            progressFooter
                        }
                        .frame(maxWidth: width >= 588 ? 760 : .infinity, alignment: .topLeading)
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, layout.margin)
                .padding(.top, proxy.safeAreaInsets.top >= NextHomeLayout.statusBarMin ? 8 : 24)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .refreshable {
                latelyReload += 1
                // In its own task: the redraw `latelyReload` causes cancels this one, and its requests.
                await Task { await load() }.value
            }
            .modifier(NextHomeNoTopEdgeEffect())
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 0).background { NextHomeTopFade() }
            }
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationDestination(for: NextPersonRoute.self) { route in
            NextPersonView(id: route.id, name: route.name, client: client, cache: cache)
                .zineTabStackPage()
        }
        .navigationDestination(for: NextPeopleSection.self) { section in
            NextPeopleListView(section: section, client: client)
                .zineTabStackPage()
        }
        .sheet(item: $shareItem) { item in
            NextZineActivityView(item: item)
        }
        .sheet(isPresented: $showsSources, onDismiss: { Task { await load() } }) {
            NextSourcesSheet(client: client)
        }
        .fullScreenCover(item: $openZineCode) { request in
            NextZineReaderView(code: request.code, client: client, saved: {})
        }
        .alert("Couldn't make a link", isPresented: Binding(get: { sendFailure != nil }, set: { if !$0 { sendFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(sendFailure ?? "")
        }
        .alert("Make a zine first", isPresented: $showsNoZines) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Publish one from Library's Zines shelf, then send it to someone from here.")
        }
        .task { await load() }
        .accessibilityIdentifier("next-people-page")
    }

    private func load() async {
        do {
            async let people = client.people()
            async let mine = client.zines()
            overview = try await people
            zines = ((try? await mine)?.zines ?? []).filter { $0.published != nil }
            failure = nil
        } catch {
            if overview == nil { failure = NextAPIClient.describe(error) }
        }
    }

    // MARK: Title

    private var title: some View {
        HStack(spacing: 10) {
            Text("People")
                .font(NextLibraryStyle.pageTitle)
                .foregroundStyle(Ember.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            sendMenu {
                Image(systemName: "paperplane")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .frame(width: 44, height: 44)
                    .background(Ember.bubble, in: .circle)
                    .frame(width: NextHomeLayout.tabHeight, height: NextHomeLayout.tabHeight)
                    .contentShape(.circle)
            }
            .accessibilityLabel("Send a zine")
        }
        .frame(minHeight: NextHomeLayout.tabHeight)
    }

    /// Sends one of your published zines by a new personal link: whoever opens it joins your circle.
    @ViewBuilder private func sendMenu<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        if zines.isEmpty {
            Button { showsNoZines = true } label: { label() }
                .buttonStyle(.nextBookmark)
        } else {
            Menu {
                Section("Send a personal link to") {
                    ForEach(zines) { zine in
                        Button(zine.title) { send(zine) }
                    }
                }
            } label: {
                label()
            }
            .buttonStyle(.nextBookmark)
        }
    }

    private func send(_ zine: NextZineSummary) {
        Task {
            do {
                let invite = try await client.zineInvite(id: zine.id)
                guard let url = URL(string: invite.url) else { return }
                shareItem = NextZineShareItem(url: url, message: "I made you a zine: \(zine.title)")
            } catch {
                sendFailure = NextAPIClient.describe(error)
            }
        }
    }

    // MARK: Inner circle

    @ViewBuilder private func circleSection(tile: CGFloat) -> some View {
        let circle = overview?.circle
        VStack(alignment: .leading, spacing: 14) {
            NextLibrarySectionHeader(title: "Inner circle") {
                if let count = circle?.members.count, count > 0 {
                    Text("\(count)").font(.system(size: 16)).foregroundStyle(Ember.muted)
                }
            }
            if let failure, overview == nil {
                Text("People didn't load. \(failure)")
                    .font(.system(size: 15))
                    .foregroundStyle(Ember.muted)
                Button("Try again") { Task { await load() } }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Ember.accentText)
            } else if let circle, circle.members.isEmpty {
                nudge
            } else if let circle {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(circle.members) { member in
                            NextCircleTile(member: member, side: tile)
                        }
                        sendMenu {
                            VStack(spacing: 8) {
                                Image(systemName: "newspaper")
                                    .font(.system(size: tile * 0.3))
                                    .foregroundStyle(Ember.muted)
                                    .frame(width: tile, height: tile)
                                    .overlay(Circle().strokeBorder(Ember.outline, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])))
                                Text("Send one")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Ember.muted)
                            }
                            .frame(width: tile + 4)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                VStack(spacing: 0) {
                    ForEach(circle.activity.prefix(3)) { row in
                        NextCircleActivityRow(row: row) {
                            if let code = row.code { openZineCode = NextZineLinkRequest(code: code) }
                        }
                    }
                }
            } else {
                NextPeoplePlaceholder(height: tile + 40)
            }
        }
        .padding(.top, 22)
    }

    private var nudge: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your circle starts with a zine")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Ember.ink)
            Text("Send someone a personal link. When they open it, you're in each other's circle, and what you share goes both ways.")
                .font(.system(size: 15))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
            sendMenu {
                HStack(spacing: 9) {
                    Image(systemName: "newspaper").font(.system(size: 16, weight: .semibold))
                    Text("Send a zine").font(.system(size: 16, weight: .semibold))
                }
                .foregroundStyle(Ember.canvas)
                .padding(.horizontal, 18)
                .frame(height: 44)
                .background(Ember.ink, in: .capsule)
            }
            .padding(.top, 8)
            .accessibilityIdentifier("people-send-zine")
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ember.bubble, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: Following and Network

    @ViewBuilder private var followingSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            NextLibrarySectionHeader(title: "Following") {
                if let total = overview?.following.total, total > (overview?.following.people.count ?? 0) {
                    NavigationLink(value: NextPeopleSection.following) {
                        NextLibrarySeeAllLabel(text: "See all \(total)")
                    }
                    .buttonStyle(.nextBookmark)
                }
            }
            Text("The people behind your subscriptions")
                .font(.system(size: 15))
                .foregroundStyle(Ember.muted)
                .padding(.bottom, 6)
            if let people = overview?.following.people {
                if people.isEmpty {
                    Text("Follow a channel, show or blog and the people behind it show up here.")
                        .font(.system(size: 15))
                        .foregroundStyle(Ember.muted)
                        .padding(.vertical, 8)
                    NextBookmarkOutlineButton(title: "Follow podcasts and channels", palette: NextLibraryStyle.palette) {
                        showsSources = true
                    }
                    .accessibilityIdentifier("people-follow-sources")
                }
                ForEach(Array(people.prefix(6).enumerated()), id: \.element.id) { index, person in
                    NextPersonRow(person: person, showsRule: index < min(people.count, 6) - 1)
                }
            } else if failure == nil {
                NextPeoplePlaceholder(height: 180)
            }
        }
        .padding(.top, 36)
    }

    /// Behind the scenes: how far Claude has got checking your shows and finding people's socials.
    @ViewBuilder private var progressFooter: some View {
        if let status = overview?.status, status.sources.total > 0 {
            VStack(alignment: .leading, spacing: 4) {
                Text("Behind the scenes")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Ember.muted)
                Text(NextPeopleText.progress(status))
                    .font(.system(size: 13))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 36)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("people-progress")
        }
    }

    @ViewBuilder private func networkSection(columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            NextLibrarySectionHeader(title: "Network") {
                if let total = overview?.network.total, total > (overview?.network.people.count ?? 0) {
                    NavigationLink(value: NextPeopleSection.network) {
                        NextLibrarySeeAllLabel(text: "See all \(total)")
                    }
                    .buttonStyle(.nextBookmark)
                }
            }
            Text("People in your saves you don't follow")
                .font(.system(size: 15))
                .foregroundStyle(Ember.muted)
                .padding(.bottom, 12)
            if let people = overview?.network.people {
                let grid = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: columns)
                LazyVGrid(columns: grid, alignment: .leading, spacing: 18) {
                    ForEach(people.prefix(columns * 2)) { person in
                        NextPersonTile(person: person)
                    }
                }
            } else if failure == nil {
                NextPeoplePlaceholder(height: 120)
            }
        }
        .padding(.top, 36)
    }
}

/// A person page, pushed on the People tab's stack (or any stack that declares it).
struct NextPersonRoute: Hashable {
    let id: String
    let name: String
}

// MARK: Pieces

/// A person's round picture, or their initial on a quiet disc.
struct NextPersonAvatar: View {
    let name: String
    let imageURL: String?
    let side: CGFloat

    var body: some View {
        Group {
            if let url = NextBookmarkView.https(imageURL) {
                CachedRemoteImage(url: url, targetSize: CGSize(width: side, height: side)) {
                    monogram
                }
            } else {
                monogram
            }
        }
        .frame(width: side, height: side)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }

    private var monogram: some View {
        ZStack {
            Circle().fill(NextPersonAvatar.colour(for: name))
            Text(NextPeopleText.initial(name))
                .font(.system(size: side * 0.4, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
        }
    }

    /// A steady colour per name, from Home's artwork range.
    static func colour(for name: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.84, green: 0.38, blue: 0.20), Color(red: 0.18, green: 0.42, blue: 0.50),
            Color(red: 0.63, green: 0.48, blue: 0.16), Color(red: 0.43, green: 0.23, blue: 0.37),
            Color(red: 0.27, green: 0.31, blue: 0.54), Color(red: 0.31, green: 0.54, blue: 0.23),
            Color(red: 0.54, green: 0.23, blue: 0.18),
        ]
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[sum % palette.count]
    }
}

private struct NextCircleTile: View {
    let member: NextCircleMember
    let side: CGFloat

    var body: some View {
        VStack(spacing: 8) {
            NextPersonAvatar(name: member.shownName, imageURL: nil, side: side)
            VStack(spacing: 2) {
                Text(member.shownName)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(1)
                Text(NextPeopleText.memberLine(member))
                    .font(.system(size: 13))
                    .foregroundStyle(Ember.muted)
                    .lineLimit(1)
            }
        }
        .frame(width: side + 4)
        .accessibilityElement(children: .combine)
    }
}

private struct NextCircleActivityRow: View {
    let row: NextCircleActivity
    let open: () -> Void

    var body: some View {
        let words = NextPeopleText.activity(row)
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                NextPersonAvatar(name: words.who, imageURL: nil, side: 30)
                VStack(alignment: .leading, spacing: 3) {
                    (Text(words.who).fontWeight(.semibold).foregroundStyle(Ember.ink)
                        + Text(" \(words.verb) ").foregroundStyle(Ember.muted)
                        + Text(row.zineTitle).fontWeight(.semibold).foregroundStyle(Ember.ink))
                        .font(.system(size: 15))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(NextPeopleText.ago(row.at))
                        .font(.system(size: 13))
                        .foregroundStyle(Ember.muted)
                }
                Spacer(minLength: 8)
                if row.code != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Ember.muted)
                        .padding(.top, 4)
                }
            }
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .disabled(row.code == nil)
        .overlay(alignment: .bottom) { Rectangle().fill(Ember.line).frame(height: 1) }
    }
}

/// A Following row: picture, name, what they make with its platform marks, and "2 new".
struct NextPersonRow: View {
    let person: NextPersonSummary
    var showsRule = true

    var body: some View {
        NavigationLink(value: NextPersonRoute(id: person.id, name: person.name)) {
            HStack(spacing: 14) {
                NextPersonAvatar(name: person.name, imageURL: person.imageUrl, side: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(person.name)
                        .font(.system(size: 17))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        ForEach(Array(Set(person.makes.compactMap(\.platform))).sorted(), id: \.self) { platform in
                            NextPlatformMark(platform: platform, size: 14)
                        }
                        Text(person.makesLine)
                            .lineLimit(1)
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(Ember.muted)
                }
                Spacer(minLength: 8)
                if person.newCount > 0 {
                    Text("\(person.newCount) new")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Ember.accentText)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Ember.muted)
            }
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .overlay(alignment: .bottom) {
            if showsRule { Rectangle().fill(Ember.line).frame(height: 1).padding(.leading, 62) }
        }
        .accessibilityHint("Opens \(person.name)'s page")
    }
}

/// A Network tile: picture, name and how often they turn up in your saves.
private struct NextPersonTile: View {
    let person: NextPersonSummary

    var body: some View {
        NavigationLink(value: NextPersonRoute(id: person.id, name: person.name)) {
            VStack(spacing: 8) {
                NextPersonAvatar(name: person.name, imageURL: person.imageUrl, side: 72)
                VStack(spacing: 2) {
                    Text(person.name)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(1)
                    Text(person.total == 1 ? "In 1 save" : "In \(person.total) saves")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Ember.muted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
    }
}

/// A platform's small mark, in the page's ink.
struct NextPlatformMark: View {
    let platform: String
    var size: CGFloat = 14

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.9, weight: .semibold))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch platform {
        case "youtube": "play.rectangle.fill"
        case "spotify": "headphones.circle.fill"
        case "x": "xmark"
        case "substack": "envelope.fill"
        case "instagram": "camera"
        case "threads": "at"
        case "linkedin": "briefcase.fill"
        case "tiktok": "music.note"
        case "bluesky": "cloud.fill"
        case "mastodon": "bubble.left.and.bubble.right.fill"
        case "blog": "globe"
        default: "doc.text.fill"
        }
    }
}

private struct NextPeoplePlaceholder: View {
    let height: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Ember.bubble)
            .frame(height: height)
            .accessibilityHidden(true)
    }
}

// MARK: See all

/// Every person in Following or Network, paged.
struct NextPeopleListView: View {
    let section: NextPeopleSection
    let client: NextAPIClient

    @State private var people: [NextPersonSummary] = []
    @State private var cursor: String?
    @State private var loaded = false
    @State private var isLoading = false
    @State private var failure: String?

    var body: some View {
        GeometryReader { proxy in
            let margin = NextHomeLayout(pageWidth: proxy.size.width).margin
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(people) { person in
                        NextPersonRow(person: person)
                            .onAppear { if person.id == people.last?.id { Task { await loadMore() } } }
                    }
                    if let failure {
                        Text(failure).font(.system(size: 15)).foregroundStyle(Ember.muted).padding(.vertical, 20)
                    } else if loaded && people.isEmpty {
                        Text("No one here yet.").font(.system(size: 15)).foregroundStyle(Ember.muted).padding(.vertical, 20)
                    }
                }
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, margin)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationTitle(section.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbarVisibility(.visible, for: .navigationBar)
        .zinePushedDestinationChrome()
        .task { if !loaded { await loadMore() } }
    }

    private func loadMore() async {
        guard !isLoading, !loaded || cursor != nil else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await client.people(section: section, cursor: cursor)
            people += page.people
            cursor = page.nextCursor
            loaded = true
            failure = nil
        } catch {
            failure = NextAPIClient.describe(error)
        }
    }
}
