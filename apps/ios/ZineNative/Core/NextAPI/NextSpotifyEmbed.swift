import Foundation

// Prototype: plays a saved Spotify episode or track on its bookmark page through Spotify's own
// embedded player (its iFrame API), instead of leaving for the Spotify app. Foundation only, so
// the rules are tested headless; `NextEmbeddedPlayerView` draws it in a web view.
//
// Podcast episodes generally play in full. Songs play a short preview unless the person is
// signed in to Spotify inside the player.

enum NextSpotifyEmbed {
    /// The embed's compact height, as Spotify draws it.
    static let height: Double = 152

    /// `spotify:episode:…` or `spotify:track:…` for an open.spotify.com episode or track link.
    static func uri(from link: String) -> String? {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.lowercased() == "open.spotify.com"
        else { return nil }
        // Localised links carry a leading "intl-xx" segment; embed links an "embed" one.
        let path = url.pathComponents.filter { $0 != "/" && $0 != "embed" && !$0.hasPrefix("intl-") }
        guard path.count == 2, ["episode", "track"].contains(path[0]),
              path[1].range(of: #"^[A-Za-z0-9]{22}$"#, options: .regularExpression) != nil
        else { return nil }
        return "spotify:\(path[0]):\(path[1])"
    }

    /// The episode or track to play inline for this item, or nil when it opens elsewhere as before.
    static func uri(for item: NextItem) -> String? {
        uri(from: item.content.url)
    }

    /// The page that hosts the player, filling the web view. Posts `{ready}`, `{state}` (1 playing,
    /// 2 paused, 0 ended, as YouTube's) and `{error}` to the `zinePlayer` handler.
    static func html(uri: String, start: Int) -> String {
        """
        <!doctype html>
        <html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
        <style>html,body{margin:0;padding:0;height:100%;background:transparent;overflow:hidden}\
        #player{width:100%;height:100%}</style>
        </head><body>
        <div id="player"></div>
        <script>
        function post(m){try{window.webkit.messageHandlers.zinePlayer.postMessage(m)}catch(e){}}
        window.onSpotifyIframeApiReady=function(IFrameAPI){
          var start=\(max(0, start)),sought=start==0,last=null;
          IFrameAPI.createController(document.getElementById('player'),
            {uri:'\(uri)',width:'100%',height:'\(Int(height))'},
            function(c){
              c.addListener('ready',function(){post({ready:true});c.play()});
              c.addListener('playback_update',function(e){
                var d=e.data||{};
                if(!d.isPaused&&!sought){sought=true;c.seek(start)}
                var s=d.isPaused?(d.duration>0&&d.position>=d.duration-1000?0:2):1;
                if(s!==last){last=s;post({state:s})}
              });
            });
        };
        var tag=document.createElement('script');tag.src='https://open.spotify.com/embed/iframe-api/v1';
        tag.onerror=function(){post({error:-1})};document.head.appendChild(tag);
        </script>
        </body></html>
        """
    }

    static let failureMessage = "Spotify's player couldn't load here."
}
