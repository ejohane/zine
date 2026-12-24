import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// "Pick for me", at the end of Home's filter row.
struct NextHomePickButton: View {
    let action: () -> Void

    var body: some View {
        NextGlassCircleButton(symbol: "dice", label: "Pick for me", action: action)
            .accessibilityIdentifier("home-pick-button")
    }
}

/// One unfinished save from the category Home is on, as Home's big card, with a button to open it
/// and one to pick again.
struct NextHomePickSheet: View {
    let pick: NextHomePick
    let open: (NextCardItem, NextCardSourceID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let margin: CGFloat = 24
    private static let buttonHeight: CGFloat = 50

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pick for me")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Ember.ink)
                    .accessibilityAddTraits(.isHeader)
                // A space keeps the line's height until the first pick arrives.
                Text(pick.summary.isEmpty ? " " : pick.summary)
                    .font(.system(size: 15))
                    .foregroundStyle(Ember.muted)
                    .accessibilityIdentifier("home-pick-summary")
            }
            GeometryReader { proxy in
                // Scrolls only where the sheet is shorter than the card (a phone on its side).
                ScrollView {
                    content(width: proxy.size.width)
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: alignment)
                        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: pick.phase)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            }
            if case let .picked(item) = pick.phase { buttons(item) }
        }
        .padding(.horizontal, Self.margin)
        .padding(.top, 30)
        .padding(.bottom, 16)
        .presentationDetents([.height(570)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Ember.canvas)
        // Each time it opens it picks afresh.
        .task { await pick.pick() }
    }

    /// A card with no picture is short, so it stands in the middle of the space.
    private var alignment: Alignment {
        if case let .picked(item) = pick.phase, !item.hasPicture { .center } else { .top }
    }

    @ViewBuilder private func content(width: CGFloat) -> some View {
        switch pick.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 240)
        case let .picked(item):
            card(item, width: width)
                .id(item.id)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .scale(scale: 0.94).combined(with: .opacity), removal: .opacity))
                .accessibilityIdentifier("home-pick-card")
        case .empty:
            notice(pick.emptyMessage)
        case let .failed(message):
            notice(message, action: "Try again")
        }
    }

    @ViewBuilder private func card(_ item: NextCardItem, width: CGFloat) -> some View {
        if item.seed?.card.content.type == "book" {
            book(item)
        } else {
            NextCardView(
                item: item, size: .large(stage: min(width * 9 / 16, 230)), scale: 1, width: width, page: pick.filter,
                hugsText: true, open: { item, _ in open(item) })
        }
    }

    /// A book stands as its cover, whole, as it does everywhere else.
    private func book(_ item: NextCardItem) -> some View {
        Button { open(item) } label: {
            VStack(spacing: 12) {
                NextBookCover(title: item.title ?? "", author: item.creator.name, url: item.pictureURL, width: 180)
                VStack(spacing: 3) {
                    Text(item.title ?? "")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(2)
                    Text(item.creator.name)
                        .font(.system(size: 14))
                        .foregroundStyle(Ember.muted)
                        .lineLimit(1)
                }
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.zineHaptic)
    }

    private func buttons(_ item: NextCardItem) -> some View {
        HStack(spacing: 12) {
            if pick.canPickAgain {
                Button {
                    Task { await pick.pick() }
                } label: {
                    Label("Pick again", systemImage: "dice")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Ember.ink)
                        .frame(maxWidth: .infinity, minHeight: Self.buttonHeight)
                        .background(Ember.bubble, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.zineHaptic)
                .disabled(pick.isPicking)
                .accessibilityIdentifier("home-pick-again")
            }
            Button { open(item) } label: {
                Text(NextHomePick.openTitle(item))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Ember.onAccent)
                    .frame(maxWidth: .infinity, minHeight: Self.buttonHeight)
                    .background(Ember.accent, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.zineHaptic)
            .accessibilityIdentifier("home-pick-open")
        }
    }

    private func notice(_ message: String, action: String? = nil) -> some View {
        VStack(spacing: 14) {
            Text(message)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ember.muted)
                .multilineTextAlignment(.center)
            if let action {
                Button(action) { Task { await pick.pick() } }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .padding(.horizontal, 18)
                    .frame(height: 44)
                    .background(Ember.bubble, in: .capsule)
                    .buttonStyle(.zineHaptic)
                    .disabled(pick.isPicking)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    private func open(_ item: NextCardItem) {
        // Its own placement: the same save's card on the page behind is not where this one opens from.
        open(item, NextCardSourceID(
            placement: .pick, itemID: item.id, page: pick.filter,
            origin: NextOpenContext(surface: "home", section: "Pick for me")))
    }
}
