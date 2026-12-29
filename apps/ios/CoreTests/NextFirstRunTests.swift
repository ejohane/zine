import Foundation
import XCTest
@testable import ZineCore

final class NextFirstRunTests: XCTestCase {
    func testCountsAZinesMixMostFirst() {
        XCTAssertEqual(
            NextFirstRunZine.mix(types: ["article", "video", "podcast_episode", "video", "thread", "video", "article"]),
            "3 videos, 2 reads, 1 podcast, 1 post")
        XCTAssertEqual(NextFirstRunZine.mix(types: ["podcast_episode", "article"]), "1 podcast, 1 read",
                       "a tie keeps videos, podcasts, reads, posts order")
        XCTAssertNil(NextFirstRunZine.mix(types: []))
    }

    func testOpenedZineShowsWhoAndWhat() throws {
        func card(_ id: String, _ type: String, thumb: String? = nil, note: String? = nil) -> String {
            let thumbField = thumb.map { #","thumbnail":"\#($0)""# } ?? ""
            let noteField = note.map { #","note":"\#($0)""# } ?? ""
            return #"{"id":"\#(id)","savedAt":null,"progress":{"position":null,"unit":null,"completedAt":null},"content":{"url":"https://example.com/\#(id)","type":"\#(type)","title":"T \#(id)"\#(thumbField)}\#(noteField)}"#
        }
        let json = """
        {"kind":"public","title":"Things worth your evening","author":{"name":"Erik"},
         "sections":[{"id":"s1","title":"Start","layout":"lead","cards":[
           \(card("a", "video", thumb: "https://img.example/a.jpg", note: " Watch this first ")),
           \(card("b", "podcast_episode")),\(card("c", "video", thumb: "https://img.example/c.jpg"))]}]}
        """
        let zine = NextFirstRunZine(shared: try JSONDecoder().decode(NextSharedZine.self, from: Data(json.utf8)))
        XCTAssertEqual(zine.sentLine, "Erik sent you a zine")
        XCTAssertEqual(zine.possessive, "Erik's zine")
        XCTAssertEqual(zine.metaLine, "3 picks · 2 videos, 1 podcast")
        XCTAssertEqual(zine.pictures.map(\.absoluteString), ["https://img.example/a.jpg", "https://img.example/c.jpg"])
        XCTAssertEqual(zine.lead?.title, "T a")
        XCTAssertEqual(zine.lead?.note, "Watch this first")
    }

    func testPersonalLinkPreviewHasOnlyTitleAndSender() throws {
        let json = #"{"kind":"invite","title":"For Sam","author":{"name":null},"spent":false}"#
        let zine = NextFirstRunZine(shared: try JSONDecoder().decode(NextSharedZine.self, from: Data(json.utf8)))
        XCTAssertEqual(zine.title, "For Sam")
        XCTAssertEqual(zine.sentLine, "A friend sent you a zine")
        XCTAssertEqual(zine.possessive, "Your zine")
        XCTAssertNil(zine.metaLine)
        XCTAssertTrue(zine.pictures.isEmpty)
        XCTAssertNil(zine.lead)
    }

    func testFollowingSummary() {
        func source(_ name: String, _ platform: String) -> NextFollowedSource {
            NextFollowedSource(subscriptionId: name, sourceId: name, name: name, url: "https://example.com",
                               platform: platform, createdAt: "", lastSuccessAt: nil, lastErrorCode: nil, waiting: 0)
        }
        let all = [source("Hard Fork", "rss"), source("Fireship", "youtube"), source("Dithering", "rss"),
                   source("Sharp Tech", "rss"), source("Stratechery", "substack"), source("Accidental Tech", "rss")]
        XCTAssertEqual(NextFirstRunFollowing.podcasts(all).count, 4)
        XCTAssertEqual(NextFirstRunFollowing.channels(all).map(\.title), ["Fireship"])
        XCTAssertEqual(NextFirstRunFollowing.count(1, one: "show", many: "shows"), "1 show")
        XCTAssertEqual(NextFirstRunFollowing.summary(NextFirstRunFollowing.podcasts(all)),
                       "Following Hard Fork, Dithering, Sharp Tech and 1 more")
        XCTAssertNil(NextFirstRunFollowing.summary([]))
    }

    func testRSSFeedsAreLabelledApartFromPodcasts() throws {
        let json = #"""
        {"sources":[
          {"subscriptionId":"a","sourceId":"a","name":"Daring Fireball","url":"https://daringfireball.net","platform":"rss","createdAt":"","waiting":0,"podcast":false},
          {"subscriptionId":"b","sourceId":"b","name":"Dithering","url":"https://dithering.fm","platform":"rss","createdAt":"","waiting":2,"podcast":true},
          {"subscriptionId":"c","sourceId":"c","name":"Older answer","url":"https://example.com","platform":"rss","createdAt":"","waiting":0},
          {"subscriptionId":"d","sourceId":"d","name":"Ajey Gore","url":"https://ajeygore.in","platform":"web","createdAt":"","waiting":0,"podcast":false},
          {"subscriptionId":"e","sourceId":"e","name":"Huberman Lab","url":"https://www.hubermanlab.com","platform":"web","createdAt":"","waiting":0,"podcast":true},
          {"subscriptionId":"f","sourceId":"f","name":"Building Healthier","url":"https://b.substack.com","platform":"substack","createdAt":"","waiting":0,"podcast":false},
          {"subscriptionId":"g","sourceId":"g","name":"Fireship","url":"https://www.youtube.com/channel/a","platform":"youtube","createdAt":"","waiting":0,"podcast":false}
        ]}
        """#
        struct List: Decodable { var sources: [NextFollowedSource] }
        let sources = try JSONDecoder().decode(List.self, from: Data(json.utf8)).sources
        XCTAssertEqual(sources.map(\.platformLabel), ["RSS", "Podcast", "RSS", "RSS", "Podcast", "Substack", "YouTube"])
        XCTAssertEqual(sources.map(\.isBlogFeed), [true, false, true, true, false, true, false])
        XCTAssertEqual(
            NextFollowedSource.blogFeeds(sources).map(\.title),
            ["Ajey Gore", "Building Healthier", "Daring Fireball", "Older answer"])
        XCTAssertEqual(sources[0].symbol, "dot.radiowaves.up.forward")
        XCTAssertEqual(sources[1].symbol, "dot.radiowaves.left.and.right")
    }

    func testImportResultCarriesTheNextBatch() throws {
        let json = #"{"followed":150,"already":0,"failed":0,"results":[],"total":320,"offset":0,"next":150}"#
        let result = try JSONDecoder().decode(NextFollowResult.self, from: Data(json.utf8))
        XCTAssertEqual(result.next, 150)
        XCTAssertEqual(result.total, 320)
    }

    func testReceivedZineSaysWhoSentItAndFindsItsPictures() throws {
        let json = #"""
        [{"code":"b4qby88hvw","title":"Evening","author":{"name":"Erik"},"publishedAt":"","receivedAt":"","openedAt":"","items":24,"coverItemId":"a","coverItemIds":["a","b","c","d"]},
         {"code":"nickszine1","title":"Nick's Zine","author":{"name":null},"publishedAt":"","receivedAt":"","openedAt":"","items":1,"coverItemId":"e"}]
        """#
        let zines = try JSONDecoder().decode([NextReceivedZine].self, from: Data(json.utf8))
        XCTAssertEqual(zines.map(\.sender), ["From Erik · 24 items", "Sent to you · 1 item"])
        XCTAssertEqual(zines.map(\.coverPictures), [["a", "b", "c", "d"], ["e"]])
    }
}
