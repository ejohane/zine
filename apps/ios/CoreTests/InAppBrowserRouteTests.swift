import Foundation
import XCTest
@testable import ZineCore

final class InAppBrowserRouteTests: XCTestCase {
    private func route(_ string: String) -> InAppBrowserRoute { InAppBrowserRoute(url: URL(string: string)!) }

    func testWebPagesOpenInApp() {
        XCTAssertEqual(route("https://www.theatlantic.com/ideas/archive/2026/12/story/"), .inApp)
        XCTAssertEqual(route("http://example.com"), .inApp)
        XCTAssertEqual(route("https://someone.substack.com/p/post"), .inApp)
        XCTAssertEqual(route("https://www.apple.com/newsroom/"), .inApp)
    }

    func testAppLinksStayWithTheirApps() {
        XCTAssertEqual(route("https://www.youtube.com/watch?v=abc"), .system)
        XCTAssertEqual(route("https://youtu.be/abc"), .system)
        XCTAssertEqual(route("https://open.spotify.com/episode/abc"), .system)
        XCTAssertEqual(route("https://x.com/someone/status/1"), .system)
        XCTAssertEqual(route("https://twitter.com/someone"), .system)
        XCTAssertEqual(route("https://podcasts.apple.com/us/podcast/id1"), .system)
        XCTAssertEqual(route("https://overcast.fm/+abc"), .system)
    }

    func testNonWebSchemesGoToTheSystem() {
        XCTAssertEqual(route("mailto:someone@example.com"), .system)
        XCTAssertEqual(route("zine://widget/home"), .system)
        XCTAssertEqual(route("overcast://x-callback-url/add?url=x"), .system)
    }

    func testLookalikeHostsAreNotClaimed() {
        XCTAssertEqual(route("https://notyoutube.com/watch"), .inApp)
        XCTAssertEqual(route("https://youtube.com.evil.example/"), .inApp)
    }
}
