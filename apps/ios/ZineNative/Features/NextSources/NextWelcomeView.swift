import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// First run for a new account (friends alpha, stage 2), in place of the legacy source picker:
/// open the zine a friend sent, bring your podcasts and YouTube channels, and learn the one habit
/// Zine runs on (Share, then Zine). Every step can be skipped; each can be done later from
/// Settings, Your sources.
struct NextWelcomeView: View {
    let client: NextAPIClient
    /// A zine link tapped before or during sign-up: opened from the first step.
    @Binding var pendingZineLink: NextZineLinkRequest?
    let finished: () -> Void

    @State private var step: Step = .zine
    @State private var openZine: NextZineLinkRequest?
    @State private var openedZine = false
    @State private var pasteFailure: String?

    enum Step: Int, CaseIterable {
        case zine, podcasts, youtube, saving
    }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .zine: zineStep
                case .podcasts: NextOPMLImportView(client: client)
                case .youtube: NextYouTubeChannelsView(client: client)
                case .saving: savingStep
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .toolbar {
                ToolbarItem(placement: .principal) { dots }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Skip") { finished() }
                        .accessibilityIdentifier("welcome-skip")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .background(Ember.canvas.ignoresSafeArea())
        }
        .fullScreenCover(item: $openZine, onDismiss: { openedZine = true }) { request in
            NextZineReaderView(code: request.code, client: client, saved: {})
        }
        .onAppear(perform: openPending)
        .onChange(of: pendingZineLink) { openPending() }
        .accessibilityIdentifier("next-welcome")
    }

    private func openPending() {
        guard let request = pendingZineLink else { return }
        pendingZineLink = nil
        openZine = request
    }

    // MARK: Steps

    private var zineStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Welcome to Zine")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Ember.ink)
                Text("One place for the podcasts, videos and reading you get through, and a way to pass the best of it to friends as a zine.")
                    .font(.system(size: 17))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 12) {
                    Text(openedZine ? "Zine opened" : "Got a zine link from a friend?")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Ember.ink)
                    Text(openedZine
                        ? "You'll find it on Home under Sent to you, with a button to follow its sources."
                        : "Copy the link from your messages and paste it here to open it.")
                        .font(.system(size: 15))
                        .foregroundStyle(Ember.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    PasteButton(payloadType: String.self) { strings in
                        paste(strings.first)
                    }
                    .buttonBorderShape(.capsule)
                    .tint(Ember.ink)
                    .accessibilityIdentifier("welcome-paste-zine")
                    if let pasteFailure {
                        Text(pasteFailure).font(.system(size: 14)).foregroundStyle(Ember.muted)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Ember.bubble, in: .rect(cornerRadius: 20))
                .padding(.top, 8)
            }
            .padding(20)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var savingStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Save from any app")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(Ember.ink)
                Text("The one habit Zine runs on. Anything worth coming back to, from Instagram, Reddit, YouTube, Overcast, X, Safari or a group chat:")
                    .font(.system(size: 17))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
                NextSourcesSteps(steps: [
                    "Tap Share (the square with the arrow, or Share in the ••• menu).",
                    "Tap Zine. If it isn't in the row, scroll right, tap More, and turn Zine on (drag it near the front while you're there).",
                    "That's it. It lands on Home, and Zine builds you a daily edition from what you save.",
                ])
                Text("You can also paste a link with + in Library.")
                    .font(.system(size: 15))
                    .foregroundStyle(Ember.muted)
            }
            .padding(20)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Chrome

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(Step.allCases, id: \.self) { item in
                Circle()
                    .fill(item == step ? Ember.ink : Ember.line)
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if step != .zine {
                Button("Back") { move(-1) }
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .padding(.horizontal, 8)
            }
            NextSourcesPrimaryButton(title: step == .saving ? "Start" : "Next", working: false) {
                if step == .saving { finished() } else { move(1) }
            }
            .accessibilityIdentifier("welcome-next")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Ember.canvas.opacity(0.94).ignoresSafeArea())
    }

    private func move(_ delta: Int) {
        guard let next = Step(rawValue: step.rawValue + delta) else { return }
        withAnimation(.smooth) { step = next }
    }

    private func paste(_ text: String?) {
        // A link copied from Messages, alone or inside the message's text.
        let words = (text ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        if let code = words.lazy.compactMap({ URL(string: $0).flatMap(NextZineLink.code(from:)) }).first {
            Task { @MainActor in open(code) }
        } else {
            Task { @MainActor in
                pasteFailure = "That isn't a zine link. It looks like myzine.app/z/… in your messages."
            }
        }
    }

    private func open(_ code: String) {
        pasteFailure = nil
        openZine = NextZineLinkRequest(code: code)
    }
}
