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

extension View {
    /// The root of a tab's own stack: the tab bar shows again whenever this root is the page on top.
    ///
    /// Pages pushed on the stack hide the bar (`zineTabStackPage`). After Back, a swipe back let
    /// go of half way, or a tab tap that emptied the stack, Home sometimes came back with no tab
    /// bar at all (Erik, 15 Dec 2026), so `ZineTabRootTabBarRestorer` shows it again if it is
    /// still hidden once the stack has settled on this root. The root leaves the bar `.automatic`:
    /// asking for `.visible` here outranked the pushed pages' `.hidden`, and the bar then showed
    /// on every page (Erik, build 2026121504). `showsTabBar` false (an immersive reader in the
    /// root's own split view) hides it and restores nothing.
    func zineTabStackRoot(showsTabBar: Bool = true) -> some View {
        toolbarVisibility(showsTabBar ? .automatic : .hidden, for: .tabBar)
            .background { ZineTabRootTabBarRestorer(isEnabled: showsTabBar) }
    }
}

/// Shows the tab bar again when the stack root it sits in is on top, settled and the bar is still
/// hidden (see `zineTabStackRoot`). Reads only as the root comes on screen, never while scrolling.
struct ZineTabRootTabBarRestorer: UIViewRepresentable {
    var isEnabled = true

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.isHidden = true
        view.isEnabled = isEnabled
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.isEnabled = isEnabled
    }

    final class Probe: UIView {
        var isEnabled = true
        /// Bumped by every appearance, so only the latest one's checks run.
        private var request = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            request += 1
            let current = request
            // Past the system's pop, tab switch and rotation animations.
            for delay in Self.settleChecks {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.request == current else { return }
                    self.restoreIfNeeded()
                }
            }
        }

        static let settleChecks: [TimeInterval] = [0.4, 0.9, 1.6]

        private func restoreIfNeeded() {
            guard isEnabled, window != nil, let controller = Self.owningController(of: self),
                  Self.isSettledOnTop(controller),
                  let tabs = controller.tabBarController,
                  Self.isTabBarHidden(tabs) else { return }
            tabs.setTabBarHidden(false, animated: true)
        }

        /// The view controller whose view holds `view`.
        static func owningController(of view: UIView) -> UIViewController? {
            var responder: UIResponder? = view
            while let next = responder?.next {
                if let controller = next as? UIViewController { return controller }
                responder = next
            }
            return nil
        }

        /// Whether `controller` is (inside) its stack's top page with no push, pop or swipe back
        /// under way, and nothing presented over it.
        static func isSettledOnTop(_ controller: UIViewController) -> Bool {
            guard let navigation = controller.navigationController,
                  navigation.transitionCoordinator == nil,
                  navigation.presentedViewController == nil,
                  let top = navigation.topViewController else { return false }
            var current: UIViewController? = controller
            while let candidate = current, candidate !== navigation {
                if candidate === top { return navigation.viewControllers.count == 1 }
                current = candidate.parent
            }
            return false
        }

        static func isTabBarHidden(_ tabs: UITabBarController) -> Bool {
            tabs.isTabBarHidden || tabs.tabBar.isHidden
        }
    }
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
