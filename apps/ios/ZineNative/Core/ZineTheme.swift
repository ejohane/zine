import SwiftUI
import UIKit

enum ZineTheme {
    enum Role: CaseIterable, Hashable {
        case canvas
        case surface
        case raised
        case primaryText
        case readerBodyText
        case secondaryText
        case border
        case brandAccent
        case onAccent
        case inlineLink
        case bookmarkDescriptionLink

        var lightHex: String {
            switch self {
            case .canvas: "F5F7F8"
            case .surface: "FFFFFF"
            case .raised: "E9EDF0"
            case .primaryText: "151719"
            case .readerBodyText: "151719"
            case .secondaryText: "5D646C"
            case .border: "CFD4DA"
            case .brandAccent: "EF661F"
            case .onAccent: "000000"
            case .inlineLink: "B64012"
            case .bookmarkDescriptionLink: "000000"
            }
        }

        var darkHex: String {
            switch self {
            case .canvas: "000000"
            case .surface: "14171A"
            case .raised: "20252A"
            case .primaryText: "F5F7F8"
            case .readerBodyText: "D8DCE0"
            case .secondaryText: "B2BAC2"
            case .border: "343A40"
            case .brandAccent: "EF661F"
            case .onAccent: "000000"
            case .inlineLink: "FFAD7C"
            case .bookmarkDescriptionLink: "FFFFFF"
            }
        }
    }

    static let canvas = color(.canvas)
    static let surface = color(.surface)
    static let raised = color(.raised)
    static let primaryText = color(.primaryText)
    static let readerBodyText = color(.readerBodyText)
    static let secondaryText = color(.secondaryText)
    static let border = color(.border)
    static let brandAccent = color(.brandAccent)
    static let onAccent = color(.onAccent)
    static let inlineLink = color(.inlineLink)
    static let bookmarkDescriptionLink = color(.bookmarkDescriptionLink)
    static let tertiaryText = secondaryText.opacity(0.72)

    static func color(_ role: Role) -> Color {
        Color(uiColor: uiColor(role))
    }

    static func uiColor(_ role: Role) -> UIColor {
        UIColor { traits in
            resolvedUIColor(role, interfaceStyle: traits.userInterfaceStyle)
        }
    }

    static func resolvedUIColor(
        _ role: Role,
        interfaceStyle: UIUserInterfaceStyle
    ) -> UIColor {
        UIColor(zineHex: interfaceStyle == .dark ? role.darkHex : role.lightHex)
    }

    @MainActor
    static func configureUIKitAppearance() {
        UINavigationBar.appearance().tintColor = uiColor(.brandAccent)
        UITabBar.appearance().tintColor = uiColor(.brandAccent)
        UITabBar.appearance().unselectedItemTintColor = uiColor(.secondaryText)

        UIRefreshControl.appearance().tintColor = uiColor(.brandAccent)
        UIPageControl.appearance().currentPageIndicatorTintColor = uiColor(.brandAccent)
        UIPageControl.appearance().pageIndicatorTintColor = uiColor(.secondaryText).withAlphaComponent(0.3)
    }
}

struct ZineLoadingView: View {
    let label: String
    var background = ZineTheme.canvas

    var body: some View {
        ProgressView(label)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(ZineTheme.primaryText)
            .tint(ZineTheme.brandAccent)
            .background(background)
    }
}

private extension UIColor {
    convenience init(zineHex hex: String) {
        let value = UInt64(hex, radix: 16) ?? 0
        self.init(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension View {
    func zineNavigationBarContentBackdrop(_ background: Color) -> some View {
        overlay(alignment: .top) {
            GeometryReader { geometry in
                // Cover only the actual top safe area, outside the content.
                // A fixed navigation-bar minimum obscures in-content titles
                // when adaptive bars move to a side edge (for example on Duo).
                let topInset = max(0, geometry.safeAreaInsets.top)
                background
                    .frame(height: topInset)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .offset(y: -topInset)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    func zineAppTheme() -> some View {
        foregroundStyle(ZineTheme.primaryText)
            .tint(ZineTheme.brandAccent)
            .background(ZineTheme.canvas.ignoresSafeArea())
    }

    func zineScreenChrome() -> some View {
        scrollContentBackground(.hidden)
            .background(ZineTheme.canvas)
            .foregroundStyle(ZineTheme.primaryText)
            .tint(ZineTheme.brandAccent)
            .toolbarBackground(ZineTheme.canvas, for: .navigationBar)
            // Automatic visibility turns opaque after scrolling. Because UIKit's
            // navigation bar is shared by the stack, that opaque layer otherwise
            // crossfades above the outgoing screen during an interactive pop.
            .toolbarBackground(.hidden, for: .navigationBar)
            .zineNavigationBarContentBackdrop(ZineTheme.canvas)
    }

    func zineTabShellChrome() -> some View {
        tint(ZineTheme.brandAccent)
            .background(ZineTheme.canvas)
            .toolbarBackground(ZineTheme.canvas, for: .tabBar)
    }

    func zinePushedDestinationChrome() -> some View {
        toolbarBackground(.hidden, for: .navigationBar)
            .zineTabStackPage()
    }

    /// A page pushed on a tab's own stack: the tab bar as that stack asks for its pages
    /// (`zineTabStackPageTabBar`), hidden so the page covers it as it did when pages were pushed
    /// over the whole tab view. Unchanged outside such a stack.
    func zineTabStackPage() -> some View {
        modifier(ZineTabStackPageModifier())
    }
}

private struct ZineTabStackPageModifier: ViewModifier {
    @Environment(\.zineTabStackPageTabBar) private var tabBar

    func body(content: Content) -> some View {
        content.toolbarVisibility(tabBar, for: .tabBar)
    }
}

extension EnvironmentValues {
    /// The tab bar's visibility on pages pushed on the current tab's own stack; set on the stack.
    @Entry var zineTabStackPageTabBar: Visibility = .automatic
}


extension ZineTheme {
    /// User-selected widget backgrounds are resolved separately from the app palette.
    /// Black or white is selected by WCAG contrast; metadata keeps that same contrast.
    struct WidgetPalette {
        let rgb: WidgetRGB
        var background: Color { Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1) }
        var text: Color { rgb.usesDarkText ? .black : .white }
        var placeholder: Color { text.opacity(0.08) }
    }
}
