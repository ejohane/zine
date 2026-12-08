import SafariServices
import SwiftUI
import UIKit

/// Opens web pages in an in-app Safari sheet (SFSafariViewController) over whatever is on screen.
/// Article opens ask for Reader, which Safari enters when it can recognise the page as an article.
@MainActor
enum InAppBrowser {
    /// Opens `url` in the in-app browser when it is a web page that no app claims, otherwise hands
    /// it to the system. Returns false only when nothing could open it.
    @discardableResult
    static func open(_ url: URL, reader: Bool = false) -> Bool {
        guard InAppBrowserRoute(url: url) == .inApp, let presenter = topViewController() else {
            UIApplication.shared.open(url)
            return true
        }
        let configuration = SFSafariViewController.Configuration()
        configuration.entersReaderIfAvailable = reader
        configuration.barCollapsingEnabled = true
        let safari = SFSafariViewController(url: url, configuration: configuration)
        safari.dismissButtonStyle = .done
        safari.preferredControlTintColor = ZineTheme.uiColor(.brandAccent)
        presenter.present(safari, animated: true)
        return true
    }

    /// The app-wide `openURL`: every SwiftUI `openURL`, `Link` and tapped text link goes through here.
    static let openURLAction = OpenURLAction { url in
        guard InAppBrowserRoute(url: url) == .inApp else { return .systemAction }
        return open(url) ? .handled : .systemAction
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let windows = scene?.windows ?? []
        guard var top = (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
