import SwiftUI
import WebKit

// Prototype: YouTube's own embedded player, inline on a video's bookmark page. Ads, YouTube's
// branding and its controls stay as YouTube draws them; the video never leaves the player.
// Playback stops when the app goes to the background (a web view has no background audio).

/// What the player page reports back.
enum NextYouTubePlayerEvent: Equatable {
    case ready
    case playing
    case paused
    case ended
    case failed(Int)
}

struct NextYouTubePlayerView: UIViewRepresentable {
    let videoID: String
    let start: Int
    var onEvent: (NextYouTubePlayerEvent) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(onEvent: onEvent) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // The person tapped Play: the video may start without a second tap inside the player.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.userContentController.add(WeakMessageHandler(context.coordinator), name: "zinePlayer")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.navigationDelegate = context.coordinator
        webView.accessibilityIdentifier = "next-bookmark-youtube-player"
        context.coordinator.loadedID = videoID
        webView.loadHTMLString(
            NextYouTubeEmbed.html(videoID: videoID, start: start), baseURL: URL(string: NextYouTubeEmbed.origin))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onEvent = onEvent
        guard context.coordinator.loadedID != videoID else { return }
        context.coordinator.loadedID = videoID
        webView.loadHTMLString(
            NextYouTubeEmbed.html(videoID: videoID, start: start), baseURL: URL(string: NextYouTubeEmbed.origin))
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "zinePlayer")
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var onEvent: (NextYouTubePlayerEvent) -> Void
        var loadedID: String?

        init(onEvent: @escaping (NextYouTubePlayerEvent) -> Void) {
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
