import SwiftUI
import UIKit
import UniformTypeIdentifiers

private typealias Ember = ZineNextTokens.Colors

/// "Your sources" (friends alpha, stage 2): every show, channel and publication you follow, with
/// the ways to add more. Overcast's OPML export, a feed reader's, your YouTube subscriptions, or any link. New
/// arrivals from these land in Inbox. apps/api/docs/following.md.
struct NextSourcesView: View {
    let client: NextAPIClient

    @State private var sources: [NextFollowedSource]?
    @State private var failure: String?
    @State private var link = ""
    @State private var linkState: NextSourcesActionState = .idle
    @State private var unfollowing: NextFollowedSource?

    var body: some View {
        List {
            Section {
                NavigationLink {
                    NextOPMLImportView(client: client, done: { Task { await load() } })
                } label: {
                    NextSourcesActionRow(
                        symbol: "headphones", title: "Podcasts from Overcast or Castro",
                        detail: "Follow every show in your podcast app's export")
                }
                .accessibilityIdentifier("sources-overcast")
                NavigationLink {
                    NextRSSSourcesView(client: client, done: { Task { await load() } })
                } label: {
                    NextSourcesActionRow(
                        symbol: "dot.radiowaves.up.forward", title: "RSS & blogs",
                        detail: "Bring your feeds from NetNewsWire or any reader")
                }
                .accessibilityIdentifier("sources-rss")
                NavigationLink {
                    NextYouTubeChannelsView(client: client, done: { Task { await load() } })
                } label: {
                    NextSourcesActionRow(
                        symbol: "play.rectangle", title: "YouTube channels",
                        detail: "Pick from the channels you subscribe to")
                }
                .accessibilityIdentifier("sources-youtube")
                followLinkRow
            } header: {
                Text("Add sources")
            } footer: {
                Text("New episodes, videos and posts from what you follow arrive in Inbox.")
            }

            Section {
                if let sources {
                    if sources.isEmpty {
                        Text("You don't follow anything yet. Start with your podcasts or YouTube channels above.")
                            .font(.system(size: 15))
                            .foregroundStyle(Ember.muted)
                    }
                    ForEach(sources) { source in
                        NextFollowedSourceRow(source: source)
                            .swipeActions {
                                Button("Unfollow", role: .destructive) { unfollowing = source }
                            }
                            .contextMenu {
                                if let url = URL(string: source.url) {
                                    Link(destination: url) { Label("Open", systemImage: "safari") }
                                }
                                Button("Unfollow", systemImage: "minus.circle", role: .destructive) {
                                    unfollowing = source
                                }
                            }
                    }
                } else if let failure {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(failure).font(.system(size: 15)).foregroundStyle(Ember.muted)
                        Button("Try again") { Task { await load() } }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } header: {
                Text(sources.map { $0.isEmpty ? "Following" : "Following · \($0.count)" } ?? "Following")
            }
        }
        .navigationTitle("Your sources")
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog(
            unfollowing.map { "Unfollow \($0.title)?" } ?? "",
            isPresented: Binding(get: { unfollowing != nil }, set: { if !$0 { unfollowing = nil } }),
            titleVisibility: .visible
        ) {
            Button("Unfollow", role: .destructive) {
                if let source = unfollowing { unfollow(source) }
            }
        } message: {
            Text("What already arrived stays in your library.")
        }
        .accessibilityIdentifier("next-sources-page")
    }

    private var followLinkRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TextField("Paste a channel, show or blog link", text: $link)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit(followLink)
                if linkState == .working {
                    ProgressView()
                } else {
                    Button("Follow", action: followLink)
                        .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if let caption = linkState.caption {
                Text(caption).font(.system(size: 13)).foregroundStyle(Ember.muted)
            }
        }
        .accessibilityIdentifier("sources-follow-link")
    }

    private func load() async {
        do {
            sources = try await client.followedSources()
            failure = nil
        } catch {
            if sources == nil { failure = NextAPIClient.describe(error) }
        }
    }

    private func followLink() {
        let value = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, linkState != .working else { return }
        let url = value.contains("://") ? value : "https://" + value
        linkState = .working
        Task {
            do {
                let result = try await client.followSources(urls: [url])
                if result.failed > 0 {
                    linkState = .done("Zine can't follow that link yet. Try the channel, show or blog's main page.")
                } else {
                    linkState = .done(result.summary)
                    link = ""
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
                await load()
            } catch {
                linkState = .done(NextAPIClient.describe(error))
            }
        }
    }

    private func unfollow(_ source: NextFollowedSource) {
        sources?.removeAll { $0.id == source.id }
        Task {
            do {
                try await client.unsubscribe(id: source.subscriptionId)
            } catch {
                failure = NextAPIClient.describe(error)
            }
            await load()
        }
    }
}

/// A button's progress, and the sentence it ended with.
enum NextSourcesActionState: Equatable {
    case idle, working, done(String)

    var caption: String? {
        if case let .done(text) = self { return text }
        return nil
    }
}

struct NextSourcesActionRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .frame(width: 36, height: 36)
                .background(Ember.bubble, in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Ember.ink)
                Text(detail).font(.system(size: 13)).foregroundStyle(Ember.muted)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct NextFollowedSourceRow: View {
    let source: NextFollowedSource

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: source.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Ember.muted)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(source.title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Ember.ink)
                    .lineLimit(1)
                Text(caption)
                    .font(.system(size: 13))
                    .foregroundStyle(Ember.muted)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        var parts = [source.platformLabel]
        if source.waiting > 0 { parts.append("\(source.waiting) in Inbox") }
        if source.lastErrorCode != nil { parts.append("Not updating") }
        return parts.joined(separator: " · ")
    }
}

/// A podcast app's subscriptions file (OPML) followed in one go: every show in it becomes a
/// subscription, so new episodes arrive in Inbox. Steps for Overcast and Castro; the importer
/// reads any app's file.
enum NextPodcastExportApp: String, CaseIterable, Identifiable {
    case overcast, castro

    var id: String { rawValue }
    var title: String { self == .overcast ? "Overcast" : "Castro" }
    var steps: [String] {
        switch self {
        case .overcast: [
            "Open Overcast, tap the logo at the top left, then Settings.",
            "Scroll to the bottom and tap Export OPML, then Save to Files.",
            "Come back and choose that file. Zine follows every show in it.",
        ]
        case .castro: [
            "Open Castro and tap Settings.",
            "Tap User Data, then Export Subscriptions, then Save to Files.",
            "Come back and choose that file. Zine follows every show in it.",
        ]
        }
    }
    /// Only Overcast's scheme is known to open the app; Castro has no documented one.
    var openURL: URL? { self == .overcast ? URL(string: "overcast://") : nil }
}

struct NextOPMLImportView: View {
    let client: NextAPIClient
    var done: () -> Void = {}

    @State private var app: NextPodcastExportApp = .overcast
    @State private var picking = false
    @State private var state: NextSourcesActionState = .idle
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Ember.onAccent)
                        .frame(width: 52, height: 52)
                        .background(Ember.accent, in: .rect(cornerRadius: 12))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Bring your podcasts")
                            .font(.system(size: 24, weight: .bold))
                            .tracking(-0.7)
                            .foregroundStyle(Ember.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Your subscriptions file, about a minute")
                            .font(.system(size: 14))
                            .foregroundStyle(Ember.muted)
                    }
                }
                Picker("Podcast app", selection: $app) {
                    ForEach(NextPodcastExportApp.allCases) { app in
                        Text(app.title).tag(app)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("sources-opml-app")
                NextSourcesSteps(steps: app.steps)
                Text("Other podcast apps (Pocket Casts, Apple Podcasts via an exporter) make the same kind of file.")
                    .font(.system(size: 14))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if let appURL = app.openURL {
                        Button {
                            openURL(appURL)
                        } label: {
                            Text("Open \(app.title)")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Ember.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .padding(.horizontal, 18)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Ember.raised, in: .capsule)
                                .overlay { Capsule().strokeBorder(Ember.outline, lineWidth: 1) }
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.nextBookmark)
                        .accessibilityIdentifier("sources-opml-open-\(app.rawValue)")
                    }
                    NextSourcesPrimaryButton(
                        title: "Choose file", working: state == .working
                    ) { picking = true }
                    .accessibilityIdentifier("sources-opml-choose")
                }
                if let caption = state.caption {
                    Text(caption)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Ember.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $picking,
            allowedContentTypes: [UTType(filenameExtension: "opml") ?? .xml, .xml, .plainText, .data]
        ) { result in
            switch result {
            case let .success(url): importFile(url)
            case let .failure(error): state = .done(error.localizedDescription)
            }
        }
    }

    private func importFile(_ url: URL) {
        state = .working
        Task {
            do {
                let opml = try Self.read(url)
                let result = try await client.importOPML(opml)
                state = .done(result.summary)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                done()
            } catch let NextAPIError.service(status, _, _, _) where status == 422 {
                state = .done("That file has no podcast feeds in it. Export your subscriptions from your podcast app and try again.")
            } catch {
                state = .done(NextAPIClient.describe(error))
            }
        }
    }

    private static func read(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return String(decoding: data, as: UTF8.self)
    }
}

/// The channels you subscribe to on YouTube, to follow in Zine. Reads them with your Google
/// connection (the same one YouTube imports use), connecting it first if needed.
struct NextYouTubeChannelsView: View {
    let client: NextAPIClient
    var done: () -> Void = {}

    @State private var authorizer = ProviderAuthorizer()
    @State private var phase: Phase = .checking
    @State private var chosen: Set<String> = []
    @State private var state: NextSourcesActionState = .idle

    private enum Phase {
        case checking, needsConnection, loading, loaded([NextYouTubeChannel]), failed(String)
    }

    var body: some View {
        content
            .background(Ember.canvas.ignoresSafeArea())
            .navigationTitle("YouTube")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if case let .loaded(channels) = phase, !channels.isEmpty { followBar(channels) }
            }
            .task { await check() }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .checking, .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .needsConnection:
            VStack(alignment: .leading, spacing: 18) {
                Text("Follow the channels you already watch")
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.9)
                    .foregroundStyle(Ember.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Sign in with Google and Zine lists the channels you subscribe to. Pick the ones you want new videos from in your Inbox.")
                    .font(.system(size: 16))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
                NextSourcesPrimaryButton(title: "Connect YouTube", working: false) { connect() }
                    .accessibilityIdentifier("sources-youtube-connect")
                if let caption = state.caption {
                    Text(caption).font(.system(size: 14)).foregroundStyle(Ember.muted)
                }
                Spacer()
            }
            .padding(20)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        case let .failed(message):
            VStack(spacing: 14) {
                Text(message).font(.system(size: 15)).foregroundStyle(Ember.muted).multilineTextAlignment(.center)
                NextBookmarkOutlineButton(title: "Try again", palette: NextLibraryStyle.palette) {
                    Task { await check() }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .loaded(channels):
            if channels.isEmpty {
                Text("You don't subscribe to any channels on YouTube yet.")
                    .font(.system(size: 15))
                    .foregroundStyle(Ember.muted)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(channels) { channel in
                    Button { toggle(channel) } label: { row(channel) }
                        .disabled(channel.following)
                }
            }
        }
    }

    private func row(_ channel: NextYouTubeChannel) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: channel.imageUrl.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Ember.bubble
            }
            .frame(width: 40, height: 40)
            .clipShape(.circle)
            Text(channel.title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Ember.ink)
                .lineLimit(1)
            Spacer(minLength: 8)
            if channel.following {
                Text("Following").font(.system(size: 13)).foregroundStyle(Ember.muted)
            } else {
                Image(systemName: chosen.contains(channel.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(chosen.contains(channel.id) ? Ember.ink : Ember.muted)
            }
        }
        .contentShape(.rect)
        .accessibilityAddTraits(chosen.contains(channel.id) ? .isSelected : [])
    }

    private func followBar(_ channels: [NextYouTubeChannel]) -> some View {
        let open = channels.filter { !$0.following }
        let allChosen = !open.isEmpty && open.allSatisfy { chosen.contains($0.id) }
        return VStack(spacing: 8) {
            if let caption = state.caption {
                Text(caption).font(.system(size: 14, weight: .medium)).foregroundStyle(Ember.ink)
            }
            HStack(spacing: 12) {
                Button(allChosen ? "Clear" : "Choose all") {
                    chosen = allChosen ? [] : Set(open.map(\.id))
                }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .disabled(open.isEmpty)
                Spacer()
                NextSourcesPrimaryButton(
                    title: chosen.isEmpty ? "Follow" : "Follow \(chosen.count)", working: state == .working
                ) { follow(channels) }
                .disabled(chosen.isEmpty)
                .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            Ember.canvas.opacity(0.94).ignoresSafeArea()
                .overlay(alignment: .top) { Rectangle().fill(Ember.line).frame(height: 1) }
        }
    }

    private func toggle(_ channel: NextYouTubeChannel) {
        if chosen.contains(channel.id) { chosen.remove(channel.id) } else { chosen.insert(channel.id) }
    }

    private func check() async {
        phase = .checking
        let connected = (try? await client.connections())?.contains {
            $0.provider == NextImportProvider.youtube.connection && $0.status == "active"
        } ?? false
        if connected { await loadChannels() } else { phase = .needsConnection }
    }

    private func loadChannels() async {
        phase = .loading
        do {
            phase = .loaded(try await client.youtubeSubscriptions())
        } catch let NextAPIError.service(status, _, _, _) where status == 401 || status == 409 || status == 424 {
            phase = .needsConnection
        } catch {
            phase = .failed(NextAPIClient.describe(error))
        }
    }

    private func connect() {
        Task {
            do {
                let oauth = try ProviderOAuth.importConfiguration(for: .youtube, app: .current)
                let grant = try await authorizer.authorize(oauth)
                try await client.connectProvider(
                    NextImportProvider.youtube.connection, code: grant.code, codeVerifier: grant.codeVerifier,
                    redirectUri: grant.redirectUri, clientId: grant.clientID)
                await loadChannels()
            } catch is CancellationError {
            } catch {
                state = .done(error.localizedDescription)
            }
        }
    }

    private func follow(_ channels: [NextYouTubeChannel]) {
        let urls = channels.filter { chosen.contains($0.id) }.map(\.url)
        guard !urls.isEmpty else { return }
        state = .working
        Task {
            do {
                let result = try await client.followSources(urls: urls)
                state = .done(result.summary)
                chosen = []
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                done()
                if case .loaded = phase, let fresh = try? await client.youtubeSubscriptions() {
                    phase = .loaded(fresh)
                }
            } catch {
                state = .done(NextAPIClient.describe(error))
            }
        }
    }
}

struct NextSourcesSteps: View {
    let steps: [String]

    var body: some View {
        // Orange numerals on hairlines, as in the first run.
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 22))
                        .tracking(-0.6)
                        .foregroundStyle(Ember.accentText)
                        .frame(width: 28, alignment: .leading)
                    Text(step)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Ember.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(Ember.line).frame(height: 1) }
            }
        }
    }
}

struct NextSourcesPrimaryButton: View {
    let title: String
    let working: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if working { ProgressView().tint(Ember.canvas) }
                Text(title).font(.system(size: 17, weight: .semibold))
            }
            .foregroundStyle(Ember.canvas)
            .padding(.horizontal, 26)
            .frame(minHeight: 50)
            .frame(maxWidth: .infinity)
            .background(Ember.ink, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.nextBookmark)
        .disabled(working)
    }
}

/// "Your sources" in a sheet of its own, for Home, Inbox and People to open.
struct NextSourcesSheet: View {
    let client: NextAPIClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            NextSourcesView(client: client)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
