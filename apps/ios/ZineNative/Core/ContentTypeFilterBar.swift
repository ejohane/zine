import SwiftUI
import Observation

@Observable
final class ListTitleCollapseState {
    var progress: CGFloat

    init(progress: CGFloat = 0) {
        self.progress = progress
    }
}

struct ObservedListTitle: View {
    let title: String
    let state: ListTitleCollapseState
    var compact = false
    var background = ZineTheme.canvas

    var body: some View {
        if compact {
            CollapsedListTitle(title: title, progress: state.progress)
        } else {
            CollapsingListTitle(title: title, progress: state.progress, background: background)
        }
    }
}

struct CollapsingListTitle: View {
    let title: String
    let progress: CGFloat
    var background = ZineTheme.canvas

    var body: some View {
        Text(title)
            .font(.largeTitle.weight(.bold))
            .foregroundStyle(ZineTheme.primaryText)
            .scaleEffect(1 - (progress * 0.12), anchor: .leading)
            .opacity(1 - progress)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
            .listRowBackground(background)
            .listRowSeparator(.hidden)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHidden(progress >= 0.5)
    }

    static func collapseProgress(scrollOffset: CGFloat) -> CGFloat {
        min(max(scrollOffset / 44, 0), 1)
    }
}

struct CollapsedListTitle: View {
    let title: String
    let progress: CGFloat

    var body: some View {
        Text(title)
            .font(.headline.weight(.semibold))
            .foregroundStyle(ZineTheme.primaryText)
            .opacity(progress)
            .accessibilityHidden(progress < 0.5)
    }
}

enum FilteredListScrollState {
    static func collapseProgress(scrollOffset: CGFloat) -> CGFloat {
        min(max(scrollOffset / 44, 0), 1)
    }
}

struct ContentTypeFilterBar: View {
    @Binding var selection: ContentType?
    var background = ZineTheme.canvas

    private let options: [ContentType?] = [nil, .video, .podcast, .article, .post, .book]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            chips
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityLabel("Content format filters")
    }

    private var chips: some View {
        LazyHStack(spacing: 8) {
            ForEach(options, id: \.self) { contentType in
                ContentTypeFilterChip(
                    title: contentType.map { "\($0.title)s" } ?? "All",
                    systemImage: contentType?.systemImage,
                    isSelected: selection == contentType
                ) {
                    selection = Self.toggledSelection(
                        current: selection,
                        option: contentType
                    )
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    static func toggledSelection(
        current: ContentType?,
        option: ContentType?
    ) -> ContentType? {
        current == option ? nil : option
    }
}

struct FilteredListLoadingRow: View {
    let label: String
    var background = ZineTheme.canvas

    var body: some View {
        ProgressView(label)
            .frame(maxWidth: .infinity, minHeight: 260)
            .listRowBackground(background)
            .listRowSeparator(.hidden)
    }
}

private struct ContentTypeFilterChip: View {
    let title: String
    let systemImage: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        chipButton
            .background(isSelected ? ZineTheme.brandAccent : ZineTheme.surface, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        isSelected
                            ? ZineTheme.brandAccent
                            : ZineTheme.border,
                        lineWidth: 1
                    )
            }
            .accessibilityLabel("\(title) filter")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var chipButton: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption.weight(.semibold))
                }

                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(isSelected ? ZineTheme.onAccent : ZineTheme.secondaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// `barVisibility` is the root's one navigation-bar visibility. Pass `.hidden` here rather than
    /// adding another `toolbarVisibility` around this modifier: conflicting values are resolved by
    /// modifier order (the outer one wins), which is easy to break by reordering.
    func zineRootNavigationChrome(
        compactTitle: String?, collapseProgress: CGFloat, collapseState: ListTitleCollapseState? = nil,
        barVisibility: Visibility = .visible
    ) -> some View {
        // This belongs to the root navigation entry, not the stack's current
        // depth. Removing its toolbar on push can lose the principal title
        // when SwiftUI restores the TabView after a pop (including swipe-back).
        // Destinations still own their own navigation-bar visibility.
        toolbarVisibility(barVisibility, for: .navigationBar)
            .toolbar {
                if let compactTitle {
                    ToolbarItem(placement: .principal) {
                        if let collapseState {
                            ObservedListTitle(title: compactTitle, state: collapseState, compact: true)
                        } else {
                            CollapsedListTitle(title: compactTitle, progress: collapseProgress)
                        }
                    }
                }
            }
    }

    func contentTypeFilterChrome(background: Color = ZineTheme.canvas) -> some View {
        toolbarBackground(background, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .zineNavigationBarContentBackdrop(background)
    }
}
