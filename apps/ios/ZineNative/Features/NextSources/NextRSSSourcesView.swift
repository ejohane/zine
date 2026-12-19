import SwiftUI
import UIKit
import UniformTypeIdentifiers

private typealias Ember = ZineNextTokens.Colors

/// RSS as a source of its own: bring every feed from a reader (NetNewsWire's Export
/// Subscriptions, or any reader's OPML), or follow one blog or feed by its address. Each feed
/// becomes its own subscription, and new posts arrive in Inbox. apps/api/docs/following.md.
struct NextRSSSourcesView: View {
    let client: NextAPIClient
    var done: () -> Void = {}

    @State private var picking = false
    @State private var importState: NextSourcesActionState = .idle
    /// How far a big import has got, shown while it is still working.
    @State private var importProgress: String?
    @State private var link = ""
    @State private var linkState: NextSourcesActionState = .idle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                Text("From your feed reader")
                    .font(.system(size: 13, weight: .semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(Ember.muted)
                    .padding(.top, 6)
                NextSourcesSteps(steps: [
                    "In NetNewsWire, tap Settings, then Export Subscriptions.",
                    "Pick your account if asked, then Save to Files.",
                    "Come back and choose that file. Zine follows every feed in it.",
                ])
                Text("Other readers (Reeder, Feedly, Inoreader, Feedbin) export the same kind of OPML file.")
                    .font(.system(size: 14))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
                NextSourcesPrimaryButton(
                    title: importState == .working ? "Following feeds" : "Choose export file",
                    working: importState == .working
                ) { picking = true }
                .accessibilityIdentifier("sources-rss-choose")
                if let caption = importState == .working ? importProgress : importState.caption {
                    Text(caption)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Ember.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("sources-rss-import-result")
                }

                Text("Or one blog or feed")
                    .font(.system(size: 13, weight: .semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(Ember.muted)
                    .padding(.top, 14)
                linkField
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
            case let .failure(error): importState = .done(error.localizedDescription)
            }
        }
        .accessibilityIdentifier("next-rss-sources-page")
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "dot.radiowaves.up.forward")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                // The feed icon's own orange: the format's colour, not the app's accent.
                .background(Color(red: 0.95, green: 0.45, blue: 0.13), in: .rect(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("RSS & blogs")
                    .font(.system(size: 24, weight: .bold))
                    .tracking(-0.7)
                    .foregroundStyle(Ember.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Every feed you follow becomes its own source")
                    .font(.system(size: 14))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var linkField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TextField("Paste a blog or feed address", text: $link)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit(followLink)
                    .font(.system(size: 16))
                    .foregroundStyle(Ember.ink)
                if linkState == .working {
                    ProgressView()
                } else {
                    Button("Follow", action: followLink)
                        .font(.system(size: 16, weight: .semibold))
                        .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            .background(Ember.raised, in: .capsule)
            .overlay { Capsule().strokeBorder(Ember.outline, lineWidth: 1) }
            if let caption = linkState.caption {
                Text(caption)
                    .font(.system(size: 14))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("sources-rss-follow-link")
    }

    private func importFile(_ url: URL) {
        importState = .working
        importProgress = nil
        Task {
            do {
                let opml = try Self.read(url)
                let result = try await client.importOPML(opml) { finished, total in
                    importProgress = "Followed \(finished) of \(total) feeds so far…"
                }
                importState = .done(Self.summary(result))
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                done()
            } catch let NextAPIError.service(status, _, _, _) where status == 422 {
                importState = .done("That file has no feeds in it. In NetNewsWire, use Settings, Export Subscriptions, and try again.")
            } catch {
                importState = .done(NextAPIClient.describe(error))
            }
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
                    linkState = .done("Zine couldn't find a feed there. Try the blog's home page or its feed address.")
                } else {
                    linkState = .done(result.summary)
                    link = ""
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
                done()
            } catch {
                linkState = .done(NextAPIClient.describe(error))
            }
        }
    }

    /// A reader import's outcome in feeds, not "sources".
    static func summary(_ result: NextFollowResult) -> String {
        var parts: [String] = []
        if result.followed > 0 { parts.append(result.followed == 1 ? "Following 1 new feed" : "Following \(result.followed) new feeds") }
        if result.already > 0 { parts.append("\(result.already) already followed") }
        if result.failed > 0 { parts.append(result.failed == 1 ? "1 couldn’t be read" : "\(result.failed) couldn’t be read") }
        if parts.isEmpty { return "Nothing new to follow" }
        return parts.joined(separator: " · ")
    }

    private static func read(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return String(decoding: data, as: UTF8.self)
    }
}
