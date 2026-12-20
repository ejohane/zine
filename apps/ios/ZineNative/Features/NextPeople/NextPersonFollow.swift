import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// Follow a person everywhere (Erik, 20 Dec 2026, `people-next-mockups` 1a–1c): a pill on their
/// page, orange to follow and muted with a check once followed, opening what following brings.
struct NextPersonFollowButton: View {
    let person: NextPersonDetail.Person
    let client: NextAPIClient
    let changed: (NextPersonDetail) -> Void

    @State private var choosing = false

    private var following: Bool { person.followedEverywhere == true }

    var body: some View {
        VStack(spacing: 12) {
            Button { choosing = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: following ? "checkmark" : "plus")
                        .font(.system(size: 16, weight: .bold))
                    Text(NextFollowText.button(following: following))
                        .font(.system(size: 18, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(following ? Ember.ink : Ember.onAccent)
                .padding(.horizontal, 28)
                .frame(maxWidth: 340)
                .frame(height: 52)
                .background(following ? Ember.bubble : Ember.accent, in: .capsule)
            }
            .buttonStyle(.nextBookmark)
            .accessibilityIdentifier("person-follow")
            .accessibilityHint(following ? "Change what following brings, or unfollow" : "Choose what following brings")
            Text(NextFollowText.caption(following: following, name: person.name))
                .font(.system(size: 15))
                .foregroundStyle(Ember.ink.opacity(0.66))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $choosing) {
            NextPersonFollowSheet(person: person, client: client, changed: changed)
        }
    }
}

/// What following brings: guest spots, talks, their own writing, clips, and a push for a guest
/// spot. Done follows (or saves the change); Unfollow stops it.
struct NextPersonFollowSheet: View {
    let person: NextPersonDetail.Person
    let client: NextAPIClient
    let changed: (NextPersonDetail) -> Void

    @State private var options: NextFollowOptions
    @State private var working = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    init(person: NextPersonDetail.Person, client: NextAPIClient, changed: @escaping (NextPersonDetail) -> Void) {
        self.person = person
        self.client = client
        self.changed = changed
        _options = State(initialValue: person.followOptions ?? NextFollowOptions())
    }

    private var following: Bool { person.followedEverywhere == true }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    toggle("Interviews and guest spots", "Any podcast or channel, found by name", $options.guests)
                    toggle("Talks and lectures", "Conference and university uploads", $options.talks)
                    toggle("Their own posts and writing", "Blog, Bluesky · when we can find them", $options.writing)
                    toggle("Shorts and clips", "Usually cut from a full episode", $options.clips)
                } header: {
                    Text("Bring me")
                }
                Section {
                    toggle("A push when they’re a guest", "At most one a day, never at night", $options.push)
                } header: {
                    Text("Tell me")
                } footer: {
                    Text("Following a person doesn’t follow their shows. You can unfollow from their page any time.")
                }
                if following {
                    Section {
                        Button("Unfollow \(person.name)", role: .destructive) { unfollow() }
                            .accessibilityIdentifier("person-unfollow")
                    }
                }
                if let failure {
                    Section { Text(failure).foregroundStyle(Ember.muted) }
                }
            }
            .disabled(working)
            .navigationTitle("Follow \(person.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(Ember.accentText)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { follow() }
                        .fontWeight(.semibold)
                        .foregroundStyle(Ember.accentText)
                        .accessibilityIdentifier("person-follow-done")
                }
            }
        }
        .presentationDetents([.large])
    }

    private func toggle(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(Ember.muted)
            }
        }
    }

    private func follow() {
        run { try await client.followPerson(id: person.id, options: options) }
    }

    private func unfollow() {
        run { try await client.unfollowPerson(id: person.id) }
    }

    private func run(_ action: @escaping () async throws -> NextPersonDetail) {
        working = true
        Task {
            defer { working = false }
            do {
                let answer = try await action()
                failure = nil
                changed(answer)
                dismiss()
            } catch {
                failure = NextAPIClient.describe(error)
            }
        }
    }
}

/// "Because you follow Andrej Karpathy", in accent with a small avatar, on an Inbox row.
struct NextFollowReasonLine: View {
    let name: String
    /// "Found on YouTube · <channel>", under the reason, when the server said where.
    var found: String? = nil
    var scale: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 3 * scale) {
            HStack(spacing: 6 * scale) {
                NextPersonAvatar(name: name, imageURL: nil, side: 18 * scale)
                Text(NextFollowText.reason(name))
                    .font(.system(size: 13 * scale, weight: .medium))
                    .foregroundStyle(Ember.accentText)
                    .lineLimit(1)
            }
            if let found {
                Text(found)
                    .font(.system(size: 12 * scale, weight: .medium))
                    .foregroundStyle(Ember.muted)
                    .lineLimit(1)
                    .padding(.leading, 24 * scale)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension NextFollowText {
    /// A Lately row's meta line, with "found for you" in accent when the finder found it.
    static func latelyMeta(_ meta: String, found: Bool) -> Text {
        guard found else { return Text(meta) }
        let tag = Text("found for you").foregroundStyle(Ember.accentText)
        return meta.isEmpty ? tag : Text(meta + " · ") + tag
    }
}
