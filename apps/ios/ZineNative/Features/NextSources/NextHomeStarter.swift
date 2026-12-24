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
        // A stack, not a Group: on a Group with nothing in it `.task` never runs, so the zines
        // were never asked for and this row never showed.
        VStack(alignment: .leading, spacing: 0) {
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
        // Its own gap to what follows, so there is none while it is empty.
        .padding(.bottom, zines.isEmpty ? 0 : layout.blockGap)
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
    /// How often, and how many times, Home looks again while the first edition is being built.
    private static let pollSeconds: UInt64 = 20
    private static let polls = 15

    let saves: Int
    /// Home already shows an edition (a starter edition counts).
    var hasEdition = false
    /// Reloads Home, while the first edition is on its way.
    var reload: () async -> Void = {}
    @Environment(\.nextAPIClient) private var client
    @State private var sheet: Sheet?
    @State private var sources: [NextFollowedSource] = []
    @State private var reminder = ZineEditionReminder.shared
    @State private var offersReminder = false

    private enum Sheet: String, Identifiable {
        case sources, saving
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !sources.isEmpty && !hasEdition { building }
            Text(heading)
                .font(NextLibraryStyle.sectionTitle)
                .foregroundStyle(Ember.ink)
            Text(message)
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
        .sheet(item: $sheet, onDismiss: { Task { await refresh() } }) { sheet in
            switch sheet {
            case .sources:
                if let client { NextSourcesSheet(client: client) }
            case .saving:
                NextSavingLessonSheet()
            }
        }
        .task(id: hasEdition) { await watch() }
        .task(id: reminder.followedSources) { await offerReminder() }
        .background {
            // Its own anchor, so it never competes with the sources sheet.
            Color.clear.sheet(isPresented: $offersReminder, onDismiss: { reminder.markAsked() }) {
                NextEditionReminderSheet(sources: sources) { offersReminder = false }
            }
        }
        .accessibilityIdentifier("home-starter")
    }

    /// After a follow, once Home is in front again: offer tomorrow's edition as a notification,
    /// if notifications were never asked about.
    private func offerReminder() async {
        guard reminder.followedSources > 0, sheet == nil else { return }
        await ZinePush.shared.refreshAuthorization()
        guard ZinePush.shared.authorization == .notDetermined else {
            reminder.markAsked()
            return
        }
        await refresh()
        offersReminder = true
    }

    private var heading: String {
        if !sources.isEmpty { return "Follow more" }
        return saves == 0 ? "Fill your Home" : "Keep it coming"
    }

    private var message: String {
        if !sources.isEmpty {
            let count = sources.count == 1 ? "the source" : "the \(sources.count) sources"
            return "Your starter edition comes from \(count) you follow. Zine makes you a daily edition of your own once you've saved \(Self.threshold)."
        }
        return saves == 0
            ? "Home is built from what you save and follow. Start with what you already listen to and watch."
            : "Home gets better with every save. Zine makes you a daily edition once there are \(Self.threshold)."
    }

    /// The first minutes after following: each source ticks off as its recent episodes land, and
    /// Home replaces this with the starter edition on its own.
    private var building: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your first edition")
                .font(.system(size: 12, weight: .bold))
                .textCase(.uppercase)
                .tracking(0.9)
                .foregroundStyle(Ember.accentText)
            Text(sources.count == 1
                ? "Pulling recent episodes from the source you follow"
                : "Pulling recent episodes from the \(sources.count) sources you follow")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Ember.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("It takes a few minutes. Home fills in on its own.")
                .font(.system(size: 14))
                .foregroundStyle(Ember.muted)
            VStack(spacing: 0) {
                ForEach(Array(sources.prefix(8).enumerated()), id: \.element.id) { index, source in
                    if index > 0 { Divider().overlay(Ember.line) }
                    HStack(spacing: 10) {
                        Image(systemName: source.symbol)
                            .font(.system(size: 15))
                            .foregroundStyle(Ember.muted)
                            .frame(width: 22)
                        Text(source.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Ember.ink)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(state(source))
                            .font(.system(size: 13, weight: source.lastSuccessAt != nil ? .bold : .medium))
                            .foregroundStyle(source.lastSuccessAt != nil ? Ember.accentText : Ember.muted)
                    }
                    .padding(.vertical, 10)
                }
            }
        }
        .padding(18)
        .background(Ember.bubble, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home-first-edition")
    }

    private func state(_ source: NextFollowedSource) -> String {
        if source.lastSuccessAt != nil { return "Ready" }
        if source.lastErrorCode != nil { return "Couldn't reach it" }
        return "Fetching…"
    }

    private func refresh() async {
        guard let client, let list = try? await client.followedSources() else { return }
        sources = list
    }

    /// Reads the followed sources, and while they exist without an edition, looks again every
    /// `pollSeconds` (both the sources and Home), so the edition appears without a pull.
    private func watch() async {
        await refresh()
        guard !hasEdition else { return }
        for _ in 0..<Self.polls {
            guard !sources.isEmpty else { return }
            try? await Task.sleep(nanoseconds: Self.pollSeconds * 1_000_000_000)
            if Task.isCancelled { return }
            await refresh()
            await reload()
        }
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

/// The offer after a first follow (docs/starter-edition.md): one notification the next morning.
/// Only "Send me tomorrow's edition" brings up iOS's own prompt.
struct NextEditionReminderSheet: View {
    let sources: [NextFollowedSource]
    let close: () -> Void
    @State private var asking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(sources.count == 1 ? "Following 1 source" : "Following \(sources.count) sources")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Ember.ink)
            Text("Your first edition is on its way to Home. Want tomorrow's at 8 AM, with whatever they post overnight?")
                .font(.system(size: 16))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button {
                ActionRowHaptics.play()
                asking = true
                Task {
                    await ZinePush.shared.requestPermission()
                    close()
                }
            } label: {
                Text("Send me tomorrow's edition")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Ember.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Ember.accent, in: .capsule)
            }
            .buttonStyle(.plain)
            .disabled(asking)
            .accessibilityIdentifier("edition-reminder-allow")
            Button("Not now") { close() }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Ember.muted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("edition-reminder-later")
        }
        .padding(24)
        .presentationDetents([.height(320)])
        .presentationBackground(Ember.canvas)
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
