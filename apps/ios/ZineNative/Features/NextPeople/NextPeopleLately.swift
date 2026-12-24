import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// People "Lately" (Erik, 19 Dec 2026, from `people-lately-mockups`): a plain timeline, newest
/// first, one card per thing with everyone on it, of where the people you follow and the people who keep turning up in your saves were
/// lately: guest spots, their own new things and shows that talked about them, found in your own
/// Inbox and saves and in public shows anyone follows. Yours opens its bookmark page; a public
/// one opens where it lives.

/// One row: a dot on the timeline, who and what happened, then the thing itself.
struct NextLatelyRow: View {
    let entry: NextLatelyEntry
    let client: NextAPIClient
    let cache: NextItemCache?
    /// Off on a person's own page, where the name would repeat on every row.
    var showsPerson = true
    var position = 0

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(entry.kind == "appeared" ? Ember.accent : Ember.muted.opacity(0.6))
                .frame(width: 9, height: 9)
                .padding(.top, showsPerson ? 7 : 5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                if showsPerson {
                    NavigationLink {
                        NextPersonView(id: entry.person.id, name: entry.person.name, client: client, cache: cache)
                            .zinePushedDestinationChrome()
                    } label: {
                        HStack(spacing: 8) {
                            avatars
                            headline
                        }
                    }
                    .buttonStyle(.nextBookmark)
                    .accessibilityHint("Opens \(entry.person.name)'s page")
                } else {
                    headline
                }
                thing
                if let quote = NextPeopleText.latelyQuote(entry) {
                    NextLatelyQuote(text: quote)
                }
            }
        }
        .padding(.bottom, 18)
    }

    /// Up to three faces, overlapping: everyone who shares the headline.
    private var avatars: some View {
        HStack(spacing: -7) {
            ForEach(Array(entry.alike.prefix(3).enumerated()), id: \.offset) { index, member in
                NextPersonAvatar(name: member.name, imageURL: member.imageUrl, side: 22)
                    .padding(1.5)
                    .background(Ember.canvas, in: .circle)
                    .zIndex(Double(3 - index))
            }
        }
    }

    /// "Robert Krulwich and Mark Rober came up on Johnny Harris · also Bo Martin".
    private var headline: some View {
        let verb = NextPeopleText.latelyVerb(entry)
        let names = NextPeopleText.latelyNames(entry.alike.map(\.name))
        let name = showsPerson ? Text(names).fontWeight(.semibold).foregroundStyle(Ember.ink) + Text(" ") : Text("")
        let also = showsPerson ? NextPeopleText.latelyAlso(entry) : nil
        return (name
            + Text(showsPerson ? verb : verb.prefix(1).uppercased() + verb.dropFirst())
                .foregroundStyle(entry.kind == "appeared" ? Ember.accentText : Ember.muted)
            + Text(" " + NextPeopleText.latelyPlace(entry)).foregroundStyle(Ember.ink)
            + Text(also.map { " · " + $0 } ?? "").foregroundStyle(Ember.muted))
            .font(.system(size: 14.5))
            .lineLimit(2)
            .multilineTextAlignment(.leading)
    }

    @ViewBuilder private var thing: some View {
        if let itemID = entry.itemId {
            NavigationLink {
                NextBookmarkView(
                    itemID: itemID, client: client, cache: cache,
                    origin: NextOpenContext(surface: "people", section: "Lately", position: position))
                    .zinePushedDestinationChrome()
            } label: {
                thingLabel
            }
            .buttonStyle(.nextBookmark)
        } else if let url = URL(string: entry.url) {
            Button { openURL(url) } label: { thingLabel }
                .buttonStyle(.nextBookmark)
                .accessibilityHint("Opens it where it lives")
        } else {
            thingLabel
        }
    }

    private var thingLabel: some View {
        HStack(alignment: .center, spacing: 12) {
            NextLatelyThumbnail(url: entry.imageUrl, name: entry.creator ?? entry.person.name, width: 96)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title ?? entry.creator ?? "Untitled")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                let meta = NextPeopleText.latelyMeta(entry)
                if !meta.isEmpty || entry.found == true {
                    NextFollowText.latelyMeta(meta, found: entry.found == true)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Ember.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}

/// What they said in it, set off by a thin accent rule.
struct NextLatelyQuote: View {
    let text: String
    var lines = 4

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1)
                .fill(ZineTheme.brandAccent.opacity(0.7))
                .frame(width: 2.5)
            Text(text)
                .font(.system(size: 14.5).italic())
                .foregroundStyle(ZineTheme.secondaryText)
                .lineLimit(lines)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Quote: \(text)")
    }
}

/// A 16:9 picture, or a quiet tile with the show's initial.
struct NextLatelyThumbnail: View {
    let url: String?
    let name: String
    let width: CGFloat

    var body: some View {
        let size = CGSize(width: width, height: (width * 9 / 16).rounded())
        VStack(alignment: .leading, spacing: 0) {
            if let url = NextBookmarkView.https(url) {
                CachedRemoteImage(url: url, targetSize: size) { placeholder }
            } else {
                placeholder
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: 8))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            NextPersonAvatar.colour(for: name).opacity(0.85)
            Text(NextPeopleText.initial(name))
                .font(.system(size: width * 0.22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
        }
    }
}

/// Lately rows under their day headings.
struct NextLatelyTimeline: View {
    let entries: [NextLatelyEntry]
    let client: NextAPIClient
    let cache: NextItemCache?
    var showsPerson = true
    var showsDays = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsDays {
                let days = NextPeopleText.latelyDays(entries)
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    Text(day.day)
                        .font(.system(size: 13, weight: .semibold))
                        .textCase(.uppercase)
                        .tracking(0.5)
                        .foregroundStyle(Ember.muted)
                        .padding(.top, 6)
                        .padding(.bottom, 12)
                        .accessibilityAddTraits(.isHeader)
                    rows(day.entries)
                }
            } else {
                rows(entries)
            }
        }
    }

    private func rows(_ list: [NextLatelyEntry]) -> some View {
        ForEach(list) { entry in
            NextLatelyRow(
                entry: entry, client: client, cache: cache, showsPerson: showsPerson,
                position: entries.firstIndex(of: entry) ?? 0)
        }
    }
}

/// The filter chips over a Lately list.
struct NextLatelyChips: View {
    @Binding var filter: NextLatelyFilter

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(NextLatelyFilter.allCases, id: \.self) { option in
                    Button { filter = option } label: {
                        Text(option.title)
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(option == filter ? Ember.canvas : Ember.ink)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(option == filter ? Ember.ink : Ember.bubble, in: .capsule)
                    }
                    .buttonStyle(.nextBookmark)
                    .accessibilityAddTraits(option == filter ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

/// The People tab's Lately section: chips and the newest few rows, then "See all".
struct NextPeopleLatelySection: View {
    let client: NextAPIClient
    let cache: NextItemCache?
    /// Bumped by the tab's pull to refresh.
    var reload = 0

    @State private var filter = NextLatelyFilter.all
    @State private var entries: [NextLatelyEntry]?
    @State private var rounds: [NextLatelyRound] = []
    @State private var more = false

    private static let shown = 6

    init(client: NextAPIClient, cache: NextItemCache?, reload: Int = 0) {
        self.client = client
        self.cache = cache
        self.reload = reload
        let kept = client.keptLately()
        _entries = State(initialValue: kept?.entries)
        _rounds = State(initialValue: kept?.rounds ?? [])
        _more = State(initialValue: kept?.nextCursor != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let entries, !(entries.isEmpty && rounds.isEmpty && filter == .all) {
                VStack(alignment: .leading, spacing: 0) {
                    NextLibrarySectionHeader(title: "Lately") {
                        Text("Last 2 weeks")
                            .font(.system(size: 15))
                            .foregroundStyle(Ember.muted)
                    }
                    Text("Where the people you follow and keep saving turned up")
                        .font(.system(size: 14.5))
                        .foregroundStyle(Ember.muted)
                        .padding(.top, 4)
                    NextLatelyChips(filter: $filter)
                        .padding(.top, 14)
                        .padding(.bottom, 12)
                    NextLatelyRoundsCards(rounds: rounds, client: client, cache: cache)
                    if entries.isEmpty && rounds.isEmpty {
                        Text("Nothing of this kind in the last two weeks.")
                            .font(.system(size: 15))
                            .foregroundStyle(Ember.muted)
                            .padding(.vertical, 12)
                    } else {
                        NextLatelyTimeline(entries: entries, client: client, cache: cache)
                    }
                    if more {
                        NavigationLink {
                            NextLatelyListView(client: client, cache: cache, initial: filter)
                                .zineTabStackPage()
                        } label: {
                            HStack(spacing: 6) {
                                Text("See all")
                                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                            }
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Ember.ink)
                            .padding(.horizontal, 16)
                            .frame(height: 40)
                            .background(Ember.bubble, in: .capsule)
                        }
                        .buttonStyle(.nextBookmark)
                    }
                }
                .padding(.top, 30)
                .accessibilityIdentifier("next-people-lately")
            }
        }
        .task(id: "\(filter.rawValue)-\(reload)") { await load() }
    }

    private func load() async {
        let page = filter == .all
            ? try? await client.peopleLatelyFirst(limit: Self.shown)
            : try? await client.peopleLately(filter: filter, limit: Self.shown)
        guard let page else { return }
        entries = page.entries
        rounds = page.rounds ?? []
        more = page.nextCursor != nil
    }
}

/// Every Lately entry, paged, with the filter chips.
struct NextLatelyListView: View {
    let client: NextAPIClient
    let cache: NextItemCache?
    var person: (id: String, name: String)?

    @State private var filter: NextLatelyFilter
    @State private var entries: [NextLatelyEntry] = []
    @State private var rounds: [NextLatelyRound] = []
    @State private var cursor: String?
    @State private var loaded = false

    init(client: NextAPIClient, cache: NextItemCache?, initial: NextLatelyFilter = .all, person: (id: String, name: String)? = nil) {
        self.client = client
        self.cache = cache
        self.person = person
        _filter = State(initialValue: initial)
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = NextHomeLayout(pageWidth: proxy.size.width)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(person.map { "\($0.name) lately" } ?? "Lately")
                        .font(NextLibraryStyle.pageTitle)
                        .foregroundStyle(Ember.ink)
                        .accessibilityAddTraits(.isHeader)
                    NextLatelyChips(filter: $filter)
                        .padding(.top, 16)
                        .padding(.bottom, 18)
                    NextLatelyRoundsCards(rounds: rounds, client: client, cache: cache)
                    if loaded && entries.isEmpty && rounds.isEmpty {
                        Text("Nothing of this kind in the last two weeks.")
                            .font(.system(size: 15))
                            .foregroundStyle(Ember.muted)
                    }
                    NextLatelyTimeline(entries: entries, client: client, cache: cache, showsPerson: person == nil)
                    if cursor != nil {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .onAppear { Task { await load(more: true) } }
                    }
                }
                .frame(maxWidth: proxy.size.width >= 588 ? 720 : .infinity, alignment: .topLeading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, layout.margin)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load(more: false) }
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Ember.ink)
        .task(id: filter) { await load(more: false) }
        .accessibilityIdentifier("next-people-lately-list")
    }

    private func load(more: Bool) async {
        guard let page = try? await client.peopleLately(
            filter: filter, person: person?.id, cursor: more ? cursor : nil) else { return }
        entries = more ? entries + page.entries.filter { new in !entries.contains { $0.id == new.id } } : page.entries
        if !more { rounds = page.rounds ?? [] }
        cursor = page.nextCursor
        loaded = true
    }
}

/// A person's page: their own Lately, newest few, as a short timeline above what they make.
struct NextPersonLatelySection: View {
    let personID: String
    let name: String
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var entries: [NextLatelyEntry] = []
    @State private var more = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !entries.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Lately")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Ember.ink.opacity(0.62))
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if more {
                            NavigationLink {
                                NextLatelyListView(client: client, cache: cache, person: (id: personID, name: name))
                                    .zineTabStackPage()
                            } label: {
                                Text("See all").font(.system(size: 15)).foregroundStyle(Ember.muted)
                            }
                            .buttonStyle(.nextBookmark)
                        } else {
                            Text("2 weeks").font(.system(size: 15)).foregroundStyle(Ember.muted)
                        }
                    }
                    NextLatelyTimeline(entries: entries, client: client, cache: cache, showsPerson: false, showsDays: false)
                }
                .padding(.bottom, 16)
            }
        }
        .task(id: personID) {
            guard let page = try? await client.peopleLately(person: personID, limit: 4, foldsRounds: false) else { return }
            entries = page.entries
            more = page.nextCursor != nil
        }
    }
}

/// Home's "People lately": at most three picks, two tiles side by side and one wide row.
struct NextPeopleLatelyHome: View {
    let layout: NextHomeLayout

    @State private var picks: [NextLatelyPick] = []
    @Environment(\.nextAPIClient) private var client
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !picks.isEmpty, let client {
                VStack(alignment: .leading, spacing: 14) {
                    Text("People lately")
                        .font(.system(size: layout.pageWidth <= 520 ? 22 : 26, weight: .bold))
                        .tracking(-0.04 * 26)
                        .foregroundStyle(Ember.ink)
                        .accessibilityAddTraits(.isHeader)
                    let tiles = Array(picks.filter { $0.kind != "talked" }.prefix(2))
                    if !tiles.isEmpty {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(tiles) { pick in open(pick, client: client) { tile(pick) } }
                            if tiles.count == 1 { Color.clear.frame(maxWidth: .infinity) }
                        }
                    }
                    ForEach(picks.filter { !tiles.contains($0) }) { pick in open(pick, client: client) { wide(pick) } }
                }
                .accessibilityIdentifier("home-people-lately")
            }
        }
        .task {
            guard let client else { return }
            picks = (try? await client.peopleLatelyPicks()) ?? []
        }
    }

    /// A pick opens its bookmark page when it is yours, the person's page when shows talked about
    /// them, and otherwise where it lives.
    @ViewBuilder private func open<Label: View>(
        _ pick: NextLatelyPick, client: NextAPIClient, @ViewBuilder label: () -> Label
    ) -> some View {
        let entry = pick.entry
        if pick.kind == "talked" {
            NavigationLink {
                NextPersonView(id: entry.person.id, name: entry.person.name, client: client, cache: nil)
                    .zinePushedDestinationChrome()
            } label: { label() }
                .buttonStyle(.nextBookmark)
        } else if let itemID = entry.itemId {
            NavigationLink {
                NextBookmarkView(
                    itemID: itemID, client: client,
                    origin: NextOpenContext(surface: "home", section: "People lately"))
                    .zinePushedDestinationChrome()
            } label: { label() }
                .buttonStyle(.nextBookmark)
        } else if let url = URL(string: entry.url) {
            Button { openURL(url) } label: { label() }
                .buttonStyle(.nextBookmark)
        }
    }

    private func tile(_ pick: NextLatelyPick) -> some View {
        let entry = pick.entry
        return VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let url = NextBookmarkView.https(entry.imageUrl) {
                        CachedRemoteImage(url: url, targetSize: CGSize(width: 320, height: 180)) {
                            NextPersonAvatar.colour(for: entry.creator ?? entry.person.name)
                        }
                    } else {
                        NextPersonAvatar.colour(for: entry.creator ?? entry.person.name)
                    }
                }
                .clipped()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    NextPersonAvatar(name: entry.person.name, imageURL: entry.person.imageUrl, side: 22)
                    Text(entry.person.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(1)
                }
                Text(entry.title ?? NextPeopleText.pickLine(pick))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                if let quote = NextPeopleText.latelyQuote(entry) {
                    NextLatelyQuote(text: quote, lines: 3)
                }
                Text(NextPeopleText.pickLine(pick))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Ember.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Ember.bubble, in: .rect(cornerRadius: 16))
        .clipShape(.rect(cornerRadius: 16))
        .contentShape(.rect)
    }

    private func wide(_ pick: NextLatelyPick) -> some View {
        let entry = pick.entry
        return HStack(spacing: 12) {
            NextPersonAvatar(name: entry.person.name, imageURL: entry.person.imageUrl, side: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(pick.kind == "talked" ? "\(entry.person.name), all over your shows" : entry.person.name)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(NextPeopleText.pickLine(pick))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Ember.muted)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Ember.muted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Ember.bubble, in: .rect(cornerRadius: 16))
        .contentShape(.rect)
    }
}
