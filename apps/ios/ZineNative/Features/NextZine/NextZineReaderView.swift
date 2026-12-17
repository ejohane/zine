import ClerkKit
import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// A zine someone sent: opened from its link, laid out like Home. Opening a personal link joins
/// you and its sender in each other's circle and uses the link up; a link someone else already
/// opened shows only its title and who it is from. Cards open the original; Save all adds every
/// item to your own library.
struct NextZineReaderView: View {
    let code: String
    let client: NextAPIClient
    /// Called once saves landed, so the Library and Home read again.
    let saved: () -> Void
    /// Called once the zine has opened (the welcome's first step says so only then).
    var opened: (NextSharedZine) -> Void = { _ in }

    @State private var phase: Phase = .loading
    @State private var saveState: SaveState = .idle
    @State private var followState: NextSourcesActionState = .idle
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private enum Phase {
        case loading
        case loaded(NextSharedZine)
        /// Someone else opened this personal link first.
        case spent(title: String?, author: String?)
        case failed(String)
    }

    private enum SaveState: Equatable {
        case idle, saving, saved(Int), failed
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let layout = NextHomeLayout(pageWidth: proxy.size.width)
                ScrollView {
                    content(layout)
                        .padding(.horizontal, layout.margin)
                        .padding(.top, 8)
                        .padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
            }
            .background(Ember.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if case let .loaded(zine) = phase, !(zine.sections ?? []).isEmpty { saveBar(zine) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            }
            .task { await load() }
        }
    }

    @ViewBuilder
    private func content(_ layout: NextHomeLayout) -> some View {
        switch phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 320)
        case let .failed(message):
            notice(title: "This zine didn't open", body: message, retry: true)
        case let .spent(title, author):
            let name = author ?? "the sender"
            VStack(alignment: .leading, spacing: 12) {
                if let author { kicker("From \(author)") }
                Text(title ?? "A zine")
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-0.04 * 34)
                    .foregroundStyle(Ember.ink)
                Text("This link was made for someone else and has already been opened. Ask \(name) for your own link.")
                    .font(.system(size: 17))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 24)
        case let .loaded(zine):
            LazyVStack(alignment: .leading, spacing: layout.blockGap) {
                VStack(alignment: .leading, spacing: 10) {
                    if let name = zine.author.name { kicker("From \(name)") }
                    Text(zine.title)
                        .font(.system(size: 34, weight: .bold))
                        .tracking(-0.04 * 34)
                        .foregroundStyle(Ember.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let intro = zine.intro, !intro.isEmpty {
                        Text(intro)
                            .font(.system(size: 17))
                            .foregroundStyle(Ember.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.bottom, 4)
                NextHomeElementsView(
                    elements: NextZineFeed.elements(NextZineFeed.sections(zine)), layout: layout,
                    transition: nil, page: .all, open: { item, _ in openURL(item.url) })
            }
        }
    }

    private func kicker(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(Ember.accentText)
    }

    private func notice(title: String, body: String, retry: Bool) -> some View {
        VStack(spacing: 14) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Ember.ink)
            Text(body)
                .font(.system(size: 15))
                .foregroundStyle(Ember.muted)
                .multilineTextAlignment(.center)
            if retry {
                NextBookmarkOutlineButton(title: "Try again", palette: NextLibraryStyle.palette) {
                    Task { await load() }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 320)
    }

    private func saveBar(_ zine: NextSharedZine) -> some View {
        let count = (zine.sections ?? []).reduce(0) { $0 + $1.cards.count }
        return VStack(alignment: .leading, spacing: 8) {
            Text(isSaved || saveState == .failed ? saveCaption(count) : followState.caption ?? saveCaption(count))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                // Follows the shows, channels and publications behind the cards, so what they put out
                // next arrives in your Inbox (how the sender gets informed, now yours too).
                Button { followSources() } label: {
                    HStack(spacing: 8) {
                        if followState == .working {
                            ProgressView().tint(Ember.ink)
                        } else {
                            Image(systemName: followState.caption == nil ? "plus" : "checkmark")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        Text("Follow sources")
                            .font(.system(size: 17, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(Ember.ink)
                    .padding(.horizontal, 18)
                    .frame(height: 50)
                    .frame(maxWidth: .infinity)
                    .background(Ember.bubble, in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.nextBookmark)
                .disabled(followState != .idle)
                .accessibilityIdentifier("zine-follow-sources")
                Button { saveAll(zine) } label: {
                    HStack(spacing: 8) {
                        if saveState == .saving {
                            ProgressView().tint(Ember.canvas)
                        } else {
                            Image(systemName: isSaved ? "checkmark" : "bookmark.fill")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        Text(isSaved ? "Saved" : "Save all")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .foregroundStyle(Ember.canvas)
                    .padding(.horizontal, 18)
                    .frame(height: 50)
                    .frame(maxWidth: .infinity)
                    .background(Ember.ink, in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.nextBookmark)
                .disabled(saveState == .saving || isSaved)
                .accessibilityIdentifier("zine-save-all")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background {
            Ember.canvas.opacity(0.94).ignoresSafeArea()
                .overlay(alignment: .top) { Rectangle().fill(Ember.line).frame(height: 1) }
        }
    }

    private var isSaved: Bool {
        if case .saved = saveState { return true }
        return false
    }

    private func saveCaption(_ count: Int) -> String {
        switch saveState {
        case let .saved(n): n == 1 ? "1 save added to your library" : "\(n) saves added to your library"
        case .failed: "Some didn't save. Try again."
        default: count == 1 ? "1 item" : "\(count) items"
        }
    }

    // MARK: Work

    private func load() async {
        phase = .loading
        let name = NextZineText.authorName(first: Clerk.shared.user?.firstName, last: Clerk.shared.user?.lastName)
        do {
            let zine = try await client.openZineLink(code: code, name: name)
            phase = .loaded(zine)
            opened(zine)
        } catch let NextAPIError.service(status, _, message, _) where status == 410 || status == 404 {
            if status == 410, let preview = try? await client.zineLinkPreview(code: code) {
                phase = .spent(title: preview.title, author: preview.author.name)
            } else if status == 410 {
                phase = .spent(title: nil, author: nil)
            } else {
                phase = .failed(message.isEmpty ? "This link doesn't work anymore." : message)
            }
        } catch {
            phase = .failed(NextAPIClient.describe(error))
        }
    }

    private func followSources() {
        followState = .working
        Task {
            do {
                let result = try await client.followZineSources(code: code)
                followState = .done(result.followed + result.already == 0
                    ? "Nothing here Zine can follow yet."
                    : result.summary + ". New ones arrive in Inbox.")
                if result.followed > 0 { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            } catch {
                followState = .done(NextAPIClient.describe(error))
            }
        }
    }

    private func saveAll(_ zine: NextSharedZine) {
        let urls = (zine.sections ?? []).flatMap(\.cards).compactMap { URL(string: $0.card.content.url) }
        let shares = BookmarkShareClient.live(
            baseURL: client.baseURL, session: client.session,
            tokenProvider: { try await client.tokenProvider() })
        saveState = .saving
        Task {
            var landed = 0
            for url in urls {
                if (try? await shares.save(url, [], "zine-\(code)-\(url.absoluteString.hashValue)")) != nil {
                    landed += 1
                }
            }
            saveState = landed == urls.count ? .saved(landed) : .failed
            if landed > 0 {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                saved()
            }
        }
    }
}
