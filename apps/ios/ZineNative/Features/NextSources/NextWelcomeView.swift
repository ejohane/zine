import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// First run for a new account (friends alpha), in place of the legacy source picker, in three
/// steps: the zine a friend sent, the podcasts and YouTube channels you already follow, and the
/// one habit Zine runs on (Share, then Zine). Every step can be left for later; each can be done
/// again from Settings, Your sources. Drawn on Ember night, after the mockups Erik approved on
/// 15 Dec 2026 (project files, first-run-mockups).
struct NextWelcomeView: View {
    let client: NextAPIClient
    /// A zine link tapped before or during sign-up: opened from the first step.
    @Binding var pendingZineLink: NextZineLinkRequest?
    let finished: () -> Void

    @State private var step: Step
    @State private var zineState: ZineState
    @State private var sources: [NextFollowedSource]?
    @State private var openZine: NextZineLinkRequest?
    /// The zine the reader opened, set by the reader once it loads.
    @State private var opened: NextFirstRunZine?
    @State private var lastCode: String?
    @State private var pasteFailure: String?
    @State private var sheet: SourceSheet?
    @Environment(\.nextActivity) private var activity
    private let isFixture: Bool

    enum Step: Int, CaseIterable {
        case zine, follow, save

        /// The step's name in `onboarding_step`.
        var name: String {
            switch self {
            case .zine: "zine"
            case .follow: "follow"
            case .save: "save"
            }
        }
    }

    /// What the first step says. It says the zine opened only when it did.
    enum ZineState: Equatable {
        /// No zine link yet: "Got a zine from a friend?" with a paste button.
        case none
        /// The zine is in the Library.
        case opened(NextFirstRunZine)
        /// A link was tried and the zine did not open.
        case failed
    }

    private enum SourceSheet: String, Identifiable {
        case podcasts, youtube
        var id: String { rawValue }
    }

    init(
        client: NextAPIClient, pendingZineLink: Binding<NextZineLinkRequest?>, finished: @escaping () -> Void
    ) {
        self.client = client
        _pendingZineLink = pendingZineLink
        self.finished = finished
        _step = State(initialValue: .zine)
        _zineState = State(initialValue: .none)
        isFixture = false
    }

    /// Screenshots: a step as it would look, without the network.
    init(fixtureStep step: Step, zineState: ZineState, sources: [NextFollowedSource]) {
        client = NextAPIClient(baseURL: URL(string: "https://fixture.invalid")!, tokenProvider: { "" })
        _pendingZineLink = .constant(nil)
        finished = {}
        _step = State(initialValue: step)
        _zineState = State(initialValue: zineState)
        _sources = State(initialValue: sources)
        isFixture = true
    }

    var body: some View {
        GeometryReader { proxy in
            if let fold = FirstRunFold.vertical(proxy) {
                folded(proxy, fold)
            } else {
                VStack(spacing: 0) {
                    FirstRunStepHeader(step: step.rawValue, count: Step.allCases.count) { leave(.skipped) }
                        .padding(.top, 6)
                    page(.all)
                    footer
                }
            }
        }
        .background(Ember.canvas.ignoresSafeArea())
        .firstRunDark()
        .fullScreenCover(item: $openZine, onDismiss: zineClosed) { request in
            NextZineReaderView(code: request.code, client: client, saved: {}, opened: { zine in
                opened = NextFirstRunZine(shared: zine)
            })
        }
        .sheet(item: $sheet, onDismiss: { Task { await loadSources() } }) { sheet in
            NavigationStack {
                Group {
                    switch sheet {
                    case .podcasts: NextOPMLImportView(client: client, done: { Task { await loadSources() } })
                    case .youtube: NextYouTubeChannelsView(client: client, done: { Task { await loadSources() } })
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { self.sheet = nil }
                    }
                }
            }
            .firstRunDark()
        }
        .onAppear {
            if !isFixture { activity.onboarding(step: step.name, action: "viewed") }
            openPending()
        }
        .onChange(of: step) { _, step in
            if !isFixture { activity.onboarding(step: step.name, action: "viewed") }
        }
        .onChange(of: pendingZineLink) { openPending() }
        .task {
            guard !isFixture else { return }
            await findReceivedZine()
            await loadSources()
        }
        .accessibilityIdentifier("next-welcome")
    }

    // MARK: Step 1, the zine

    /// A step's words (`lead`) and the rest (`detail`): stacked on a phone, side by side across the
    /// fold of an opened Duo.
    enum Part { case all, lead, detail }

    @ViewBuilder private func content(_ part: Part) -> some View {
        switch step {
        case .zine:
            switch zineState {
            case let .opened(zine): openedZine(zine, part)
            case .failed: zinePaste(failed: true, part)
            case .none: zinePaste(failed: false, part)
            }
        case .follow: followStep(part)
        case .save: saveStep(part)
        }
    }

    private func openedZine(_ zine: NextFirstRunZine, _ part: Part) -> some View {
        VStack(alignment: .leading, spacing: 0) {
          if part != .detail {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Ember.onAccent)
                    .frame(width: 20, height: 20)
                    .background(Ember.accent, in: .circle)
                FirstRunKicker(text: "Saved to your Library", color: Ember.accent)
            }
            FirstRunHeadline(text: "\(zine.possessive) is waiting for you")
                .padding(.top, 14)
          }
          if part != .lead {
            cover(zine)
                .padding(.top, part == .detail ? 0 : 24)
            Text(zine.title ?? "Your zine")
                .font(.system(size: 21, weight: .bold))
                .tracking(-0.6)
                .foregroundStyle(Ember.ink)
                .padding(.top, 14)
            HStack(spacing: 8) {
                FirstRunArt(palette: .orange, seed: 7).frame(width: 18, height: 18).clipShape(.circle)
                Text([zine.author, zine.picks.map { $0 == 1 ? "1 pick" : "\($0) picks" }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Ember.ink)
            }
            .padding(.top, 8)
            if let lead = zine.lead {
                leadRow(lead, author: zine.author)
                    .padding(.top, 18)
            }
            Text("Open it any time from Library, under Zines. Follow \(zine.author.map { "\($0)'s" } ?? "its") sources from the zine with one tap.")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 20)
          }
        }
    }

    /// Every tile has a video thumbnail's shape, so words drawn into the pictures are not cut off.
    private func cover(_ zine: NextFirstRunZine) -> some View {
        GeometryReader { proxy in
            let gap: CGFloat = 2
            let big = (proxy.size.width - gap) * 2 / 3, small = proxy.size.width - gap - big
            let height = proxy.size.height
            HStack(spacing: gap) {
                picture(zine.pictures, 0, .orange, 11, CGSize(width: big, height: height))
                VStack(spacing: gap) {
                    picture(zine.pictures, 1, .purple, 5, CGSize(width: small, height: (height - gap) / 2))
                    picture(zine.pictures, 2, .teal, 3, CGSize(width: small, height: (height - gap) / 2))
                }
            }
        }
        .aspectRatio(8 / 3, contentMode: .fit)
        .clipShape(.rect(cornerRadius: ZineNextTokens.Radius.media))
    }

    private func picture(
        _ pictures: [URL], _ index: Int, _ palette: FirstRunArt.Palette, _ seed: Int, _ size: CGSize
    ) -> some View {
        FirstRunPicture(url: pictures.indices.contains(index) ? pictures[index] : nil,
                        palette: palette, seed: seed, size: size)
    }

    private func leadRow(_ lead: NextFirstRunZine.Lead, author: String?) -> some View {
        HStack(spacing: 12) {
            FirstRunPicture(url: lead.picture, palette: .orange, seed: 11, size: CGSize(width: 72, height: 44))
                .clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(lead.title)
                    .font(.system(size: 15, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(Ember.ink)
                    .lineLimit(2)
                if let note = lead.note {
                    (Text("\(author ?? "Note"): ").foregroundStyle(Ember.accent).fontWeight(.semibold)
                        + Text(note).foregroundStyle(Ember.muted))
                        .font(.system(size: 13))
                        .lineLimit(1)
                }
            }
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Ember.line).frame(height: 1) }
    }

    private func zinePaste(failed: Bool, _ part: Part) -> some View {
        VStack(alignment: .leading, spacing: 0) {
          if part != .detail {
            FirstRunKicker(text: "Step 1 of 3")
            FirstRunHeadline(text: failed ? "That zine didn't open" : "Got a zine from a friend?")
                .padding(.top, 14)
            Text(failed
                ? "The link may be cut off, used by someone else, or you were offline. Copy it from Messages again and paste it here."
                : "Copy the zine link from your messages and paste it here. It opens, then stays in your Library.")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
          }
          if part != .lead {
            VStack(spacing: 12) {
                PasteButton(payloadType: String.self) { strings in
                    paste(strings.first)
                }
                .buttonBorderShape(.capsule)
                .labelStyle(.titleAndIcon)
                .tint(Ember.ink)
                .controlSize(.large)
                .accessibilityIdentifier("welcome-paste-zine")
                if failed, let lastCode {
                    Button("Try again") { open(lastCode) }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Ember.ink)
                        .frame(minHeight: 44)
                }
                Text(pasteFailure ?? "Looks like myzine.app/z/…")
                    .font(.system(size: 13))
                    .foregroundStyle(Ember.muted)
                    .multilineTextAlignment(.center)
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 196)
            .background(Color.white.opacity(0.025), in: .rect(cornerRadius: ZineNextTokens.Radius.media))
            .overlay {
                RoundedRectangle(cornerRadius: ZineNextTokens.Radius.media)
                    .strokeBorder(Ember.outline, style: StrokeStyle(lineWidth: 1.5, dash: failed ? [] : [6, 5]))
            }
            .padding(.top, part == .detail ? 0 : 28)
            Text(failed
                ? "No link handy? Carry on. Once it opens, it will be in your Library."
                : "No zine? Carry on. A zine you open later stays in your Library.")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 20)
          }
        }
    }

    // MARK: Step 2, what you follow

    private func followStep(_ part: Part) -> some View {
        let podcasts = NextFirstRunFollowing.podcasts(sources ?? [])
        let channels = NextFirstRunFollowing.channels(sources ?? [])
        return VStack(alignment: .leading, spacing: 0) {
          if part != .detail {
            FirstRunKicker(text: "Step 2 of 3")
            FirstRunHeadline(text: "Bring what you already follow")
                .padding(.top, 14)
            Text("Zine builds your Home from the shows and channels you already listen to and watch.")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
          }
          if part != .lead {
            VStack(spacing: 0) {
                sourceRow(
                    title: "Podcasts", detail: "From Overcast or Castro, about a minute",
                    done: podcasts.isEmpty ? nil : NextFirstRunFollowing.count(podcasts.count, one: "show", many: "shows"),
                    action: "Import", artwork: AnyView(podcastArt)
                ) {
                    activity.onboarding(step: "follow", action: "podcasts_opened")
                    sheet = .podcasts
                }
                .accessibilityIdentifier("welcome-podcasts")
                sourceRow(
                    title: "YouTube", detail: "Pick the channels you watch",
                    done: channels.isEmpty ? nil : NextFirstRunFollowing.count(channels.count, one: "channel", many: "channels"),
                    action: "Connect", artwork: AnyView(channelArt)
                ) {
                    activity.onboarding(step: "follow", action: "youtube_opened")
                    sheet = .youtube
                }
                .accessibilityIdentifier("welcome-youtube")
                Rectangle().fill(Ember.line).frame(height: 1)
            }
            .padding(.top, part == .detail ? 0 : 22)
            if let summary = NextFirstRunFollowing.summary(podcasts + channels) {
                Text(summary)
                    .font(.system(size: 13))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
            Text("New episodes and videos from these arrive in Inbox.")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ember.muted)
                .padding(.top, 18)
          }
        }
    }

    private func sourceRow(
        title: String, detail: String, done: String?, action: String, artwork: AnyView, tap: @escaping () -> Void
    ) -> some View {
        Button(action: tap) {
            HStack(spacing: 16) {
                artwork.frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 17, weight: .bold))
                        .tracking(-0.3)
                        .foregroundStyle(Ember.ink)
                    Text(detail)
                        .font(.system(size: 14))
                        .foregroundStyle(Ember.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if let done {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(Ember.onAccent)
                            .frame(width: 22, height: 22)
                            .background(Ember.accent, in: .circle)
                        Text(done)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Ember.accent)
                    }
                } else {
                    Text(action)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Ember.canvas)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .background(Ember.ink, in: .capsule)
                }
            }
            .padding(.vertical, 18)
            .overlay(alignment: .top) { Rectangle().fill(Ember.line).frame(height: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var podcastArt: some View {
        ZStack(alignment: .topLeading) {
            FirstRunArt(palette: .red, seed: 21)
                .frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 8))
                .rotationEffect(.degrees(-8)).offset(x: 0, y: 14)
            FirstRunArt(palette: .green, seed: 22)
                .frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 8))
                .rotationEffect(.degrees(6)).offset(x: 20, y: 4)
        }
        .frame(width: 64, height: 64, alignment: .topLeading)
    }

    private var channelArt: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array([(FirstRunArt.Palette.blue, 22.0), (.yellow, 4.0), (.purple, 26.0)].enumerated()), id: \.offset) { index, item in
                FirstRunArt(palette: item.0, seed: 30 + index)
                    .frame(width: 36, height: 36)
                    .clipShape(.circle)
                    .overlay { Circle().strokeBorder(Ember.canvas, lineWidth: 2) }
                    .offset(x: CGFloat(index) * 14, y: item.1)
            }
        }
        .frame(width: 64, height: 64, alignment: .topLeading)
    }

    // MARK: Step 3, saving

    private func saveStep(_ part: Part) -> some View {
        VStack(alignment: .leading, spacing: 0) {
          if part != .detail {
            FirstRunKicker(text: "Step 3 of 3")
            FirstRunHeadline(text: "Save from any app")
                .padding(.top, 14)
            Text("Share, then Zine. From YouTube, Overcast, Safari, Instagram or a group chat.")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
          }
          if part != .lead {
            FirstRunShareSheetPicture(lead: openedZine?.lead)
                .padding(.top, part == .detail ? 0 : 30)
                .padding(.horizontal, -6)
            (Text("No Zine in the row? Tap ") + Text("More").foregroundStyle(Ember.ink).fontWeight(.semibold)
                + Text(", turn Zine on and drag it near the front. You can also paste a link with + in Library."))
                .font(.system(size: 14))
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 20)
          }
        }
    }

    private var openedZine: NextFirstRunZine? {
        if case let .opened(zine) = zineState { return zine }
        return nil
    }

    // MARK: Chrome

    private func page(_ part: Part) -> some View {
        ScrollView {
            content(part)
                .padding(.horizontal, 24)
                .padding(.top, 30)
                .padding(.bottom, 24)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// An opened Duo: the step's words on the left face, the rest and the buttons on the right,
    /// so the fold never runs through either.
    private func folded(_ proxy: GeometryProxy, _ fold: ClosedRange<CGFloat>) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                FirstRunStepHeader(step: step.rawValue, count: Step.allCases.count) { leave(.skipped) }
                    .padding(.top, 6)
                page(.lead)
            }
            .frame(width: max(0, fold.lowerBound))
            Color.clear.frame(width: fold.upperBound - fold.lowerBound)
            VStack(spacing: 0) {
                page(.detail)
                    .padding(.top, 60)
                footer
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            if step == .zine, let zine = openedZine, lastCode != nil {
                Button("Open zine") { if let lastCode { open(lastCode) } }
                    .buttonStyle(FirstRunPillStyle(kind: .secondary))
                    .frame(maxWidth: 150)
                    .accessibilityHint(zine.title ?? "")
            } else if step != .zine {
                Button("Back") { move(-1) }
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.horizontal, 6)
            }
            Button(step == .save ? "Go to Home" : "Next") {
                if step == .save { leave(.completed) } else { move(1) }
            }
            .buttonStyle(FirstRunPillStyle(kind: step == .save ? .accent : .primary))
            .accessibilityIdentifier("welcome-next")
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Ember.canvas.ignoresSafeArea())
        // A page taller than the screen fades out above the buttons instead of being cut mid-line.
        .overlay(alignment: .top) {
            LinearGradient(colors: [Ember.canvas.opacity(0), Ember.canvas], startPoint: .top, endPoint: .bottom)
                .frame(height: 24)
                .offset(y: -24)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private enum Leaving: String { case completed, skipped }

    /// Leaving the first run, from the last step's button or the header: recorded with what was
    /// done on the way, so an admin can see where a new account stopped.
    private func leave(_ how: Leaving) {
        if !isFixture {
            let all = sources ?? []
            activity.onboarding(step: step.name, action: how.rawValue, extra: [
                "zineOpened": .bool(openedZine != nil),
                "podcasts": .number(Double(NextFirstRunFollowing.podcasts(all).count)),
                "channels": .number(Double(NextFirstRunFollowing.channels(all).count)),
            ])
        }
        finished()
    }

    private func move(_ delta: Int) {
        guard let next = Step(rawValue: step.rawValue + delta) else { return }
        withAnimation(.smooth) { step = next }
    }

    // MARK: Loading

    private func openPending() {
        guard let request = pendingZineLink else { return }
        pendingZineLink = nil
        open(request.code)
    }

    private func open(_ code: String) {
        pasteFailure = nil
        lastCode = code
        opened = nil
        openZine = NextZineLinkRequest(code: code)
    }

    /// The reader closed: the step says what really happened.
    private func zineClosed() {
        if let opened {
            zineState = .opened(opened)
        } else if case .opened = zineState {
            // Opened again from this step; it already said so.
        } else {
            zineState = .failed
        }
    }

    /// A zine opened in an earlier launch (the app was closed mid-welcome) still counts.
    private func findReceivedZine() async {
        guard zineState == .none, openZine == nil, lastCode == nil,
              let zine = try? await client.receivedZines().first else { return }
        guard zineState == .none, lastCode == nil else { return }
        lastCode = zine.code
        zineState = .opened(NextFirstRunZine(received: zine, cover: zine.coverItemId.map(client.itemPicture)))
    }

    private func loadSources() async {
        guard !isFixture else { return }
        if let fresh = try? await client.followedSources() { sources = fresh }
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
}

/// The share sheet as Zine wants it used: the thing being shared, then the row of apps with Zine
/// second and ringed in orange. A picture of the habit, not the system sheet itself.
struct FirstRunShareSheetPicture: View {
    let lead: NextFirstRunZine.Lead?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                FirstRunPicture(url: lead?.picture, palette: .teal, seed: 3, size: CGSize(width: 80, height: 46))
                    .clipShape(.rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(lead?.title ?? "Ep. 138: Soil is alive (with Dr. Imani Hart)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(2)
                    Text(lead == nil ? "overcast.fm" : "shared from any app")
                        .font(.system(size: 12))
                        .foregroundStyle(Ember.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            Rectangle().fill(Ember.outline.opacity(0.6)).frame(height: 1)
            HStack(alignment: .top) {
                app("Messages", highlighted: false) {
                    Color(red: 0.2, green: 0.78, blue: 0.35)
                        .overlay { Image(systemName: "message.fill").font(.system(size: 28)).foregroundStyle(.white) }
                }
                Spacer(minLength: 0)
                app("Zine", highlighted: true) {
                    Image("ZineMark").resizable().scaledToFit().background(.black)
                }
                Spacer(minLength: 0)
                app("Mail", highlighted: false) {
                    Color(red: 0.12, green: 0.49, blue: 0.95)
                        .overlay { Image(systemName: "envelope.fill").font(.system(size: 26)).foregroundStyle(.white) }
                }
                Spacer(minLength: 0)
                app("More", highlighted: false) {
                    Color(white: 0.23)
                        .overlay { Image(systemName: "ellipsis").font(.system(size: 24, weight: .bold)).foregroundStyle(Color(white: 0.82)) }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 18)
            .padding(.bottom, 16)
        }
        .background(Ember.raised, in: .rect(cornerRadius: 26))
        .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(Ember.line, lineWidth: 1) }
        .accessibilityElement()
        .accessibilityLabel("A share sheet with Zine as the second app in the row")
    }

    private func app<Icon: View>(_ name: String, highlighted: Bool, @ViewBuilder icon: () -> Icon) -> some View {
        VStack(spacing: 7) {
            icon()
                .frame(width: 60, height: 60)
                .clipShape(.rect(cornerRadius: 14))
                .padding(highlighted ? 5 : 0)
                .overlay {
                    if highlighted {
                        RoundedRectangle(cornerRadius: 18).strokeBorder(Ember.accent, lineWidth: 2.5)
                    }
                }
                .frame(width: 70, height: 70)
            Text(name)
                .font(.system(size: 11))
                .foregroundStyle(highlighted ? Ember.ink : Ember.muted)
        }
    }

}
