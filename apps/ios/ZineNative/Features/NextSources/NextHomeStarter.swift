import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// Zines others sent you, at the top of Home's All page: one tile each, opening the zine again.
/// Shows nothing until something was sent. Reads `GET /v1/zines-received` on its own, so Home's
/// pages are not redrawn for it.
struct NextReceivedZinesRail: View {
    let layout: NextHomeLayout
    @Environment(\.nextAPIClient) private var client
    @State private var zines: [NextReceivedZine] = []
    @State private var open: NextZineLinkRequest?

    var body: some View {
        Group {
            if !zines.isEmpty, let client {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Sent to you")
                        .font(NextLibraryStyle.sectionTitle)
                        .foregroundStyle(Ember.ink)
                        .accessibilityAddTraits(.isHeader)
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(zines) { zine in
                                Button { open = NextZineLinkRequest(code: zine.code) } label: { tile(zine) }
                                    .buttonStyle(.nextBookmark)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
                .fullScreenCover(item: $open) { request in
                    NextZineReaderView(code: request.code, client: client, saved: {})
                }
            }
        }
        .task { await load() }
        .accessibilityIdentifier("home-sent-to-you")
    }

    private func tile(_ zine: NextReceivedZine) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(zine.author.name.map { "From \($0)" } ?? "A zine")
                .font(.system(size: 12, weight: .semibold))
                .textCase(.uppercase)
                .tracking(0.5)
                .foregroundStyle(Ember.accentText)
                .lineLimit(1)
            Text(zine.title)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Ember.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Text(zine.items == 1 ? "1 item" : "\(zine.items) items")
                .font(.system(size: 13))
                .foregroundStyle(Ember.muted)
        }
        .padding(14)
        .frame(width: min(240, layout.pageWidth * 0.62), height: 124, alignment: .topLeading)
        .background(Ember.bubble, in: .rect(cornerRadius: 18))
    }

    private func load() async {
        guard let client, let list = try? await client.receivedZines() else { return }
        zines = list
    }
}

/// Home with little in it: the ways to fill it, instead of a bare "Nothing saved yet". Shown on
/// the All page while you have fewer than `NextHomeStarter.threshold` saves.
struct NextHomeStarter: View {
    static let threshold = 8

    let saves: Int
    @Environment(\.nextAPIClient) private var client
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case sources, saving
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(saves == 0 ? "Fill your Home" : "Keep it coming")
                .font(NextLibraryStyle.sectionTitle)
                .foregroundStyle(Ember.ink)
            Text(saves == 0
                ? "Home is built from what you save and follow. Start with what you already listen to and watch."
                : "Home gets better with every save. Zine makes you a daily edition once there are \(Self.threshold).")
                .font(.system(size: 15))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                row("headphones", "Follow your podcasts", "From Overcast or any podcast app") { sheet = .sources }
                Divider().overlay(Ember.line)
                row("play.rectangle", "Follow YouTube channels", "Pick from your subscriptions") { sheet = .sources }
                Divider().overlay(Ember.line)
                row("square.and.arrow.up", "Save from any app", "Share, then Zine") { sheet = .saving }
            }
            .background(Ember.bubble, in: .rect(cornerRadius: 18))
        }
        .padding(.vertical, 8)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .sources:
                if let client { NextSourcesSheet(client: client) }
            case .saving:
                NextSavingLessonSheet()
            }
        }
        .accessibilityIdentifier("home-starter")
    }

    private func row(_ symbol: String, _ title: String, _ detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                NextSourcesActionRow(symbol: symbol, title: title, detail: detail)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Ember.muted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.zineHaptic)
    }
}

/// How to save from another app, on its own.
struct NextSavingLessonSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Anything worth coming back to, from Instagram, Reddit, YouTube, Overcast, Safari or a group chat:")
                        .font(.system(size: 17))
                        .foregroundStyle(Ember.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    NextSourcesSteps(steps: [
                        "Tap Share (the square with the arrow, or Share in the ••• menu).",
                        "Tap Zine. If it isn't in the row, scroll right, tap More, and turn Zine on.",
                        "It lands on Home. You can also paste a link with + in Library.",
                    ])
                }
                .padding(20)
            }
            .background(Ember.canvas.ignoresSafeArea())
            .navigationTitle("Save from any app")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
