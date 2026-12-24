import SwiftUI

private typealias Ember = ZineNextTokens.Colors

// Pieces the first run shares (sign-in, email and the welcome steps): stand-in artwork, the zine
// "fan" and the artwork wall, the pill buttons and the step header. The first run is drawn on
// Ember night whatever the Appearance setting, like the mockups Erik approved on 15 Dec 2026
// (project files, first-run-mockups).

/// Abstract artwork for where no real picture is known yet: overlapping translucent circles on a
/// base colour, the same seed always drawing the same picture. Content colour, not chrome, so it
/// keeps its own palette (see "Intentional exceptions" in DESIGN_SYSTEM.md).
struct FirstRunArt: View {
    enum Palette: CaseIterable {
        case orange, purple, teal, yellow, red, green, blue

        fileprivate var colors: (base: Color, dots: [Color]) {
            switch self {
            case .orange: (rgb(0xB5642E), [rgb(0xE88C3C), rgb(0xFAC878), rgb(0x964628)])
            case .purple: (rgb(0x8A4A86), [rgb(0xC86EBE), rgb(0x783C78), rgb(0xE6AADC)])
            case .teal: (rgb(0x4A8AA6), [rgb(0x285A78), rgb(0x8CC8DC), rgb(0x1E3C50)])
            case .yellow: (rgb(0xD4A84A), [rgb(0xF0D282), rgb(0xC8963C), rgb(0xFAF0C8)])
            case .red: (rgb(0xC85A48), [rgb(0xE66450), rgb(0xFAB4A0), rgb(0xA03228)])
            case .green: (rgb(0x5A8A5A), [rgb(0x5A965A), rgb(0xBEDC96), rgb(0x285032)])
            case .blue: (rgb(0x4A56B0), [rgb(0x465AC8), rgb(0xA0AAF0), rgb(0x1E1E5A)])
            }
        }

        private func rgb(_ hex: UInt32) -> Color {
            Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
        }
    }

    let palette: Palette
    let seed: Int

    var body: some View {
        Canvas { context, size in
            let colors = palette.colors
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(colors.base))
            var state = UInt32(truncatingIfNeeded: seed &* 9301 &+ 49297)
            func next() -> Double {
                state = (state &* 9301 &+ 49297) % 233_280
                return Double(state) / 233_280
            }
            let reach = (size.width * size.width + size.height * size.height).squareRoot() / 2.squareRoot()
            for _ in 0..<16 {
                let color = colors.dots[Int(next() * Double(colors.dots.count)) % colors.dots.count]
                let x = next() * size.width, y = next() * size.height
                let radius = (0.10 + next() * 0.32) * reach
                let alpha = 0.45 + next() * 0.5
                context.fill(
                    Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                    with: .color(color.opacity(alpha)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A picture when there is one, the stand-in artwork while it loads or when there is none.
struct FirstRunPicture: View {
    let url: URL?
    let palette: FirstRunArt.Palette
    let seed: Int
    let size: CGSize

    var body: some View {
        CachedRemoteImage(url: url, targetSize: size) {
            FirstRunArt(palette: palette, seed: seed)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

/// Sign-in's hero when someone arrives from a zine link: the zine's first pictures fanned like
/// pages. The soft orange glow behind it is the page's (`FirstRunSignInLayout`), so it is not cut
/// off at the hero's edges.
struct FirstRunZineFan: View {
    let pictures: [URL]

    var body: some View {
        GeometryReader { proxy in
            let front = min(proxy.size.width - 100, 320)
            // The shape of a video thumbnail, so words drawn into the picture are not cut off.
            let frontSize = CGSize(width: front, height: front * 9 / 16)
            let backSize = CGSize(width: front * 0.7, height: front * 0.5)
            ZStack {
                card(1, palette: .teal, seed: 3, size: backSize)
                    .rotationEffect(.degrees(-9))
                    .offset(x: -front * 0.42, y: 12)
                    .opacity(0.9)
                card(2, palette: .purple, seed: 5, size: backSize)
                    .rotationEffect(.degrees(8))
                    .offset(x: front * 0.42, y: 12)
                    .opacity(0.9)
                card(0, palette: .orange, seed: 11, size: frontSize)
                    .shadow(color: .black.opacity(0.6), radius: 30, y: 24)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
    }

    private func card(_ index: Int, palette: FirstRunArt.Palette, seed: Int, size: CGSize) -> some View {
        FirstRunPicture(url: pictures.indices.contains(index) ? pictures[index] : nil,
                        palette: palette, seed: seed, size: size)
            .clipShape(.rect(cornerRadius: ZineNextTokens.Radius.media))
    }
}

/// Sign-in's hero without a zine link: a tilted wall of artwork fading into the page, like the
/// covers on Home and Library.
struct FirstRunArtworkWall: View {
    var body: some View {
        GeometryReader { proxy in
            let tile: CGFloat = 100, step: CGFloat = 112
            let columns = Int(proxy.size.width / step) + 3
            ZStack(alignment: .topLeading) {
                ForEach(0..<columns, id: \.self) { column in
                    ForEach(0..<6, id: \.self) { row in
                        let index = column * 6 + row
                        let palette = FirstRunArt.Palette.allCases[(column * 3 + row * 2) % FirstRunArt.Palette.allCases.count]
                        let round = (column + row) % 4 == 1
                        FirstRunArt(palette: palette, seed: index + 1)
                            .frame(width: tile, height: round || (column + row) % 3 == 0 ? tile : tile + 12)
                            .clipShape(.rect(cornerRadius: round ? tile / 2 : 12))
                            .offset(x: CGFloat(column) * step - 40, y: CGFloat(row) * 124 + (column % 2 == 1 ? -40 : 10))
                    }
                }
            }
            .rotationEffect(.degrees(-8), anchor: .top)
            .scaleEffect(1.15, anchor: .top)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .clipped()
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: Ember.canvas.opacity(0.55), location: 0),
                        .init(color: Ember.canvas.opacity(0), location: 0.18),
                        .init(color: Ember.canvas.opacity(0), location: 0.45),
                        .init(color: Ember.canvas, location: 0.97),
                    ], startPoint: .top, endPoint: .bottom)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The first run's buttons: a light pill for the main action, a dark outlined one beside it, and
/// orange once, for the step that finally reaches content.
struct FirstRunPillStyle: ButtonStyle {
    enum Kind { case primary, secondary, accent }
    var kind: Kind = .primary
    var height: CGFloat = 54

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .tracking(-0.2)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(foreground)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(background, in: .capsule)
            .overlay {
                if kind == .secondary { Capsule().strokeBorder(Ember.outline, lineWidth: 1) }
            }
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }

    private var foreground: Color {
        switch kind {
        case .primary: Ember.canvas
        case .secondary: Ember.ink
        case .accent: Ember.onAccent
        }
    }

    private var background: Color {
        switch kind {
        case .primary: Ember.ink
        case .secondary: Ember.raised
        case .accent: Ember.accent
        }
    }
}

/// The small orange-avatar line: "Erik sent you a zine".
struct FirstRunSentLine: View {
    let text: String

    var body: some View {
        HStack(spacing: 9) {
            FirstRunArt(palette: .orange, seed: 7)
                .frame(width: 22, height: 22)
                .clipShape(.circle)
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ember.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The big, tight headline every first-run screen opens with.
struct FirstRunHeadline: View {
    let text: String
    var size: CGFloat = 36

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .bold))
            .tracking(-size * 0.038)
            .foregroundStyle(Ember.ink)
            .lineSpacing(-2)
            .minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// "STEP 2 OF 3" and the like.
struct FirstRunKicker: View {
    let text: String
    var color: Color = Ember.muted

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(color)
    }
}

/// The welcome's top bar: three thin segments, orange up to the current step, and a quiet "Later".
struct FirstRunStepHeader: View {
    let step: Int
    let count: Int
    let later: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                ForEach(0..<count, id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? Ember.accent : Ember.line)
                        .frame(height: 3)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(step + 1) of \(count)")
            Button("Later", action: later)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ember.muted)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("welcome-skip")
        }
        .padding(.leading, 24)
        .padding(.trailing, 14)
    }
}

/// A round dark button with a glyph, for Back on the email screens.
struct FirstRunCircleButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .frame(width: 44, height: 44)
                .background(Ember.raised, in: .circle)
        }
        .accessibilityLabel(label)
    }
}

/// "From Erik" with the zine's first picture, kept in view through the email screens.
struct FirstRunZineChip: View {
    let zine: NextFirstRunZine

    var body: some View {
        HStack(spacing: 8) {
            FirstRunPicture(url: zine.pictures.first, palette: .orange, seed: 11, size: CGSize(width: 26, height: 26))
                .clipShape(.rect(cornerRadius: 6))
            Text(zine.author.map { "From \($0)" } ?? "Your zine")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Ember.ink)
                .lineLimit(1)
        }
        .padding(.leading, 5)
        .padding(.trailing, 12)
        .frame(height: 36)
        .background(Ember.raised, in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

/// Keeps the window dark while a first-run screen shows, whatever the Appearance setting: the app
/// root reads `isActive` (an inner `preferredColorScheme` would lose to the root's), so the status
/// bar and presented sheets follow too.
@MainActor @Observable
final class FirstRunAppearance {
    static let shared = FirstRunAppearance()
    private var screens = 0
    var isActive: Bool { screens > 0 }

    fileprivate func appeared() { screens += 1 }
    fileprivate func disappeared() { screens = max(0, screens - 1) }
}

private struct FirstRunDark: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, .dark)
            .onAppear { FirstRunAppearance.shared.appeared() }
            .onDisappear { FirstRunAppearance.shared.disappeared() }
    }
}

extension View {
    /// Draws a first-run screen on Ember night (see `FirstRunAppearance`).
    func firstRunDark() -> some View { modifier(FirstRunDark()) }
}

/// Where an opened Duo's fold runs, for the first run's layouts. Debug builds can stand one in
/// with `-first-run-fake-fold` (a 12-point fold down the middle), so the opened layouts can be
/// checked on any wide Simulator when the Duo's hinge can't be moved.
enum FirstRunFold {
    static func vertical(_ proxy: GeometryProxy) -> ClosedRange<CGFloat>? {
        if let fake = fake(proxy.size) { return fake }
        return NextHomeLayout.verticalFold(division: division(proxy))
    }

    /// One face to keep a form on: the larger one, or the left when they are equal.
    static func readingRegion(_ proxy: GeometryProxy) -> CGRect {
        guard let fake = fake(proxy.size) else {
            return AdaptiveContentLayout.readingRegion(size: proxy.size, division: division(proxy))
        }
        let division = CGRect(x: fake.lowerBound, y: 0, width: fake.upperBound - fake.lowerBound, height: proxy.size.height)
        return AdaptiveContentLayout.readingRegion(size: proxy.size, division: division)
    }

    /// The Duo's fold, also while it is inactive: an opened Duo lying flat reports its division
    /// with `isActive == false`, and the first run keeps text and buttons off the crease either way.
    private static func division(_ proxy: GeometryProxy) -> CGRect? {
        if #available(iOS 27.1, *) {
            return proxy.reservedRegions(kind: .division, options: .includeInactive).first?.frame
        }
        return nil
    }

    private static func fake(_ size: CGSize) -> ClosedRange<CGFloat>? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-first-run-fake-fold"), size.width >= 588 {
            return (size.width / 2 - 6)...(size.width / 2 + 6)
        }
        #endif
        return nil
    }
}
