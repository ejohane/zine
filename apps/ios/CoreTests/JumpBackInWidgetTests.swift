import Foundation
import XCTest
@testable import ZineCore

final class JumpBackInWidgetTests: XCTestCase {
    private let scope = JumpBackInWidgetScope(userID: "account-A", apiBaseURL: URL(string: "http://localhost:8756")!)

    func testLinksRoundTripEscapedIDsAndRejectAmbiguousRoutes() {
        let link = JumpBackInWidgetLink(scope: scope, bookmarkID: "item/with ?&unicode-é")
        XCTAssertEqual(JumpBackInWidgetLink(url: link.url), link)
        XCTAssertFalse(link.opensLink)
        let passedOn = JumpBackInWidgetLink(scope: scope, bookmarkID: "itm_1", opensLink: true)
        XCTAssertEqual(passedOn.url.path, "/open")
        XCTAssertEqual(JumpBackInWidgetLink(url: passedOn.url), passedOn)
        for value in [
            "https://widget/bookmark?id=a&user=b&api=https://api.myzine.app",
            "zine://widget/bookmark?id=a&id=b&user=c&api=https://api.myzine.app",
            "zine://widget/bookmark?id=a&user=&api=https://api.myzine.app",
            "zine://widget/bookmark?id=a&user=b&api=file:///tmp/data",
            "zine://widget/home", "zine://oauth/callback",
        ] {
            XCTAssertNil(JumpBackInWidgetLink(url: URL(string: value)!), value)
        }
        XCTAssertNotEqual(link.scope, JumpBackInWidgetScope(userID: "account-B", apiBaseURL: scope.apiBaseURL))
        XCTAssertNotEqual(link.scope, JumpBackInWidgetScope(userID: scope.userID, apiBaseURL: URL(string: "https://api.myzine.app")!))
    }

    func testSnapshotReplacementAndSignOutDoNotRetainPreviousAccountArtwork() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = JumpBackInWidgetStorage(directory: directory)
        let first = JumpBackInWidgetSnapshot(scope: scope, items: [
            JumpBackInWidgetItem(id: "a", title: "Title", creator: "Creator", symbol: "doc.text",
                                 artworkURL: nil, artwork: Data([1, 2, 3])),
        ])
        try storage.save(first)
        XCTAssertEqual(storage.load(), first)
        let second = JumpBackInWidgetSnapshot(
            scope: JumpBackInWidgetScope(userID: "account-B", apiBaseURL: scope.apiBaseURL), items: [])
        try storage.save(second)
        XCTAssertEqual(storage.load(), second)
        storage.clear()
        XCTAssertNil(storage.load())
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testSnapshotsFromBeforeLinksStillDecode() throws {
        let json = #"{"scope":{"userID":"a","apiBaseURL":"https://api.myzine.app"},"items":[{"id":"itm_1","title":"T","creator":"C","symbol":"book"}]}"#
        let snapshot = try JSONDecoder().decode(JumpBackInWidgetSnapshot.self, from: Data(json.utf8))
        XCTAssertNil(snapshot.items[0].link)
    }

    func testAnOpenedItemMovesToTheFront() {
        var snapshot = JumpBackInWidgetSnapshot(scope: scope, items: ["a", "b", "c"].map {
            JumpBackInWidgetItem(id: $0, title: $0, creator: "", symbol: "book", artworkURL: nil)
        })
        snapshot.promote("c")
        snapshot.promote("missing")
        XCTAssertEqual(snapshot.items.map(\.id), ["c", "a", "b"])
    }

    func testOpensWaitPerAccountUntilTheyAreSent() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let outbox = WidgetOpenOutbox(directory: directory)
        XCTAssertEqual(outbox.pending(for: scope), [])
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let link = URL(string: "https://www.youtube.com/watch?v=abcdefghijk")!
        let other = JumpBackInWidgetScope(userID: "account-B", apiBaseURL: scope.apiBaseURL)
        let later = WidgetOpen(at: now, scope: scope, bookmarkID: "itm_2", link: link)
        let first = WidgetOpen(at: now - 60, scope: scope, bookmarkID: "itm_1", link: link)
        let theirs = WidgetOpen(at: now, scope: other, bookmarkID: "itm_3", link: link)
        let old = WidgetOpen(at: now - WidgetOpenOutbox.maxAge, scope: scope, bookmarkID: "itm_4", link: link)
        for open in [later, first, theirs, old] { outbox.add(open) }
        XCTAssertEqual(outbox.pending(for: scope, now: now), [first, later])
        outbox.remove(first)
        XCTAssertEqual(outbox.pending(for: scope, now: now), [later])
        XCTAssertEqual(outbox.pending(for: other, now: now), [theirs])
        WidgetOpenOutbox(directory: nil).add(later)
        XCTAssertEqual(WidgetOpenOutbox(directory: nil).pending(for: scope), [])
    }

    func testAWaitingOpenIsSentWithItsTimeAndId() throws {
        let open = WidgetOpen(at: Date(timeIntervalSince1970: 1_800_000_000), scope: scope, bookmarkID: "itm_1",
                              link: URL(string: "kindle://book?action=open&asin=B079WVJZCH")!)
        let context = NextOpenContext(open)
        XCTAssertEqual(context.surface, "widget")
        XCTAssertEqual(context.destination, "platform")
        XCTAssertEqual(context.openId, open.id)
        XCTAssertEqual(context.openedAt, NextActivityEvent.timestamp(open.at))
        XCTAssertFalse(context.isEmpty)
    }

    func testCorruptOrUnavailableStorageReturnsEmptyState() throws {
        XCTAssertNil(JumpBackInWidgetStorage(directory: nil).load())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("partial JSON".utf8).write(to: directory.appendingPathComponent("jump-back-in.json"))
        XCTAssertNil(JumpBackInWidgetStorage(directory: directory).load())
    }
}

final class WidgetColorTests: XCTestCase {
    func testColorParsingAndContrastAcrossSRGBCube() {
        XCTAssertNil(WidgetRGB(hex: "GGFF00"))
        XCTAssertNil(WidgetRGB(hex: "12345678"))
        XCTAssertEqual(WidgetRGB(hex: "#ef661f"), WidgetRGB(hex: "EF661F"))
        XCTAssertTrue(WidgetRGB(hex: "FFFFFF")!.usesDarkText)
        XCTAssertFalse(WidgetRGB(hex: "000000")!.usesDarkText)
        for red in stride(from: 0, through: 255, by: 17) {
            for green in stride(from: 0, through: 255, by: 17) {
                for blue in stride(from: 0, through: 255, by: 17) {
                    let hex = String(format: "%02X%02X%02X", red, green, blue)
                    XCTAssertGreaterThanOrEqual(WidgetRGB(hex: hex)!.textContrast, 4.5, hex)
                }
            }
        }
    }

    func testSavedColorIdentitySurvivesEditsAndSelectionsStayIndependent() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = WidgetColorStorage(directory: directory)
        try storage.save([WidgetSavedColor(id: "a", name: "Paper", hex: "FFFFFF"),
                          WidgetSavedColor(id: "b", name: "Ink", hex: "000000")])
        XCTAssertEqual(storage.color(for: "a"), WidgetRGB(hex: "FFFFFF"))
        XCTAssertEqual(storage.color(for: "b"), WidgetRGB(hex: "000000"))
        try storage.save([WidgetSavedColor(id: "a", name: "Renamed", hex: "EF661F"),
                          WidgetSavedColor(id: "b", name: "Ink", hex: "000000")])
        XCTAssertEqual(storage.color(for: "a"), WidgetRGB(hex: "EF661F"))
        XCTAssertEqual(storage.color(for: "b"), WidgetRGB(hex: "000000"))
        try storage.save([])
        XCTAssertNil(storage.color(for: "a"))
        XCTAssertNil(storage.color(for: "clear"))
        XCTAssertNil(storage.color(for: nil))
    }
}
