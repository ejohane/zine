import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// "In their own words" on a person's page (Erik, 20 Dec 2026, `people-next-mockups` 5): their own
/// posts and writing, from Bluesky, Mastodon and their blog or newsletter, next to where they
/// turned up. Chips for All, Posts and Writing; each card names the account and when, then what
/// they said and the link or article it shares, which saves straight to the library. A footnote
/// names the sources and the platforms Zine can't read. Hidden when Zine reads nothing of theirs.
struct NextPersonWordsSection: View {
    let personID: String
    let client: NextAPIClient

    @State private var filter: NextPersonWordsFilter = .all
    @State private var posts: [NextPersonPost] = []
    @State private var sources: [NextPersonPostSource] = []
    @State private var unsupported: [String] = []
    @State private var loaded = false
    @State private var expanded = false

    /// Cards shown before "Show more".
    private let shownAtFirst = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !sources.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("In their own words")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Ember.ink.opacity(0.62))
                        .accessibilityAddTraits(.isHeader)
                    chips
                    if posts.isEmpty && loaded {
                        Text(emptyLine)
                            .font(.system(size: 14.5))
                            .foregroundStyle(Ember.muted)
                            .padding(.vertical, 6)
                    }
                    VStack(spacing: 10) {
                        ForEach(expanded ? posts : Array(posts.prefix(shownAtFirst))) { post in
                            NextPersonPostCard(post: post, client: client)
                        }
                    }
                    if !expanded && posts.count > shownAtFirst {
                        Button { expanded = true } label: {
                            Text("Show more").font(.system(size: 15)).foregroundStyle(Ember.muted)
                        }
                        .buttonStyle(.nextBookmark)
                    }
                    let note = NextPersonWordsText.footnote(sources: sources, unsupported: unsupported)
                    if !note.isEmpty {
                        Text(note)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Ember.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .task(id: "\(personID)|\(filter.rawValue)") { await load() }
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(NextPersonWordsFilter.allCases, id: \.self) { option in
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

    private var emptyLine: String {
        switch filter {
        case .all: "Nothing new from them lately."
        case .posts: "No posts in the last month."
        case .writing: "No writing in the last six months."
        }
    }

    private func load() async {
        guard let answer = try? await client.personPosts(id: personID, filter: filter) else { return }
        posts = answer.posts
        // The sources and what Zine can't read don't change with the chip.
        sources = answer.sources ?? []
        unsupported = answer.unsupported ?? []
        expanded = false
        loaded = true
    }
}

/// One post or piece of writing.
private struct NextPersonPostCard: View {
    let post: NextPersonPost
    let client: NextAPIClient

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                header
                if let text = post.text, !text.isEmpty {
                    Text(text)
                        .font(.system(size: post.isWriting ? 17 : 15.5, weight: post.isWriting ? .semibold : .regular))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(post.isWriting ? 3 : 8)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .contentShape(.rect)
            .onTapGesture { open(post.url) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isLink)
            .accessibilityHint("Opens it where it was posted")
            if let link = post.link {
                if post.isWriting {
                    HStack(spacing: 8) {
                        if let domain = link.domain {
                            Text(domain)
                                .font(.system(size: 13.5))
                                .foregroundStyle(Ember.muted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        NextPostSaveButton(url: link.url, key: post.id, client: client)
                    }
                } else {
                    preview(link)
                }
            }
        }
        .padding(16)
        .background(Ember.bubble, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// "🦋 @simonwillison.net · 3 h".
    private var header: some View {
        HStack(spacing: 6) {
            NextPlatformMark(platform: post.platform ?? "blog", size: 14)
                .foregroundStyle(Ember.ink)
            Text(NextPersonWordsText.source(post))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .lineLimit(1)
            if let when = NextPersonWordsText.when(post.createdAt) {
                Text("· " + when)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Ember.muted)
                    .lineLimit(1)
            }
        }
    }

    /// The link it shares: picture, title and site, opening it, with Save beside.
    private func preview(_ link: NextPersonPost.Link) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Button { open(link.url) } label: {
                HStack(alignment: .center, spacing: 12) {
                    if NextBookmarkView.https(link.image) != nil {
                        NextLatelyThumbnail(url: link.image, name: link.domain ?? link.url, width: 72)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(link.title ?? link.domain ?? link.url)
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Ember.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let domain = link.domain, link.title != nil {
                            Text(domain)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Ember.muted)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.nextBookmark)
            .accessibilityHint("Opens the link")
            NextPostSaveButton(url: link.url, key: post.id, client: client)
        }
        .padding(10)
        .background(Ember.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func open(_ value: String?) {
        if let value, let url = URL(string: value) { openURL(url) }
    }
}

/// Saves a link to the library, the way the share sheet does (`POST /v1/saves`).
private struct NextPostSaveButton: View {
    let url: String
    /// Part of the idempotency key, so the key says which post the save came from.
    let key: String
    let client: NextAPIClient

    private enum SaveState { case idle, saving, saved, failed }
    @State private var state: SaveState = .idle
    /// One key per save the reader asks for, kept only for retrying that save: a fixed key would
    /// replay an earlier save they have since deleted.
    @State private var saveKey: String?

    var body: some View {
        Button(action: save) {
            Text(label)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(state == .saved || state == .saving ? Ember.muted : Ember.accentText)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.nextBookmark)
        .disabled(state == .saving || state == .saved)
        .accessibilityLabel(state == .saved ? "Saved" : "Save link")
    }

    private var label: String {
        switch state {
        case .idle: "Save"
        case .saving: "Saving…"
        case .saved: "Saved"
        case .failed: "Retry"
        }
    }

    private func save() {
        guard let target = URL(string: url) else { return }
        let shares = BookmarkShareClient.live(
            baseURL: client.baseURL, session: client.session,
            tokenProvider: { try await client.tokenProvider() })
        let idempotencyKey = saveKey ?? "own-words-\(key)-\(UUID().uuidString.lowercased())"
        saveKey = idempotencyKey
        state = .saving
        Task {
            do {
                _ = try await shares.save(target, [], idempotencyKey)
                saveKey = nil
                state = .saved
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                state = .failed
            }
        }
    }
}
