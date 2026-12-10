import Foundation

// Prototype: plays a saved YouTube video on its bookmark page through YouTube's own embedded
// (IFrame) player, instead of leaving for the YouTube app. Foundation only, so the rules are
// tested headless; `NextYouTubePlayerView` draws it in a web view.
//
// The page is loaded with an https base address that names the app, as YouTube asks of apps that
// embed the player in a web view: without a referrer the player refuses with error 153.

enum NextYouTubeEmbed {
    /// The origin the player page claims, and so the referrer YouTube sees: the app's bundle id.
    static let origin = "https://app.zine.native"

    /// The 11-character video id of a YouTube watch, short, live, embed or youtu.be link.
    static func videoID(from link: String) -> String? {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased()
        else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        let id: String?
        if host == "youtu.be" || host == "www.youtu.be" {
            id = path.count == 1 ? path.first : nil
        } else if ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtube-nocookie.com",
                   "www.youtube-nocookie.com"].contains(host)
        {
            if url.path == "/watch" {
                id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "v" })?.value
            } else if path.count == 2, ["shorts", "live", "embed", "v"].contains(path[0]) {
                id = path[1]
            } else {
                id = nil
            }
        } else {
            id = nil
        }
        guard let id, id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil else { return nil }
        return id
    }

    /// The video to play inline for this item, or nil when it opens elsewhere as before.
    static func videoID(for item: NextItem) -> String? {
        guard NextBookmarkText.kindOf(item.content.type) == .video else { return nil }
        return videoID(from: item.content.url)
    }

    /// Where to start: the saved position in whole seconds, when one was recorded in seconds and
    /// the item is not finished.
    static func startSeconds(for item: NextItem) -> Int {
        guard item.progress.completedAt == nil, item.progress.unit == "seconds",
              let position = item.progress.position, position >= 1
        else { return 0 }
        if let duration = item.content.durationSeconds, duration > 0, position >= duration - 5 { return 0 }
        return Int(position)
    }

    /// YouTube's player errors (`onError`): what the page says before offering the YouTube app.
    static func message(forError code: Int) -> String {
        switch code {
        case 101, 150, 152: "The owner doesn't allow this video to play outside YouTube."
        case 100: "This video is private or was removed."
        case 153: "YouTube wouldn't load the player here."
        default: "This video couldn't play here."
        }
    }

    /// The page that hosts the player, filling the web view.
    static func html(videoID: String, start: Int) -> String {
        """
        <!doctype html>
        <html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;padding:0;height:100%;background:#000;overflow:hidden}\
        #player{position:absolute;top:0;left:0;width:100%;height:100%}</style>
        </head><body>
        <div id="player"></div>
        <script>
        function post(m){try{window.webkit.messageHandlers.zinePlayer.postMessage(m)}catch(e){}}
        var tag=document.createElement('script');tag.src='https://www.youtube.com/iframe_api';
        tag.onerror=function(){post({error:-1})};document.head.appendChild(tag);
        function onYouTubeIframeAPIReady(){
          new YT.Player('player',{
            videoId:'\(videoID)',
            playerVars:{playsinline:1,autoplay:1,rel:0,start:\(max(0, start)),origin:'\(origin)',widget_referrer:'\(origin)'},
            events:{
              onReady:function(e){e.target.playVideo();post({ready:true})},
              onStateChange:function(e){post({state:e.data})},
              onError:function(e){post({error:e.data})}
            }
          });
        }
        </script>
        </body></html>
        """
    }
}
