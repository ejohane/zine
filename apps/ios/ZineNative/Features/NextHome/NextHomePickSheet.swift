import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// "Pick for me" in a Duo's side strip, over Settings: its only way in.
struct NextHomePickButton: View {
    let action: () -> Void

    var body: some View {
        NextGlassCircleButton(symbol: "dice", label: "Pick for me", action: action)
            .accessibilityIdentifier("home-pick-button")
    }
}

/// A deck of unfinished saves: swipe right for more like it, left for not this, until a few that
/// fit the mood are left (Erik, 26 Dec 2026: "a tinder like swipe left / right to narrow in"). Any
/// card can be opened on the way. It starts on the type Home is on; the chips under the title
/// change it here without moving Home (Erik, 24 Dec 2026).
struct NextHomePickSheet: View {
    let picks: NextHomePicks
    let open: (NextCardItem, NextCardSourceID) -> Void

    @State private var filter: NextContentFilter
    /// The types looked at since the sheet opened: going back to one shows its deck as it was.
    @State private var visited: Set<NextContentFilter> = []
    /// An answer given with a button, for the deck to play as a swipe.
    @State private var answer: NextHomePickAnswer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let margin: CGFloat = 24
    private static let buttonHeight: CGFloat = 50

    init(
        picks: NextHomePicks, start: NextContentFilter,
        open: @escaping (NextCardItem, NextCardSourceID) -> Void
    ) {
        self.picks = picks
        self.open = open
        _filter = State(initialValue: start)
    }

    private var pick: NextHomePick { picks[filter] }
    private var isFound: Bool { if case .found = pick.phase { true } else { false } }

    private struct Arrival: Equatable {
        let filter: NextContentFilter
        let isFound: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pick for me")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Ember.ink)
                        .accessibilityAddTraits(.isHeader)
                    // As much as fits on the line, never cut off. A space keeps its height until
                    // the deck arrives.
                    ViewThatFits(in: .horizontal) {
                        ForEach(pick.summaries, id: \.self) { summary in
                            Text(summary.isEmpty ? " " : summary).lineLimit(1)
                        }
                    }
                    .font(.system(size: 15))
                    .foregroundStyle(Ember.muted)
                    .accessibilityIdentifier("home-pick-summary")
                }
                Spacer(minLength: 0)
                undo
            }
            types
            GeometryReader { proxy in content(in: proxy.size) }
                // Cards fly off over the sheet's margins, and lean over what is above and below.
                .zIndex(1)
            controls
        }
        .padding(.horizontal, Self.margin)
        .padding(.top, 30)
        .padding(.bottom, 16)
        .presentationDetents([.height(630)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Ember.canvas)
        .onAppear {
            ActionRowHaptics.prepareCelebration()
            openOnFirstVisit()
        }
        // Swiped all the way down to the matches; not for a type that needed no swipes, or for
        // changing to one already there.
        .onChange(of: Arrival(filter: filter, isFound: isFound)) { old, new in
            if old.filter == new.filter, new.isFound, !pick.swipes.isEmpty { ActionRowHaptics.celebrate() }
        }
    }

    /// The types to pick from, scrolling out to the sheet's edges when they do not fit.
    private var types: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(NextContentFilter.home, id: \.self) { type in chip(type).id(type) }
                }
                .padding(.horizontal, Self.margin)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onAppear { reader.scrollTo(filter, anchor: .center) }
            .onChange(of: filter) { _, type in
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { reader.scrollTo(type, anchor: .center) }
            }
        }
        // Short of a closed Duo's clock and battery: chips under them could be neither read nor tapped.
        .clipped()
        .padding(.horizontal, -Self.margin)
        // The chips are drawn shorter than the 44 points they can be tapped on.
        .padding(.vertical, -4)
    }

    private func chip(_ type: NextContentFilter) -> some View {
        let selected = type == filter
        return Button {
            filter = type
            openOnFirstVisit()
        } label: {
            Text(type.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(selected ? Ember.canvas : Ember.ink)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(selected ? Ember.ink : Ember.bubble, in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.zineHaptic)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("home-pick-type-\(type.rawValue)")
    }

    /// Not tied to the view's life: a type left while its deck is on its way still gets it, rather
    /// than a cancelled request that reads as a failure.
    private func openOnFirstVisit() {
        guard visited.insert(filter).inserted else { return }
        let pick = pick
        Task { await pick.open() }
    }

    @ViewBuilder private var undo: some View {
        if pick.canUndo {
            Button {
                let pick = pick
                Task { await pick.undo() }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .frame(width: 44, height: 44)
                    .background(Ember.bubble, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.zineHaptic)
            .accessibilityLabel("Undo last swipe")
            .accessibilityIdentifier("home-pick-undo")
        }
    }

    // MARK: Content

    @ViewBuilder private func content(in size: CGSize) -> some View {
        switch pick.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .asking(item):
            NextHomePickDeck(
                pick: pick, top: item, size: size, answer: $answer, open: { open(item) }
            )
            .id(filter)
        case let .found(items, liked):
            found(items, liked: liked, width: size.width)
        case .empty:
            notice(pick.emptyMessage)
        case let .failed(message):
            notice(message, action: "Try again")
        }
    }

    /// The best match large, the others and what was swiped right as rows under it.
    private func found(_ items: [NextCardItem], liked: [NextCardItem], width: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let best = items.first ?? liked.first {
                    NextHomePickCard(item: best, width: width, height: nil, page: filter) { open(best) }
                        .accessibilityIdentifier("home-pick-card")
                }
                rows(Array(items.dropFirst()), title: "Also close", width: width)
                rows(items.isEmpty ? Array(liked.dropFirst()) : liked, title: "You swiped right on", width: width)
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
    }

    @ViewBuilder private func rows(_ items: [NextCardItem], title: String, width: CGFloat) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Ember.muted)
                    .accessibilityAddTraits(.isHeader)
                ForEach(items) { item in
                    NextCardView(item: item, size: .compact, scale: 1, width: width, page: filter) { item, _ in
                        open(item)
                    }
                }
            }
        }
    }

    // MARK: Controls

    @ViewBuilder private var controls: some View {
        switch pick.phase {
        case let .asking(item):
            HStack(spacing: 12) {
                round("xmark", label: "Not this", id: "home-pick-pass", ink: Ember.ink, fill: Ember.bubble) {
                    answer = NextHomePickAnswer(id: item.id, liked: false)
                }
                pill(NextHomePick.openTitle(item), ink: Ember.ink, fill: Ember.bubble) { open(item) }
                    .accessibilityIdentifier("home-pick-open")
                round("heart.fill", label: "More like this", id: "home-pick-like", ink: Ember.onAccent, fill: Ember.accent) {
                    answer = NextHomePickAnswer(id: item.id, liked: true)
                }
            }
        case let .found(items, liked):
            HStack(spacing: 12) {
                if !pick.swipes.isEmpty {
                    pill("Start over", ink: Ember.ink, fill: Ember.bubble) {
                        let pick = pick
                        Task { await pick.startOver() }
                    }
                    .accessibilityIdentifier("home-pick-again")
                }
                if let best = items.first ?? liked.first {
                    pill(NextHomePick.openTitle(best), ink: Ember.onAccent, fill: Ember.accent) { open(best) }
                        .accessibilityIdentifier("home-pick-open")
                }
            }
        // Holds the buttons' place, so the deck does not move when they come.
        case .loading: Color.clear.frame(height: Self.buttonHeight)
        case .empty, .failed: EmptyView()
        }
    }

    private func round(
        _ symbol: String, label: String, id: String, ink: Color, fill: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(ink)
                .frame(width: 72, height: Self.buttonHeight)
                .background(fill, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.zineHaptic)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func pill(_ title: String, ink: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: Self.buttonHeight)
                .background(fill, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.zineHaptic)
    }

    private func notice(_ message: String, action: String? = nil) -> some View {
        VStack(spacing: 14) {
            Text(message)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ember.muted)
                .multilineTextAlignment(.center)
            if let action {
                Button(action) { Task { await pick.load() } }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Ember.ink)
                    .padding(.horizontal, 18)
                    .frame(height: 44)
                    .background(Ember.bubble, in: .capsule)
                    .buttonStyle(.zineHaptic)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func open(_ item: NextCardItem) {
        // Its own placement: the same save's card on the page behind is not where this one opens from.
        open(item, NextCardSourceID(
            placement: .pick, itemID: item.id, page: pick.filter,
            origin: NextOpenContext(surface: "home", section: "Pick for me")))
    }
}

/// An answer to one card.
struct NextHomePickAnswer: Equatable {
    let id: String
    let liked: Bool
}

/// The card to answer, over the one that answer brings: the card under it changes with the side
/// the top one is dragged to, and grows to its place as the top one leaves.
private struct NextHomePickDeck: View {
    let pick: NextHomePick
    let top: NextCardItem
    let size: CGSize
    @Binding var answer: NextHomePickAnswer?
    let open: () -> Void

    /// How far the top card is from its place, in points.
    @State private var offset: CGFloat = 0
    /// On its way off the sheet: nothing else moves it.
    @State private var isLeaving = false
    /// Far enough to count when let go.
    @State private var isPast = false
    /// The last notch felt on the way out (`notchStep` points each).
    @State private var notch = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let notchStep: CGFloat = 18
    private var commit: CGFloat { min(110, size.width * 0.3) }
    /// 0 at rest, 1 where letting go answers.
    private var pull: CGFloat { min(1, abs(offset) / commit) }
    private var under: NextCardItem? { offset < 0 ? pick.nextIfPassed : pick.nextIfLiked }

    /// Both cards that may come next are drawn, one of them unseen, so their pictures are ready.
    private var cards: [NextCardItem] {
        var seen: Set<String> = []
        return [top, pick.nextIfLiked, pick.nextIfPassed].compactMap { $0 }.filter { seen.insert($0.id).inserted }.reversed()
    }

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(cards) { item in card(item) }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .gesture(NextInboxHorizontalPan(onChanged: dragged, onEnded: ended))
        .onChange(of: answer) { _, given in
            guard let given else { return }
            answer = nil
            if given.id == top.id { leave(liked: given.liked) }
        }
    }

    private func card(_ item: NextCardItem) -> some View {
        let isTop = item.id == top.id
        let shows = isTop || item.id == under?.id
        return NextHomePickCard(item: item, width: size.width, height: size.height, page: pick.filter) {
            if isTop, !isLeaving { open() }
        }
        .overlay(alignment: .top) { if isTop { stamps } }
        .scaleEffect(isTop || reduceMotion ? 1 : 0.94 + 0.06 * pull)
        .offset(x: isTop ? offset : 0)
        .rotationEffect(.degrees(isTop && !reduceMotion ? offset / size.width * 9 : 0), anchor: .bottom)
        .opacity(isTop ? 1 : shows ? 0.35 + 0.65 * pull : 0)
        .zIndex(isTop ? 1 : 0)
        .allowsHitTesting(isTop)
        .accessibilityHidden(!isTop)
        .accessibilityIdentifier(isTop ? "home-pick-card" : "home-pick-next")
    }

    /// What letting go here would say.
    private var stamps: some View {
        HStack {
            stamp("More like this", symbol: "heart.fill", ink: Ember.onAccent, fill: Ember.accent)
                .opacity(offset > 0 ? pull : 0)
            Spacer(minLength: 0)
            stamp("Not this", symbol: "xmark", ink: Ember.canvas, fill: Ember.ink)
                .opacity(offset < 0 ? pull : 0)
        }
        .padding(22)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func stamp(_ title: String, symbol: String, ink: Color, fill: Color) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(ink)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(fill, in: .capsule)
            .scaleEffect(isPast && !reduceMotion ? 1.08 : 1)
            .animation(.snappy(duration: 0.2), value: isPast)
    }

    private func dragged(_ translation: CGFloat) {
        guard !isLeaving else { return }
        offset = translation
        let past = abs(translation) >= commit
        let reached = Int(abs(translation) / Self.notchStep)
        if past, !isPast {
            ActionRowHaptics.swipeArmed()
        } else if reached != notch, !past || !isPast {
            ActionRowHaptics.swipeNotch(pull: pull)
        }
        notch = reached
        isPast = past
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat) {
        guard !isLeaving else { return }
        // A flick counts, unless it is back towards the middle.
        let flicked = abs(translation) > 24 && abs(velocity) > 700 && (velocity > 0) == (translation > 0)
        if abs(translation) >= commit && !(abs(velocity) > 300 && (velocity > 0) != (translation > 0)) || flicked {
            leave(liked: translation > 0)
        } else {
            isPast = false
            notch = 0
            withAnimation(.snappy) { offset = 0 }
        }
    }

    private func leave(liked: Bool) {
        guard !isLeaving else { return }
        isLeaving = true
        ActionRowHaptics.swipeThrown(liked: liked)
        let (pick, item) = (pick, top)
        withAnimation(.easeOut(duration: reduceMotion ? 0.01 : 0.24)) {
            offset = (liked ? 1 : -1) * (size.width + 160)
        } completion: {
            // The next card already fills its place, so the hand-over shows nothing.
            if pick.take(item, liked: liked) { Task { await pick.load() } }
            offset = 0
            isPast = false
            notch = 0
            isLeaving = false
        }
    }
}

/// A save on its own surface, as Home's big card. `height` nil: as tall as it needs.
private struct NextHomePickCard: View {
    let item: NextCardItem
    let width: CGFloat
    let height: CGFloat?
    let page: NextContentFilter
    let open: () -> Void

    private static let inset: CGFloat = 14
    private static let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    private var inner: CGFloat { width - 2 * Self.inset }
    private var isBook: Bool { item.seed?.card.content.type == "book" }
    /// The picture gives way first where the sheet is short (a phone on its side).
    private var stage: CGFloat {
        let full = min(inner * 9 / 16, 230)
        guard let height else { return full }
        return max(60, min(full, height - 2 * Self.inset - NextCardDesign.largeText))
    }

    var body: some View {
        Group {
            if isBook {
                book
            } else {
                NextCardView(
                    item: item, size: .large(stage: stage), scale: 1, width: inner, page: page,
                    hugsText: true, showsWholePicture: true, dimsWhenPressed: height == nil, open: { _, _ in open() })
            }
        }
        .padding(Self.inset)
        .frame(width: width, alignment: .top)
        .frame(maxHeight: height, alignment: .top)
        .background(Ember.canvas, in: Self.shape)
        .clipShape(Self.shape)
        .overlay { Self.shape.strokeBorder(Ember.line, lineWidth: 1) }
        .contentShape(Self.shape)
    }

    /// A book stands as its cover, whole, as it does everywhere else.
    private var book: some View {
        let room = height.map { $0 - 2 * Self.inset - 80 } ?? 270
        return Button(action: open) {
            VStack(spacing: 12) {
                NextBookCover(
                    title: item.title ?? "", author: item.creator.name, url: item.pictureURL,
                    width: max(60, min(180, room / NextBookCover.aspect)))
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
        .buttonStyle(ZineHapticButtonStyle(pressedOpacity: height == nil ? 0.75 : 1))
    }
}
