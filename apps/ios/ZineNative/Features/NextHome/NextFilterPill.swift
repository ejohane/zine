import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// One of Home's floating filter pills (All, Videos, Podcasts, Articles, Posts): a piece of glass,
/// ink-tinted when selected. Shared by Home's filter row and the Library page's.
struct NextFilterPill: View {
    let filter: NextContentFilter
    let selected: Bool
    let layout: NextHomeLayout
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: filter.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(selected ? Ember.accent : Ember.accentText)
                    .frame(width: 20, height: 20)
                Text(filter.title)
                    .font(.system(size: 14, weight: .semibold))
            }
            .padding(.leading, layout.pillLeading)
            .padding(.trailing, layout.pillTrailing)
            .frame(height: NextHomeLayout.tabHeight)
            .foregroundStyle(selected ? Ember.canvas : Ember.ink)
            .contentShape(.rect(cornerRadius: ZineNextTokens.Radius.bubble))
            .modifier(NextHomeGlass(shape: .rect(cornerRadius: ZineNextTokens.Radius.bubble), selected: selected))
        }
        .buttonStyle(NextHomePillStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A round glass button the height of the pills (Settings on Home, Search on Library).
struct NextGlassCircleButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .frame(width: NextHomeLayout.tabHeight, height: NextHomeLayout.tabHeight)
                .contentShape(.circle)
                .modifier(NextHomeGlass(shape: .circle, selected: false))
        }
        .buttonStyle(.nextBookmark)
        .accessibilityLabel(label)
    }
}
