import Foundation
import XCTest
@testable import ZineCore

final class NextPodcastAppTests: XCTestCase {
    func testOnlyEpisodesWithoutAPodcastAppLinkAreRedirected() {
        let publisher = URL(string: "https://anchor.fm/businesssuccessjapan/episodes/abc")!
        XCTAssertTrue(NextPodcastApp.shouldRedirect(url: publisher, type: "podcast_episode", platform: "web"))
        XCTAssertFalse(NextPodcastApp.shouldRedirect(url: publisher, type: "article", platform: "web"))
        for saved in ["https://overcast.fm/+AbC", "https://castro.fm/episode/AbC", "https://pca.st/episode/1",
                      "https://podcasts.apple.com/podcast/id1?i=2", "https://open.spotify.com/episode/x"] {
            XCTAssertFalse(NextPodcastApp.shouldRedirect(
                url: URL(string: saved)!, type: "podcast_episode", platform: nil), saved)
        }
    }

    func testNothingChangesUntilAnAppIsPicked() {
        let defaults = UserDefaults(suiteName: "NextPodcastAppTests")!
        defaults.removePersistentDomain(forName: "NextPodcastAppTests")
        XCTAssertNil(NextPodcastApp.chosen(defaults))
        defaults.set("", forKey: PodcastPlayer.preferenceKey)
        XCTAssertNil(NextPodcastApp.chosen(defaults))
        defaults.set("CASTRO", forKey: PodcastPlayer.preferenceKey)
        XCTAssertEqual(NextPodcastApp.chosen(defaults), .castro)
    }

    func testDirectoryMatchPrefersTitleThenShowThenLength() throws {
        let json = #"{"results":[{"trackName":"Episode 1: Hello!","collectionId":1,"collectionName":"Other Show","trackTimeMillis":600000},{"trackName":"Episode 1 - Hello","collectionId":2,"collectionName":"Business Success Japan","trackTimeMillis":3398000,"trackViewUrl":"https://podcasts.apple.com/us/podcast/hello/id2?i=1000682611824&uo=4"},{"trackName":"Something else","collectionId":3}]}"#
        let results = try JSONDecoder().decode(NextPodcastApp.DirectoryResults.self, from: Data(json.utf8)).results
        let found = NextPodcastApp.match(results, title: "Episode 1: Hello", show: "Business Success Japan", durationSeconds: nil)
        XCTAssertEqual(found?.collectionId, 2)
        XCTAssertEqual(NextPodcastApp.match(results, title: "Episode 1: Hello", show: nil, durationSeconds: 590)?.collectionId, 1)
        XCTAssertNil(NextPodcastApp.match(results, title: "Missing", show: nil, durationSeconds: nil))
        XCTAssertEqual(
            NextPodcastApp.appleEpisodeURL(found?.trackViewUrl)?.absoluteString,
            "https://podcasts.apple.com/us/podcast/hello/id2?i=1000682611824")
        XCTAssertNil(NextPodcastApp.appleEpisodeURL("https://attacker.example/id2?i=1"))
    }

    func testShowLinksForEachApp() {
        XCTAssertEqual(NextPodcastApp.showURL(.overcast, collectionId: 42)?.absoluteString, "https://overcast.fm/itunes42")
        XCTAssertEqual(NextPodcastApp.showURL(.pocketCasts, collectionId: 42)?.absoluteString, "https://pca.st/itunes/42")
        XCTAssertEqual(NextPodcastApp.showURL(.castro, collectionId: 42)?.absoluteString, "https://castro.fm/itunes/42")
    }

    func testFindsTheEpisodeOnACastroShowPage() {
        let html = """
        <h3 class="episode-title" title="Unlocking Innovation">
          <a href="https://castro.fm/episode/C8MV5i" class="episode-title-link">
            Unlocking Innovation
          </a>
        </h3>
        <h3 class="episode-title"><a href="https://castro.fm/episode/hBH7Z9" class="episode-title-link">
            Connecting with the Japanese Consumer &amp; Timothy Connor
        </a></h3>
        """
        XCTAssertEqual(
            NextPodcastApp.castroEpisodeURL(showPage: html, title: "Connecting with the Japanese Consumer & Timothy Connor"),
            URL(string: "https://castro.fm/episode/hBH7Z9"))
        XCTAssertNil(NextPodcastApp.castroEpisodeURL(showPage: html, title: "Not listed"))
    }
}
