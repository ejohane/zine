import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// A person (Erik, 10 Dec 2026, `people-mockups`): built on the creator page. Their picture
/// blurred behind the hero, the name, what they are ("Person · 2 shows") and counts; then what
/// they make, each opening its own creator page; their socials, found in show notes; and their
/// latest things in your library. One column on a phone and on the opened Duo held upright; turned
/// sideways, the hero and socials sit on the left and their work on the right.
struct NextPersonView: View {
    let id: String
    let name: String
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var currentID: String
    @State private var detail: NextPersonDetail?
    @State private var items: [NextItem] = []
    /// The saves that name them, newest first.
    @State private var namedIn: [NextItem] = []
    /// What `items` and `namedIn` were last read for.
    @State private var itemsFor: ItemsKey?
    @State private var failure: String?
    @State private var editing = false
    @State private var hidden = false
    @State private var lookingAgain = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    init(id: String, name: String, client: NextAPIClient, cache: NextItemCache?) {
        self.id = id
        self.name = name
        self.client = client
        self.cache = cache
        // Opens on their page as last seen; `load` refreshes behind it.
        let kept = client.keptPerson(id: id)
        _currentID = State(initialValue: kept?.person?.id ?? id)
        _detail = State(initialValue: kept?.person == nil ? nil : kept)
    }

    private let palette = NextLibraryStyle.palette

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let sideways = width >= 588 && width > proxy.size.height
            let margin = NextHomeLayout(pageWidth: width).margin
            ScrollView {
                if let person = detail?.person {
                    if sideways {
                        HStack(alignment: .top, spacing: 40) {
                            VStack(spacing: 0) {
                                hero(person, avatar: 130, topInset: proxy.safeAreaInsets.top)
                                socials(person).padding(.top, 28)
                            }
                            .frame(width: min(480, width * 0.42))
                            work(person, metrics: NextLibraryMetrics(width: width * 0.5))
                                .padding(.top, proxy.safeAreaInsets.top + 24)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                        .padding(.horizontal, margin)
                        // Pinned to the leading edge, not centred: a fixed-width backdrop centred
                        // in the row started a quarter of the way in, leaving a black bar under the
                        // hero (Erik, 14 Dec 2026). It reaches past the page's leading side, under
                        // any system area, to the middle of the gap beside the work column.
                        .background(alignment: .topLeading) {
                            let bleed = max(60, proxy.safeAreaInsets.leading)
                            backdrop(
                                person, height: 760, width: bleed + margin + min(480, width * 0.42) + 20,
                                insets: proxy.safeAreaInsets)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            hero(person, avatar: width >= 588 ? 168 : 140, topInset: proxy.safeAreaInsets.top)
                            work(person, metrics: NextLibraryMetrics(width: min(width - 2 * margin, 720)), socialsFirst: true)
                                .padding(.top, 28)
                        }
                        .frame(maxWidth: width >= 588 ? 720 : .infinity)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, margin)
                        .background(alignment: .top) {
                            backdrop(person, height: 620, width: nil, insets: proxy.safeAreaInsets)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(failure ?? "Opening \(name)…")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(failure == nil ? Ember.muted : Ember.ink)
                        if failure != nil {
                            Button("Try again") { Task { await load() } }
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Ember.accentText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, margin)
                    .padding(.top, proxy.safeAreaInsets.top + 22)
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .ignoresSafeArea(.container, edges: .top)
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail?.person != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Edit person", systemImage: "pencil") { editing = true }
                        Button("Look again", systemImage: "arrow.clockwise") { lookAgain() }
                        Button("Hide from People", systemImage: "eye.slash", role: .destructive) { hide() }
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                    .accessibilityIdentifier("person-more")
                }
            }
        }
        .tint(Ember.ink)
        .sheet(isPresented: $editing) {
            if let detail {
                NextPersonEditSheet(detail: detail, client: client) { changed in
                    apply(changed)
                }
            }
        }
        .alert("Looking again", isPresented: $lookingAgain) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Claude will check them and their shows again in the next few minutes. Open this page again after that to see what they find.")
        }
        // No pull to refresh here (Erik, 13 Dec 2026): opening the page reads the person afresh.
        .task { await load() }
        .accessibilityIdentifier("next-person-page")
    }

    // MARK: Loading

    private func load() async {
        // Their items start from the page as last seen, and are read again only if it changed.
        // Coming back to the page reads them again.
        if itemsFor != nil { itemsFor = nil } else if let kept = detail?.person { readItems(kept) }
        do {
            show(try await client.person(id: currentID))
            failure = nil
        } catch {
            if case let NextAPIError.service(status, _, _, _) = error, status == 404 {
                client.peopleCache?.remove(.person(currentID))
                detail = nil
            }
            if detail == nil { failure = NextAPIClient.describe(error) }
        }
    }

    /// Shows the answer to an edit. The page as last seen is out of date: the next opening reads it.
    private func apply(_ answer: NextPersonDetail) {
        client.peopleCache?.remove(.person(currentID))
        itemsFor = nil
        show(answer)
    }

    /// Shows a new answer and reads their latest items, unless they were read for the same ones.
    private func show(_ answer: NextPersonDetail) {
        guard let person = answer.person else {
            hidden = true
            dismiss()
            return
        }
        detail = answer
        currentID = person.id
        readItems(person)
    }

    private func readItems(_ person: NextPersonDetail.Person) {
        let wanted = ItemsKey(
            makes: person.makes.map(\.creator), named: person.mentionedIn ?? [], total: person.total,
            latestAt: person.latestAt)
        guard wanted != itemsFor else { return }
        itemsFor = wanted
        Task { await loadItems(person, for: wanted) }
    }

    /// What a person's items depend on.
    private struct ItemsKey: Equatable {
        var makes: [String]
        var named: [String]
        var total: Int
        var latestAt: String?
    }

    /// Their newest saves across everything they make, newest first.
    private func loadItems(_ person: NextPersonDetail.Person, for wanted: ItemsKey) async {
        var found: [NextItem] = []
        await withTaskGroup(of: [NextItem].self) { group in
            for make in person.makes.prefix(6) {
                group.addTask {
                    (try? await client.items(NextItemQuery(creator: make.creator, limit: 8)).items) ?? []
                }
            }
            for await page in group { found += page }
        }
        // A newer answer asked for other items meanwhile.
        guard itemsFor == nil || itemsFor == wanted else { return }
        var seen = Set<String>()
        items = found
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.savedAt ?? "") > ($1.savedAt ?? "") }
            .prefix(12)
            .map { $0 }
        namedIn = await loadNamedIn(person)
    }

    /// The saves that name them, in the API's order (newest first), each read on its own.
    private func loadNamedIn(_ person: NextPersonDetail.Person) async -> [NextItem] {
        let ids = Array((person.mentionedIn ?? []).prefix(12))
        guard !ids.isEmpty else { return [] }
        var byID: [String: NextItem] = [:]
        for id in ids { if let known = cache?.entry(id)?.item { byID[id] = known } }
        let client = client
        await withTaskGroup(of: NextItem?.self) { group in
            for id in ids where byID[id] == nil {
                group.addTask { try? await client.item(id: id) }
            }
            for await item in group { if let item { byID[item.id] = item } }
        }
        return ids.compactMap { byID[$0] }
    }

    /// Claude redoes them and their shows on the next background run, within a few minutes.
    private func lookAgain() {
        Task {
            if let answer = try? await client.lookAgain(id: currentID) {
                apply(answer)
                lookingAgain = true
            }
        }
    }

    private func hide() {
        Task {
            try? await client.hidePerson(id: currentID)
            client.peopleCache?.remove(.person(currentID))
            dismiss()
        }
    }

    // MARK: Hero

    private func backdrop(
        _ person: NextPersonDetail.Person, height: CGFloat, width: CGFloat?, insets: EdgeInsets = EdgeInsets()
    ) -> some View {
        NextCreatorBackdrop(
            name: person.name, url: NextBookmarkView.https(person.imageUrl), fadesTrailing: width != nil, palette: palette)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
            .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
            // The closed Duo's status and navigation area can extend beyond the usual artwork bleed.
            .padding(.leading, -max(60, insets.leading))
            .padding(.trailing, -max(60, insets.trailing))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func hero(_ person: NextPersonDetail.Person, avatar: CGFloat, topInset: CGFloat) -> some View {
        let shows = person.makes.count
        return VStack(spacing: 0) {
            Color.clear.frame(height: topInset + 8)
            NextPersonAvatar(name: person.name, imageURL: person.imageUrl, side: avatar)
                .shadow(color: .black.opacity(0.28), radius: 24, y: 12)
                .padding(.bottom, 22)
            Text(person.name)
                .font(.system(size: 27, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 7) {
                ForEach(Array(Set(person.makes.compactMap(\.platform))).sorted(), id: \.self) { platform in
                    NextPlatformMark(platform: platform, size: 16)
                }
                Text(shows == 0 ? "Person · " + NextPeopleText.namedLine(person.mentioned ?? 0)
                    : shows == 1 ? "Person · 1 show" : "Person · \(shows) shows")
            }
            .font(.system(size: 17))
            .foregroundStyle(Ember.ink.opacity(0.9))
            .padding(.top, 6)
            Text(countsLine(person))
                .font(.system(size: 15))
                .foregroundStyle(Ember.ink.opacity(0.66))
                .padding(.top, 6)
            controls(person).padding(.top, 22)
            Text(followLine(person))
                .font(.system(size: 15))
                .foregroundStyle(Ember.ink.opacity(0.66))
                .multilineTextAlignment(.center)
                .padding(.top, 16)
            // Follow them everywhere, not just their shows (`NextPersonFollow.swift`).
            NextPersonFollowButton(person: person, client: client) { apply($0) }
                .padding(.top, 20)
        }
        .frame(maxWidth: .infinity)
    }

    private func countsLine(_ person: NextPersonDetail.Person) -> String {
        var parts = ["\(person.total) in your library"]
        if person.newCount > 0 { parts.append("\(person.newCount) new") }
        return parts.joined(separator: " · ")
    }

    private func followLine(_ person: NextPersonDetail.Person) -> String {
        if person.makes.isEmpty { return "Named on your saves. Nothing you've saved is theirs yet." }
        let followed = person.makes.filter(\.following).count
        if followed == 0 { return "You don't follow anything of theirs yet." }
        if followed == person.makes.count && followed > 1 { return "You follow all of it. New things arrive in your Inbox." }
        return "New things from what you follow arrive in your Inbox."
    }

    private func controls(_ person: NextPersonDetail.Person) -> some View {
        HStack(spacing: 16) {
            Button { editing = true } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 50, height: 50)
                    .background(Ember.bubble, in: .circle)
            }
            .buttonStyle(.nextBookmark)
            .accessibilityLabel("Edit person")
            if let latest = items.first ?? namedIn.first {
                NavigationLink {
                    NextBookmarkView(
                        itemID: latest.id, item: latest, client: client, cache: cache,
                        origin: NextOpenContext(surface: "people", section: "Latest"))
                        .zineTabStackPage()
                } label: {
                    Label("Latest", systemImage: "play.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Ember.canvas)
                        .padding(.horizontal, 30)
                        .frame(height: 52)
                        .background(Ember.ink, in: .capsule)
                }
                .buttonStyle(.nextBookmark)
            }
            if let link = person.links.first, let url = URL(string: link.url) {
                Button { openURL(url) } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 50, height: 50)
                        .background(Ember.bubble, in: .circle)
                }
                .buttonStyle(.nextBookmark)
                .accessibilityLabel("Open \(link.platformName)")
            }
        }
        .foregroundStyle(Ember.ink)
    }

    // MARK: Work

    @ViewBuilder private func socials(_ person: NextPersonDetail.Person) -> some View {
        if !person.links.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                heading("Elsewhere")
                NextPersonChips(links: person.links)
                Text(person.links.contains { $0.source == "notes" } ? "Found in their show notes and channel links" : person.links.contains { $0.source == "web" } ? "Found on the web, checked against their sites" : "Added by you")
                    .font(.system(size: 13))
                    .foregroundStyle(Ember.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func work(_ person: NextPersonDetail.Person, metrics: NextLibraryMetrics, socialsFirst: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Where they turned up lately, above what they make (Erik, 19 Dec 2026).
            NextPersonLatelySection(personID: person.id, name: person.name, client: client, cache: cache)
                .padding(.bottom, 12)
            // Who they talk to: the people around them, their hosts, people to follow through them.
            NextPersonConnectionsSection(
                personID: person.id, name: person.name, imageURL: person.imageUrl, client: client, cache: cache)
            // Their own posts and writing, where Zine can read them (NextPersonWords.swift).
            NextPersonWordsSection(personID: person.id, client: client)
            if !person.makes.isEmpty {
                heading("Makes").padding(.bottom, 12)
                VStack(spacing: 10) {
                    ForEach(person.makes) { make in
                        NextCreatorLink(name: make.creator, imageURL: make.imageUrl, client: client) {
                            NextPersonMakeCard(make: make)
                        }
                    }
                }
                .padding(.bottom, 28)
            }
            if socialsFirst && !person.links.isEmpty { socials(person).padding(.bottom, 28) }
            if let suggestions = detail?.suggestions, let first = suggestions.first {
                NextPersonSuggestionCard(other: first) { merge in
                    Task {
                        if let answer = try? await (merge
                            ? client.mergePerson(id: currentID, with: first.id)
                            : client.splitPerson(id: currentID, from: first.id)) {
                            apply(answer)
                        }
                    }
                }
                .padding(.bottom, 28)
            }
            if !items.isEmpty {
                heading("Latest")
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        NextLibraryItemRow(
                            row: NextLibraryRow(item: item), metrics: metrics, client: client, cache: cache,
                            showsRule: index < items.count - 1,
                            origin: NextOpenContext(surface: "people", section: "Latest", position: index))
                    }
                }
                .padding(.bottom, 28)
            }
            if !namedIn.isEmpty {
                // The saves that name them: what a guest is known from.
                heading("Named in")
                VStack(spacing: 0) {
                    ForEach(Array(namedIn.enumerated()), id: \.element.id) { index, item in
                        NextLibraryItemRow(
                            row: NextLibraryRow(item: item), metrics: metrics, client: client, cache: cache,
                            showsRule: index < namedIn.count - 1,
                            origin: NextOpenContext(surface: "people", section: "Named in", position: index))
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .padding(.bottom, 60)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Ember.ink.opacity(0.62))
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Pieces

/// A show, channel or blog they make: its picture, name, kind and who else makes it.
private struct NextPersonMakeCard: View {
    let make: NextPersonDetail.Make

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let url = NextBookmarkView.https(make.imageUrl) {
                    CachedRemoteImage(url: url, targetSize: CGSize(width: 52, height: 52)) { Ember.bubble }
                } else {
                    NextPersonAvatar(name: make.creator, imageURL: nil, side: 52)
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(make.kind == "channel" || make.kind == "account" ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10, style: .continuous)))
            VStack(alignment: .leading, spacing: 3) {
                Text(make.creator)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if let platform = make.platform { NextPlatformMark(platform: platform, size: 13) }
                    Text(make.kindLine).lineLimit(1)
                }
                .font(.system(size: 13))
                .foregroundStyle(Ember.ink.opacity(0.62))
                if !make.with.isEmpty {
                    Text("With " + make.with.map(\.name).joined(separator: ", "))
                        .font(.system(size: 13))
                        .foregroundStyle(Ember.ink.opacity(0.62))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if make.newCount > 0 {
                Text("\(make.newCount) new")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Ember.accentText)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Ember.muted)
        }
        .padding(14)
        .background(Ember.bubble, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(.rect)
    }
}

/// Social profile links as chips.
struct NextPersonChips: View {
    let links: [NextPersonLink]
    @Environment(\.openURL) private var openURL

    var body: some View {
        NextPersonFlow(spacing: 8) {
            ForEach(links, id: \.url) { link in
                Button {
                    if let url = URL(string: link.url) { openURL(url) }
                } label: {
                    HStack(spacing: 7) {
                        NextPlatformMark(platform: link.platform, size: 14)
                        Text(link.shownHandle).font(.system(size: 14.5, weight: .medium))
                    }
                    .foregroundStyle(Ember.ink)
                    .padding(.horizontal, 13)
                    .frame(height: 38)
                    .background(Ember.bubble, in: .capsule)
                }
                .buttonStyle(.nextBookmark)
                .accessibilityLabel("\(link.platformName) \(link.shownHandle)")
            }
        }
    }
}

/// "Might be the same person" with Merge and Not them.
private struct NextPersonSuggestionCard: View {
    let other: NextPersonSummary
    let decide: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Might be the same person")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Ember.ink.opacity(0.62))
            HStack(spacing: 12) {
                NextPersonAvatar(name: other.name, imageURL: other.imageUrl, side: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(other.name).font(.system(size: 16, weight: .medium)).foregroundStyle(Ember.ink)
                    Text(other.makesLine).font(.system(size: 13)).foregroundStyle(Ember.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
            }
            HStack(spacing: 8) {
                Button("Not them") { decide(false) }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Ember.bubble, in: .capsule)
                Button("Merge") { decide(true) }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Ember.canvas)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Ember.accent, in: .capsule)
            }
            .buttonStyle(.nextBookmark)
            .foregroundStyle(Ember.ink)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ember.bubble, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Lays chips out in rows, wrapping at the width it is given.
struct NextPersonFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var row: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += row + spacing
                x = 0
                row = 0
            }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var row: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += row + spacing
                x = bounds.minX
                row = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

// MARK: Editing

/// Fixing a person by hand: their name, likely duplicates to merge, the shows and channels that
/// are theirs, and their social links.
struct NextPersonEditSheet: View {
    let client: NextAPIClient
    let changed: (NextPersonDetail) -> Void

    @State private var detail: NextPersonDetail
    @State private var name: String
    @State private var newLink = ""
    @State private var failure: String?
    @State private var working = false
    @State private var addingShow = false
    @Environment(\.dismiss) private var dismiss

    init(detail: NextPersonDetail, client: NextAPIClient, changed: @escaping (NextPersonDetail) -> Void) {
        self.client = client
        self.changed = changed
        _detail = State(initialValue: detail)
        _name = State(initialValue: detail.person?.name ?? "")
    }

    private var person: NextPersonDetail.Person? { detail.person }

    var body: some View {
        NavigationStack {
            List {
                if let person {
                    Section {
                        TextField("Name", text: $name)
                            .textInputAutocapitalization(.words)
                            .submitLabel(.done)
                            .onSubmit { rename() }
                    } header: {
                        Text("Name")
                    }
                    if !detail.suggestions.isEmpty {
                        Section("Might be the same person") {
                            ForEach(detail.suggestions) { other in
                                HStack(spacing: 12) {
                                    NextPersonAvatar(name: other.name, imageURL: other.imageUrl, side: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(other.name)
                                        Text(other.makesLine).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Button("Not them") { run { try await client.splitPerson(id: person.id, from: other.id) } }
                                        .buttonStyle(.bordered)
                                    Button("Merge") { run { try await client.mergePerson(id: person.id, with: other.id) } }
                                        .buttonStyle(.borderedProminent)
                                        .tint(Ember.accent)
                                }
                            }
                        }
                    }
                    Section {
                        ForEach(person.makes) { make in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(make.creator)
                                    Text(make.kindLine).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if person.makes.count > 1 {
                                    Button("Unlink", role: .destructive) {
                                        run { try await client.changePersonCreator(id: person.id, creator: make.creator, add: false) }
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                        Button("Add a show, channel or blog", systemImage: "plus") { addingShow = true }
                            .foregroundStyle(Ember.accentText)
                    } header: {
                        Text("Shows and channels")
                    }
                    Section {
                        ForEach(person.links, id: \.url) { link in
                            HStack(spacing: 12) {
                                NextPlatformMark(platform: link.platform, size: 16)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(link.shownHandle)
                                    Text(link.source == "owner" ? "Added by you" : link.source == "web" ? "Found on the web" : "From their show notes")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    run { try await client.changePersonLink(id: person.id, url: link.url, add: false) }
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        HStack {
                            TextField("Profile link (X, Instagram, Threads…)", text: $newLink)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button("Add") {
                                let url = newLink.trimmingCharacters(in: .whitespacesAndNewlines)
                                run { try await client.changePersonLink(id: person.id, url: url, add: true) }
                                newLink = ""
                            }
                            .disabled(newLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    } header: {
                        Text("Elsewhere")
                    }
                    if let failure {
                        Section { Text(failure).foregroundStyle(.secondary) }
                    }
                }
            }
            .disabled(working)
            .navigationTitle("Edit person")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        rename()
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $addingShow) {
                if let person {
                    NextPersonCreatorPicker(client: client, taken: Set(person.makes.map(\.creator))) { creator in
                        run { try await client.changePersonCreator(id: person.id, creator: creator, add: true) }
                    }
                }
            }
        }
    }

    private func rename() {
        guard let person else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != person.name else { return }
        run { try await client.renamePerson(id: person.id, name: trimmed) }
    }

    private func run(_ action: @escaping () async throws -> NextPersonDetail) {
        working = true
        Task {
            defer { working = false }
            do {
                let answer = try await action()
                failure = nil
                detail = answer
                changed(answer)
                if answer.person == nil { dismiss() }
            } catch {
                failure = NextAPIClient.describe(error)
            }
        }
    }
}

/// Picks a creator from the library to link to a person.
private struct NextPersonCreatorPicker: View {
    let client: NextAPIClient
    let taken: Set<String>
    let pick: (String) -> Void

    @State private var creators: [NextCreatorRecord] = []
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(shown, id: \.name) { creator in
                Button {
                    pick(creator.name)
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        NextPersonAvatar(name: creator.name, imageURL: creator.imageUrl, side: 32)
                        Text(creator.name).foregroundStyle(Ember.ink)
                    }
                }
            }
            .searchable(text: $query)
            .navigationTitle("Add a show")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task {
                creators = (try? await client.creators(sort: .count, limit: 100).creators) ?? []
            }
        }
    }

    private var shown: [NextCreatorRecord] {
        let open = creators.filter { !taken.contains($0.name) }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? open : open.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }
}
