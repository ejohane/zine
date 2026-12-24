import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

// Pieces the zine screens share: the system share sheet for a link, a zine's cover, its tile on
// the Library page and the Library's Zines shelf.

/// A link to hand to the system share sheet, with a line of text to go with it.
struct NextZineShareItem: Identifiable {
    let id = UUID()
    let url: URL
    let message: String
}

/// The system share sheet (Messages first on a phone), for a link minted just before it shows.
struct NextZineActivityView: UIViewControllerRepresentable {
    let item: NextZineShareItem

    func makeUIViewController(context: Context) -> UIActivityViewController {
        // With no message, the link alone, so Messages shows only its preview.
        UIActivityViewController(
            activityItems: item.message.isEmpty ? [item.url] : [item.message, item.url],
            applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension NextAPIClient {
    /// An item's picture through the API's public image proxy.
    func itemPicture(_ itemID: String) -> URL {
        baseURL.appending(path: "v1/img/items/\(itemID)/thumbnail")
    }
}

/// A zine's cover: its first four pictures as a 2x2 mosaic, rounded as one. A lone picture fills it.
struct NextZineCover: View {
    let itemIDs: [String]
    let side: CGFloat
    let client: NextAPIClient

    var body: some View {
        let gap: CGFloat = 2
        let cell = max(0, (side - gap) / 2)
        Group {
            if itemIDs.count == 1 {
                picture(itemIDs[0], side: side)
            } else {
                VStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: gap) {
                            ForEach(0..<2, id: \.self) { column in
                                let index = row * 2 + column
                                if itemIDs.indices.contains(index) {
                                    picture(itemIDs[index], side: cell)
                                } else {
                                    Ember.bubble.frame(width: cell, height: cell)
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: ZineNextTokens.Radius.media))
        .overlay {
            if itemIDs.isEmpty {
                Image(systemName: "newspaper")
                    .font(.system(size: side * 0.22, weight: .regular))
                    .foregroundStyle(Ember.muted)
            }
        }
        .accessibilityHidden(true)
    }

    private func picture(_ itemID: String, side: CGFloat) -> some View {
        CachedRemoteImage(
            url: client.itemPicture(itemID), targetSize: CGSize(width: side, height: side)) { Ember.bubble }
            .frame(width: side, height: side)
            .clipped()
    }
}

/// "Published", "Draft · 6 items".
enum NextZineText {
    static func status(_ zine: NextZineSummary) -> String {
        let count = zine.itemCount == 1 ? "1 item" : "\(zine.itemCount) items"
        return zine.published == nil ? "Draft · \(count)" : "Published · \(count)"
    }

    /// The signed-in person's name as the zine is signed: first name, else the full name.
    static func authorName(first: String?, last: String?) -> String? {
        let first = first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !first.isEmpty { return first }
        let last = last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return last.isEmpty ? nil : last
    }
}

/// A zine on the Library page: the cover, its title and where it stands. Opens the editor.
struct NextZineTile: View {
    let zine: NextZineSummary
    let side: CGFloat
    let client: NextAPIClient
    let cache: NextItemCache?
    let changed: () -> Void

    var body: some View {
        NavigationLink {
            NextZineEditorView(id: zine.id, title: zine.title, client: client, cache: cache, changed: changed)
                .zineTabStackPage()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                NextZineCover(itemIDs: zine.coverItemIds, side: side, client: client)
                    .overlay(alignment: .topLeading) {
                        if zine.published != nil {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Ember.onAccent)
                                .frame(width: 24, height: 24)
                                .background(Ember.accent, in: .circle)
                                .padding(8)
                        }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(zine.title)
                        .font(.system(size: 16))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(1)
                    Text(NextZineText.status(zine))
                        .font(.system(size: 14))
                        .foregroundStyle(Ember.muted)
                        .lineLimit(1)
                }
            }
            .frame(width: side, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library-zine-\(zine.id)")
    }
}

/// A zine a friend sent, beside your own on the Library page: the cover, its title and who it is
/// from. Opens the zine to read.
private struct NextReceivedZineTile: View {
    let zine: NextReceivedZine
    let side: CGFloat
    let client: NextAPIClient
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                NextZineCover(itemIDs: zine.coverPictures, side: side, client: client)
                VStack(alignment: .leading, spacing: 1) {
                    Text(zine.title)
                        .font(.system(size: 16))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(1)
                    Text(zine.sender)
                        .font(.system(size: 14))
                        .foregroundStyle(Ember.muted)
                        .lineLimit(1)
                }
            }
            .frame(width: side, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.nextBookmark)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library-received-zine-\(zine.code)")
    }
}

/// The Library's Zines: a tile for each of yours, then for each one a friend sent, or a line on
/// what a zine is with a way to start one.
struct NextZineShelf: View {
    let zines: [NextZineSummary]
    let received: [NextReceivedZine]
    let columns: [GridItem]
    let side: CGFloat
    let client: NextAPIClient
    let cache: NextItemCache?
    let newZine: () -> Void
    let changed: () -> Void
    @State private var reading: NextZineLinkRequest?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NextLibrarySectionHeader(title: "Zines") {
                Button(action: newZine) {
                    NextLibrarySeeAllLabel(text: "New zine")
                }
                .buttonStyle(.nextBookmark)
                .accessibilityIdentifier("library-new-zine-inline")
            }
            if zines.isEmpty && received.isEmpty {
                Button(action: newZine) {
                    HStack(spacing: 14) {
                        Image(systemName: "newspaper")
                            .font(.system(size: 20))
                            .foregroundStyle(Ember.accent)
                            .frame(width: 44, height: 44)
                            .background(Ember.canvas, in: .circle)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Make a zine")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Ember.ink)
                            Text("Lay out your favorite saves like Home and text it to a friend.")
                                .font(.system(size: 14))
                                .foregroundStyle(Ember.muted)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(Ember.bubble, in: .rect(cornerRadius: 18))
                    .contentShape(.rect)
                }
                .buttonStyle(.nextBookmark)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                    ForEach(zines) { zine in
                        NextZineTile(zine: zine, side: side, client: client, cache: cache, changed: changed)
                    }
                    ForEach(received) { zine in
                        NextReceivedZineTile(zine: zine, side: side, client: client) {
                            reading = NextZineLinkRequest(code: zine.code)
                        }
                    }
                }
            }
        }
        .fullScreenCover(item: $reading) { request in
            NextZineReaderView(code: request.code, client: client, saved: {})
        }
    }
}
