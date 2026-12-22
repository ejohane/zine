import Foundation

// Follow a person everywhere (`apps/api/docs/people.md`, "Follow a person"): following someone,
// not their shows, finds their guest spots and talks on any show for their page and Lately (never
// the Inbox; items it brought before still say "Because you follow <name>"). Every field here is optional on the wire, so older servers still decode.

/// What following a person brings, and whether a guest spot sends a push.
struct NextFollowOptions: Codable, Hashable, Sendable {
    /// Interviews and guest spots on any podcast or channel, found by name.
    var guests: Bool
    /// Conference and university talks and lectures.
    var talks: Bool
    /// Their own posts and writing, when they can be found (not brought yet).
    var writing: Bool
    /// Shorts and clips, usually cut from a full episode; off so one interview arrives once.
    var clips: Bool
    /// A push when they're a guest: at most one a day, never at night.
    var push: Bool

    init(guests: Bool = true, talks: Bool = true, writing: Bool = true, clips: Bool = false, push: Bool = true) {
        self.guests = guests
        self.talks = talks
        self.writing = writing
        self.clips = clips
        self.push = push
    }

    private enum CodingKeys: String, CodingKey { case guests, talks, writing, clips, push }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let standard = NextFollowOptions()
        guests = (try? c.decodeIfPresent(Bool.self, forKey: .guests)) ?? standard.guests
        talks = (try? c.decodeIfPresent(Bool.self, forKey: .talks)) ?? standard.talks
        writing = (try? c.decodeIfPresent(Bool.self, forKey: .writing)) ?? standard.writing
        clips = (try? c.decodeIfPresent(Bool.self, forKey: .clips)) ?? standard.clips
        push = (try? c.decodeIfPresent(Bool.self, forKey: .push)) ?? standard.push
    }
}

/// Why an item arrived on its own: `person`, someone you follow everywhere.
struct NextItemReason: Codable, Hashable, Sendable {
    var kind: String
    var personName: String?
    /// Where the finder found it: `youtube`, `itunes`, `podcastindex` or `pool`; nil on older servers.
    var foundVia: String?
    /// The channel or show it was found on, when known.
    var show: String?

    /// The name to show after "Because you follow", when it is a follow.
    var followedName: String? {
        guard kind == "person", let name = personName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty
        else { return nil }
        return name
    }

    /// "Found on YouTube · Lex Fridman", under "Because you follow"; nil when the server didn't say.
    var foundLine: String? {
        guard followedName != nil else { return nil }
        return NextFollowText.found(via: foundVia, show: show)
    }
}

extension NextAPIClient {
    /// `PUT /v1/people/{id}/follow`: follows them everywhere, or changes what it brings.
    func followPerson(id: String, options: NextFollowOptions) async throws -> NextPersonDetail {
        struct Body: Encodable, Sendable { var options: NextFollowOptions }
        return try await send("PUT", "/v1/people/" + Self.pathSegment(id) + "/follow", body: Body(options: options))
    }

    /// `DELETE /v1/people/{id}/follow`: stops following them everywhere; what arrived stays.
    func unfollowPerson(id: String) async throws -> NextPersonDetail {
        try await send("DELETE", "/v1/people/" + Self.pathSegment(id) + "/follow")
    }

    /// `POST /v1/people/appearances/not-them`: the item isn't the person taking part. The server
    /// dismisses it and stops that follow bringing its channel or show; Home hears it left.
    @MainActor
    func notAnAppearance(itemId: String) async throws {
        struct Body: Encodable, Sendable { var itemId: String }
        try await change("POST", "/v1/people/appearances/not-them", body: Body(itemId: itemId))
        NextItemChange(id: itemId, isOpenSave: false, isWaitingInInbox: false).post()
    }
}

enum NextFollowText {
    /// "Because you follow Andrej Karpathy".
    static func reason(_ name: String) -> String { "Because you follow \(name)" }

    /// "Found on YouTube · <channel>" (or Apple Podcasts, Podcast Index); nil when neither is known.
    static func found(via: String?, show: String?) -> String? {
        let place: String? = switch via ?? "" {
        case "youtube": "YouTube"
        case "itunes": "Apple Podcasts"
        case "podcastindex": "Podcast Index"
        default: nil
        }
        let trimmed = show?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let show: String? = trimmed.isEmpty ? nil : trimmed
        switch (place, show) {
        case let (place?, show?): return "Found on \(place) · \(show)"
        case let (place?, nil): return "Found on \(place)"
        case let (nil, show?): return "Found on \(show)"
        default: return nil
        }
    }

    /// The Inbox action for an item a follow brought that isn't them.
    static let notAnAppearance = "Not an appearance"

    /// The pill on a person's page.
    static func button(following: Bool) -> String { following ? "Following everywhere" : "Follow" }

    /// The line under the pill.
    static func caption(following: Bool, name: String) -> String {
        following
            ? "New interviews, talks and posts show here and in Lately, whatever show they’re on. Nothing goes to your Inbox."
            : "Follow \(name) to get their interviews and talks from any show."
    }
}
