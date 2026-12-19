import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// One item someone shared by link (`myzine.app/s/<code>`): its picture, title, who made it and a
/// few lines about it, with Open (the original) and Save (to your own library). Nothing else
/// happens: it lands in nobody's Inbox and connects nobody. apps/api/docs/item-shares.md.
struct NextSharedItemView: View {
    let code: String
    let client: NextAPIClient
    /// Called once the save landed, so the Library and Home read again.
    let saved: () -> Void
    /// Opens the reader's own copy of the item (its bookmark page) after saving.
    let openSaved: (String) -> Void

    @State private var phase: Phase = .loading
    @State private var saveState: SaveState = .idle
    /// One key per save the reader asks for, kept only for retrying that save: a fixed key would
    /// replay an earlier save they have since deleted.
    @State private var saveKey: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private enum Phase {
        case loading
        case loaded(NextSharedItem)
        case failed(String, retry: Bool)
    }

    private enum SaveState: Equatable {
        case idle, saving, saved(itemID: String), failed
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .frame(maxWidth: 560, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .background(Ember.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if case let .loaded(shared) = phase { actionBar(shared) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                }
            }
            .task { await load() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 320)
        case let .failed(message, retry):
            VStack(spacing: 14) {
                Text("This link didn't open")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                Text(message)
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
        case let .loaded(shared):
            loaded(shared)
        }
    }

    private func loaded(_ shared: NextSharedItem) -> some View {
        let content = shared.card.content
        return VStack(alignment: .leading, spacing: 14) {
            Text(shared.author.name.map { "From \($0)" } ?? "Shared with you")
                .font(.system(size: 13, weight: .semibold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(Ember.accentText)
            if let picture = content.thumbnail.flatMap(URL.init(string:)) {
                GeometryReader { proxy in
                    CachedRemoteImage(
                        url: picture,
                        targetSize: CGSize(width: proxy.size.width, height: proxy.size.height)
                    ) { Ember.bubble }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                }
                .aspectRatio(Self.pictureRatio(type: content.type), contentMode: .fit)
                .clipShape(.rect(cornerRadius: ZineNextTokens.Radius.media))
                .accessibilityHidden(true)
            }
            Text(content.title?.isEmpty == false ? content.title! : content.url)
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.04 * 30)
                .foregroundStyle(Ember.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let meta = Self.meta(shared.card) {
                Text(meta)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ember.ink)
            }
            if let blurb = Self.blurb(content) {
                Text(blurb)
                    .font(.system(size: 17))
                    .foregroundStyle(Ember.muted)
                    .lineLimit(8)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionBar(_ shared: NextSharedItem) -> some View {
        HStack(spacing: 10) {
            Button {
                if let url = URL(string: shared.card.content.url) { openURL(url) }
            } label: {
                Label("Open", systemImage: Self.openSymbol(type: shared.card.content.type))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Ember.bubble, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.nextBookmark)
            .accessibilityIdentifier("shared-item-open")
            Button { saveOrOpen(shared) } label: {
                HStack(spacing: 8) {
                    if saveState == .saving {
                        ProgressView().tint(Ember.canvas)
                    } else {
                        Image(systemName: saveSymbol)
                            .font(.system(size: 15, weight: .semibold))
                    }
                    Text(saveTitle)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(Ember.canvas)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Ember.ink, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.nextBookmark)
            .disabled(saveState == .saving)
            .accessibilityIdentifier("shared-item-save")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background {
            Ember.canvas.opacity(0.94).ignoresSafeArea()
                .overlay(alignment: .top) { Rectangle().fill(Ember.line).frame(height: 1) }
        }
    }

    private var saveTitle: String {
        switch saveState {
        case .saved: "View in Zine"
        case .failed: "Try again"
        default: "Save"
        }
    }

    private var saveSymbol: String {
        if case .saved = saveState { return "checkmark" }
        return "bookmark.fill"
    }

    // MARK: Text

    /// Video and episode pictures keep their shape; anything else is shown wide.
    static func pictureRatio(type: String) -> CGFloat {
        switch type {
        case "podcast_episode", "podcast", "book": 1
        default: 16.0 / 9.0
        }
    }

    static func openSymbol(type: String) -> String {
        switch type {
        case "video", "podcast_episode", "podcast": "play.fill"
        default: "arrow.up.right"
        }
    }

    /// "Latent Space · 1 hr 12 min", "Stratechery · 9 min read".
    static func meta(_ card: NextHomeCard) -> String? {
        var parts: [String] = []
        let creator = card.content.creator?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !creator.isEmpty { parts.append(creator) }
        if let seconds = card.content.durationSeconds, seconds >= 60 {
            let minutes = Int((seconds / 60).rounded())
            parts.append(minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min" : "\(minutes) min")
        } else if let read = card.content.readMinutes {
            parts.append("\(read) min read")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func blurb(_ content: NextContent) -> String? {
        [content.summary, content.description, content.preview]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    // MARK: Work

    private func load() async {
        phase = .loading
        do {
            phase = .loaded(try await client.sharedItem(code: code))
        } catch let NextAPIError.service(status, _, _, _) where status == 404 {
            phase = .failed("This link doesn't work anymore. Ask whoever sent it for a new one.", retry: false)
        } catch {
            phase = .failed(NextAPIClient.describe(error), retry: true)
        }
    }

    private func saveOrOpen(_ shared: NextSharedItem) {
        if case let .saved(itemID) = saveState {
            dismiss()
            openSaved(itemID)
            return
        }
        guard let url = URL(string: shared.card.content.url) else { return }
        let shares = BookmarkShareClient.live(
            baseURL: client.baseURL, session: client.session,
            tokenProvider: { try await client.tokenProvider() })
        let key = saveKey ?? "shared-\(code)-\(UUID().uuidString.lowercased())"
        saveKey = key
        saveState = .saving
        Task {
            do {
                let result = try await shares.save(url, [], key)
                saveKey = nil
                saveState = .saved(itemID: result.itemID)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                saved()
            } catch {
                saveState = .failed
            }
        }
    }
}
