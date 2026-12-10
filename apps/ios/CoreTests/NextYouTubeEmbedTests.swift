import Foundation
import XCTest
@testable import ZineCore

/// Prototype: which bookmark pages play a YouTube video inline, and from where.
final class NextYouTubeEmbedTests: XCTestCase {
    typealias Embed = NextYouTubeEmbed

    private func item(
        url: String, type: String = "video", position: Double? = nil, unit: String? = "seconds",
        completedAt: String? = nil, duration: Double? = 600
    ) -> NextItem {
        NextItem(
            id: "itm_1", status: "saved", archived: false, savedAt: "2026-12-01T10:00:00.000Z",
            progress: NextProgress(position: position, unit: position == nil ? nil : unit, completedAt: completedAt),
            content: NextContent(
                url: url, platform: "youtube", type: type, title: "Title",
                creator: NextCreator(name: "Maker"), creatorImageUrl: nil,
                thumbnail: nil, description: nil, summary: nil,
                durationSeconds: duration, preview: nil, readMinutes: nil, threadPosts: nil))
    }

    func testVideoIDsFromYouTubeLinks() {
        XCTAssertEqual(Embed.videoID(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s"), "dQw4w9WgXcQ")
        XCTAssertEqual(Embed.videoID(from: "https://m.youtube.com/watch?v=dQw4w9WgXcQ"), "dQw4w9WgXcQ")
        XCTAssertEqual(Embed.videoID(from: "https://youtu.be/dQw4w9WgXcQ?si=abc"), "dQw4w9WgXcQ")
        XCTAssertEqual(Embed.videoID(from: "https://www.youtube.com/shorts/dQw4w9WgXcQ"), "dQw4w9WgXcQ")
        XCTAssertEqual(Embed.videoID(from: "https://www.youtube.com/live/dQw4w9WgXcQ"), "dQw4w9WgXcQ")
        XCTAssertEqual(Embed.videoID(from: "https://www.youtube.com/embed/dQw4w9WgXcQ"), "dQw4w9WgXcQ")
    }

    func testNotVideos() {
        XCTAssertNil(Embed.videoID(from: "https://www.youtube.com/@channel"))
        XCTAssertNil(Embed.videoID(from: "https://www.youtube.com/playlist?list=PL123"))
        XCTAssertNil(Embed.videoID(from: "https://www.youtube.com/watch?v=short"))
        XCTAssertNil(Embed.videoID(from: "https://example.com/watch?v=dQw4w9WgXcQ"))
        XCTAssertNil(Embed.videoID(from: "not a url"))
    }

    func testOnlyVideoItemsPlayInline() {
        XCTAssertEqual(Embed.videoID(for: item(url: "https://youtu.be/dQw4w9WgXcQ")), "dQw4w9WgXcQ")
        XCTAssertNil(Embed.videoID(for: item(url: "https://youtu.be/dQw4w9WgXcQ", type: "article")))
        XCTAssertNil(Embed.videoID(for: item(url: "https://vimeo.com/123")))
    }

    func testStartsFromTheSavedPosition() {
        let url = "https://youtu.be/dQw4w9WgXcQ"
        XCTAssertEqual(Embed.startSeconds(for: item(url: url)), 0)
        XCTAssertEqual(Embed.startSeconds(for: item(url: url, position: 125.7)), 125)
        XCTAssertEqual(Embed.startSeconds(for: item(url: url, position: 0.4, unit: "fraction")), 0)
        XCTAssertEqual(Embed.startSeconds(for: item(url: url, position: 125, completedAt: "2026-12-02")), 0)
        XCTAssertEqual(Embed.startSeconds(for: item(url: url, position: 598)), 0, "at the very end it starts over")
    }

    func testPlayerPageNamesTheAppAsItsOrigin() {
        let html = Embed.html(videoID: "dQw4w9WgXcQ", start: 30)
        XCTAssertTrue(html.contains("videoId:'dQw4w9WgXcQ'"))
        XCTAssertTrue(html.contains("start:30"))
        XCTAssertTrue(html.contains("playsinline:1"))
        XCTAssertTrue(html.contains("origin:'https://app.zine.native'"))
    }
}
