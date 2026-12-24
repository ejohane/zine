import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// "Who they talk to" on a person page (Erik, 20 Dec 2026, `people-next-mockups` 4): a radial
/// graph of who they keep having conversations with (the person in the middle, up to seven
/// around, thicker lines for more conversations, orange for people you follow), the hosts who
/// keep having them on, and people you might like, explained through people you follow. Hidden
/// until there is something to show.
struct NextPersonConnectionsSection: View {
    let personID: String
    let name: String
    let imageURL: String?
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var connections: NextPersonConnections?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let connections, !connections.isEmpty {
                let people = connections.people ?? []
                let hosts = connections.hosts ?? []
                let suggestions = connections.suggestions ?? []
                if !people.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        heading("Who they talk to")
                        Spacer(minLength: 8)
                        if let total = connections.conversations, total > 0 {
                            Text(total == 1 ? "From 1 conversation" : "From \(total) conversations")
                                .font(.system(size: 15))
                                .foregroundStyle(Ember.muted)
                        }
                    }
                    NextPersonConnectionsGraph(
                        center: (name: name, imageURL: imageURL), people: people, client: client, cache: cache
                    )
                    .padding(.top, 8)
                    (Text("Thicker line, more conversations. ")
                        + Text("Orange").foregroundStyle(Ember.accentText)
                        + Text(", people you follow."))
                        .font(.system(size: 13))
                        .foregroundStyle(Ember.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                        .padding(.bottom, 24)
                }
                if !hosts.isEmpty {
                    heading("Keeps having them on").padding(.bottom, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(hosts.enumerated()), id: \.element.id) { index, host in
                            open(personId: host.personId, name: host.name) {
                                NextPersonConnectionRow(
                                    name: host.name, imageURL: host.imageUrl,
                                    line: NextPeopleText.connectionLine(host, host: true),
                                    following: host.isFollowed, opens: host.personId != nil)
                            }
                            .overlay(alignment: .bottom) {
                                if index < hosts.count - 1 {
                                    Rectangle().fill(Ember.line).frame(height: 1).padding(.leading, 62)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 24)
                }
                if !suggestions.isEmpty {
                    heading("You might like, through them").padding(.bottom, 4)
                    VStack(spacing: 0) {
                        ForEach(suggestions) { suggestion in
                            NextPersonSuggestionRow(suggestion: suggestion, client: client, cache: cache)
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
        }
        .task(id: personID) {
            connections = try? await client.personConnections(id: personID)
        }
        .accessibilityIdentifier("person-connections")
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Ember.ink.opacity(0.62))
            .accessibilityAddTraits(.isHeader)
    }

    /// A person page when they are in your People; otherwise just the row.
    @ViewBuilder private func open<Label: View>(
        personId: String?, name: String, @ViewBuilder label: () -> Label
    ) -> some View {
        if let personId {
            NavigationLink {
                NextPersonView(id: personId, name: name, client: client, cache: cache)
                    .zineTabStackPage()
            } label: { label() }
                .buttonStyle(.nextBookmark)
        } else {
            label()
        }
    }
}

/// The radial graph: the person in the middle, the people they talk to around them.
private struct NextPersonConnectionsGraph: View {
    let center: (name: String, imageURL: String?)
    let people: [NextPersonConnection]
    let client: NextAPIClient
    let cache: NextItemCache?

    private let height: CGFloat = 340
    private let node: CGFloat = 56
    private let middle: CGFloat = 84

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let mid = CGPoint(x: size.width / 2, y: size.height / 2 - 8)
            let points = positions(in: size, around: mid)
            let most = max(1, people.map { $0.count ?? 1 }.max() ?? 1)
            ZStack {
                Canvas { context, _ in
                    for (index, person) in people.enumerated() where index < points.count {
                        var path = Path()
                        path.move(to: mid)
                        path.addLine(to: points[index])
                        let weight = CGFloat(person.count ?? 1) / CGFloat(most)
                        context.stroke(
                            path,
                            with: .color(person.isFollowed ? Ember.accent : Ember.muted.opacity(0.45)),
                            style: StrokeStyle(lineWidth: 1.5 + 4.5 * weight, lineCap: .round))
                    }
                }
                ForEach(Array(people.enumerated()), id: \.element.id) { index, person in
                    if index < points.count {
                        nodeView(person)
                            .position(x: points[index].x, y: points[index].y + 14)
                    }
                }
                VStack(spacing: 6) {
                    NextPersonAvatar(name: center.name, imageURL: center.imageURL, side: middle)
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                    Text(center.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Ember.ink)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .frame(width: 110)
                }
                .position(x: mid.x, y: mid.y + 20)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(height: height)
    }

    /// Evenly round an ellipse, starting at the top, inside the frame with room for names.
    private func positions(in size: CGSize, around mid: CGPoint) -> [CGPoint] {
        let count = min(people.count, 7)
        guard count > 0 else { return [] }
        let rx = max(40, size.width / 2 - node / 2 - 24)
        let ry = max(40, size.height / 2 - node / 2 - 26)
        return (0..<count).map { index in
            let angle = -Double.pi / 2 + Double(index) * 2 * Double.pi / Double(count)
            return CGPoint(x: mid.x + rx * CGFloat(cos(angle)), y: mid.y + ry * CGFloat(sin(angle)))
        }
    }

    @ViewBuilder private func nodeView(_ person: NextPersonConnection) -> some View {
        let label = VStack(spacing: 5) {
            NextPersonAvatar(name: person.name, imageURL: person.imageUrl, side: node)
                .overlay {
                    if person.isFollowed { Circle().strokeBorder(Ember.accent, lineWidth: 3) }
                }
            Text(person.name)
                .font(.system(size: 13))
                .foregroundStyle(Ember.ink)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(width: 96)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(person.name), " + NextPeopleText.connectionLine(person) + (person.isFollowed ? ", you follow" : ""))
        if let personId = person.personId {
            NavigationLink {
                NextPersonView(id: personId, name: person.name, client: client, cache: cache)
                    .zineTabStackPage()
            } label: { label }
                .buttonStyle(.nextBookmark)
        } else {
            label
        }
    }
}

/// A host who keeps having them on: picture, name, "4 conversations since 2023 · host".
private struct NextPersonConnectionRow: View {
    let name: String
    let imageURL: String?
    let line: String
    let following: Bool
    let opens: Bool

    var body: some View {
        HStack(spacing: 14) {
            NextPersonAvatar(name: name, imageURL: imageURL, side: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(.system(size: 17))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(1)
                Text(line)
                    .font(.system(size: 14))
                    .foregroundStyle(Ember.muted)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if following {
                Text("Following")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Ember.bubble, in: .capsule)
            } else if opens {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Ember.muted)
            }
        }
        .padding(.vertical, 12)
        .contentShape(.rect)
    }
}

/// Someone you might like: picture, name, why, and a button to their page when they are in
/// your People.
private struct NextPersonSuggestionRow: View {
    let suggestion: NextPersonSuggestion
    let client: NextAPIClient
    let cache: NextItemCache?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            NextPersonAvatar(name: suggestion.name, imageURL: suggestion.imageUrl, side: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(suggestion.name)
                    .font(.system(size: 17))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(1)
                if let reason = suggestion.reason {
                    Text(reason)
                        .font(.system(size: 14))
                        .foregroundStyle(Ember.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let personId = suggestion.personId {
                NavigationLink {
                    NextPersonView(id: personId, name: suggestion.name, client: client, cache: cache)
                        .zineTabStackPage()
                } label: {
                    Text("Open")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Ember.onAccent)
                        .padding(.horizontal, 16)
                        .frame(height: 34)
                        .background(Ember.accent, in: .capsule)
                }
                .buttonStyle(.nextBookmark)
                .accessibilityLabel("Open \(suggestion.name)")
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }
}

/// The People tab's "Through people you follow": people with conversations with several people
/// you follow, each with why. Hidden when there are none.
struct NextPeopleSuggestionsSection: View {
    let client: NextAPIClient
    let cache: NextItemCache?
    var reload = 0

    @State private var suggestions: [NextPersonSuggestion]

    init(client: NextAPIClient, cache: NextItemCache?, reload: Int = 0) {
        self.client = client
        self.cache = cache
        self.reload = reload
        _suggestions = State(initialValue: client.keptPeopleSuggestions())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    NextLibrarySectionHeader(title: "Through people you follow")
                    Text("People who keep talking with people you follow")
                        .font(.system(size: 15))
                        .foregroundStyle(Ember.muted)
                        .padding(.bottom, 12)
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(suggestions) { suggestion in
                                tile(suggestion)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
                .padding(.top, 36)
                .accessibilityIdentifier("people-suggestions")
            }
        }
        .task(id: reload) {
            if let fresh = try? await client.peopleSuggestions() { suggestions = fresh }
        }
    }

    @ViewBuilder private func tile(_ suggestion: NextPersonSuggestion) -> some View {
        let label = VStack(alignment: .leading, spacing: 8) {
            NextPersonAvatar(name: suggestion.name, imageURL: suggestion.imageUrl, side: 72)
            Text(suggestion.name)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ember.ink)
                .lineLimit(1)
            if let reason = suggestion.reason {
                Text(reason)
                    .font(.system(size: 13))
                    .foregroundStyle(Ember.muted)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 168, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        if let personId = suggestion.personId {
            NavigationLink(value: NextPersonRoute(id: personId, name: suggestion.name)) { label }
                .buttonStyle(.nextBookmark)
        } else {
            label
        }
    }
}
