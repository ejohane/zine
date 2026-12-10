import SwiftUI
import WebKit

// Prototype: YouTube's or Spotify's own embedded player, inline on a bookmark page. Ads, the
// service's branding and its controls stay as the service draws them. Playback stops when the
// app goes to the background (a web view has no background audio).

/// What the player page reports back.
enum NextEmbeddedPlayerEvent: Equatable {
    case ready
    case playing
    case paused
    case ended
    case failed(Int)
}

struct NextEmbeddedPlayerView: UIViewRepresentable {
    let player: NextInlinePlayer
    let start: Int
    var onEvent: (NextEmbeddedPlayerEvent) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(onEvent: onEvent) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // The person tapped Play: the video may start without a second tap inside the player.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.userContentController.add(WeakMessageHandler(context.coordinator), name: "zinePlayer")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        let backing: UIColor = if case .youtube = player { .black } else { .clear }
        webView.isOpaque = false
        webView.backgroundColor = backing
        webView.scrollView.backgroundColor = backing
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.navigationDelegate = context.coordinator
        webView.accessibilityIdentifier = "next-bookmark-embedded-player"
        context.coordinator.loaded = player
        load(webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onEvent = onEvent
        guard context.coordinator.loaded != player else { return }
        context.coordinator.loaded = player
        load(webView)
    }

    /// The page is given an https origin naming the app: YouTube refuses a player with no
    /// referrer (error 153), and Spotify's player expects a secure page.
    private func load(_ webView: WKWebView) {
        webView.loadHTMLString(player.html(start: start), baseURL: URL(string: NextYouTubeEmbed.origin))
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "zinePlayer")
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var onEvent: (NextEmbeddedPlayerEvent) -> Void
        var loaded: NextInlinePlayer?

        init(onEvent: @escaping (NextEmbeddedPlayerEvent) -> Void) {
            self.onEvent = onEvent
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            if let code = body["error"] as? Int {
                onEvent(.failed(code))
            } else if body["ready"] != nil {
                onEvent(.ready)
            } else if let state = body["state"] as? Int {
                // YT.PlayerState: 0 ended, 1 playing, 2 paused.
                switch state {
                case 0: onEvent(.ended)
                case 1: onEvent(.playing)
                case 2: onEvent(.paused)
                default: break
                }
            }
        }

        /// The player page and YouTube's own frames load inside; a tap on the YouTube logo or a
        /// title (a top-level navigation away) goes to the system, which hands it to the app.
        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            let isMainFrame = action.targetFrame?.isMainFrame ?? true
            if isMainFrame, action.navigationType == .linkActivated || action.targetFrame == nil,
               let url = action.request.url
            {
                decisionHandler(.cancel)
                UIApplication.shared.open(url)
                return
            }
            decisionHandler(.allow)
        }
    }

    /// The content controller holds its handlers strongly; this breaks the cycle.
    private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ target: WKScriptMessageHandler) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }
}
