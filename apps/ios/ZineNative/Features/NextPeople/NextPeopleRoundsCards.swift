import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// People "Making the rounds" (Erik, 20 Dec 2026, from `people-next-mockups`): when someone is a
/// guest on three or more shows within ten days, one card at the top of Lately replaces a row per
/// show. It says why they are touring, offers the two most different conversations with a line
/// each, and folds the rest behind "Show them". Rows open the way Lately rows do.

/// The cards, one per person on the rounds.
struct NextLatelyRoundsCards: View {
    let rounds: [NextLatelyRound]
    let client: NextAPIClient
    let cache: NextItemCache?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(rounds) { round in
                NextLatelyRoundCard(round: round, client: client, cache: cache)
            }
        }
        .padding(.bottom, rounds.isEmpty ? 0 : 20)
    }
}

/// One person on the rounds.
struct NextLatelyRoundCard: View {
    let round: NextLatelyRound
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Making the rounds")
                .font(.system(size: 13, weight: .semibold))
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(Ember.accentText)
                .accessibilityAddTraits(.isHeader)
            header
                .padding(.top, 12)
            strip
                .padding(.top, 16)
            if !round.picks.isEmpty {
                Text(round.picks.count == 2 ? "Start with these two" : "Start with this one")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .padding(.top, 20)
                    .padding(.bottom, 12)
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(round.picks.enumerated()), id: \.element.id) { index, pick in
                        NextLatelyRoundRow(
                            entry: pick.entry, why: pick.why, client: client, cache: cache, position: index)
                    }
                }
            }
            if !round.rest.isEmpty {
                Rectangle()
                    .fill(Ember.line)
                    .frame(height: 1)
                    .padding(.vertical, 16)
                    .accessibilityHidden(true)
                rest
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                Ember.bubble
                LinearGradient(
                    colors: [Ember.accent.opacity(0.13), Ember.accent.opacity(0)],
                    startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(.rect(cornerRadius: 20))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("next-people-rounds")
    }

    /// Their face, "<Name> is making the rounds" and "5 shows in 9 days, around his new book".
    private var header: some View {
        NavigationLink {
            NextPersonView(id: round.personId, name: round.name, client: client, cache: cache)
                .zinePushedDestinationChrome()
        } label: {
            HStack(alignment: .center, spacing: 12) {
                NextPersonAvatar(name: round.name, imageURL: round.imageUrl, side: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(round.name) is making the rounds")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(NextPeopleText.roundsLine(round))
                        .font(.system(size: 14.5))
                        .foregroundStyle(Ember.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .accessibilityHint("Opens \(round.name)'s page")
    }

    /// The shows' pictures, overlapping circles.
    private var strip: some View {
        HStack(spacing: -8) {
            ForEach(Array(round.episodes.prefix(8).enumerated()), id: \.element.id) { index, entry in
                let name = entry.creator ?? entry.title ?? round.name
                Group {
                    if let url = NextBookmarkView.https(entry.imageUrl) {
                        CachedRemoteImage(url: url, targetSize: CGSize(width: 40, height: 40)) {
                            NextPersonAvatar.colour(for: name)
                        }
                    } else {
                        NextPersonAvatar.colour(for: name)
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(.circle)
                .padding(2)
                .background(Ember.bubble, in: .circle)
                .zIndex(Double(8 - index))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(round.episodes.compactMap(\.creator).joined(separator: ", "))
    }

    /// "3 more cover the same stories. <what they repeat> Show them", then the rest when open.
    @ViewBuilder private var rest: some View {
        let line = NextPeopleText.roundsRest(round)
        Button {
            withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() }
        } label: {
            (Text(line.lead).fontWeight(.semibold).foregroundStyle(Ember.ink)
                + Text(line.detail.map { " " + $0 } ?? "").foregroundStyle(Ember.muted)
                + Text(expanded ? " Hide them" : " Show them").foregroundStyle(Ember.accentText))
                .font(.system(size: 15))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .accessibilityHint(expanded ? "Hides the other episodes" : "Shows the other episodes")
        if expanded {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Array(round.rest.enumerated()), id: \.element.id) { index, entry in
                    NextLatelyRoundRow(
                        entry: entry, why: nil, client: client, cache: cache,
                        position: round.picks.count + index)
                }
            }
            .padding(.top, 16)
        }
    }
}

/// One episode: its picture, title, the accent line on why, then show and length. Yours opens its
/// bookmark page; a public one opens where it lives.
struct NextLatelyRoundRow: View {
    let entry: NextLatelyEntry
    let why: String?
    let client: NextAPIClient
    let cache: NextItemCache?
    var position = 0

    @Environment(\.openURL) private var openURL

    var body: some View {
        if let itemID = entry.itemId {
            NavigationLink {
                NextBookmarkView(
                    itemID: itemID, client: client, cache: cache,
                    origin: NextOpenContext(surface: "people", section: "Making the rounds", position: position))
                    .zinePushedDestinationChrome()
            } label: {
                label
            }
            .buttonStyle(.nextBookmark)
        } else if let url = URL(string: entry.url) {
            Button { openURL(url) } label: { label }
                .buttonStyle(.nextBookmark)
                .accessibilityHint("Opens it where it lives")
        } else {
            label
        }
    }

    private var label: some View {
        HStack(alignment: .top, spacing: 12) {
            NextLatelyThumbnail(url: entry.imageUrl, name: entry.creator ?? entry.person.name, width: 110)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title ?? entry.creator ?? "Untitled")
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                if let why = why?.trimmingCharacters(in: .whitespacesAndNewlines), !why.isEmpty {
                    Text(why)
                        .font(.system(size: 14))
                        .foregroundStyle(Ember.accentText)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
                let meta = NextPeopleText.roundsMeta(entry)
                if !meta.isEmpty {
                    Text(meta)
                        .font(.system(size: 13))
                        .foregroundStyle(Ember.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}
