import Foundation
import XCTest
@testable import ZineCore

final class NextObservabilityTests: XCTestCase {
    /// `GET /v1/status` as `ownerStatus` in apps/api/src/stats.ts answers.
    static let status = #"""
    {"observedAt":"2026-12-13T16:00:00.000Z","healthy":false,
     "alerts":[
       {"code":"jobs_failed","status":"open","firstSeenAt":"2026-12-13T15:00:00.000Z","lastSeenAt":"2026-12-13T16:00:00.000Z","resolvedAt":null,"occurrences":1},
       {"code":"cron_stale","status":"resolved","firstSeenAt":"2026-12-10T01:00:00.000Z","lastSeenAt":"2026-12-10T02:00:00.000Z","resolvedAt":"2026-12-10T02:00:00.000Z","occurrences":2}],
     "cron":{"lastStartedAt":"2026-12-13T15:59:00.000Z","lastSucceededAt":"2026-12-13T15:59:30.000Z","lastFailedAt":null,"errorCategory":null,"ageSeconds":30},
     "jobs":{"failed":2,"ready":0,"oldestReadyAgeSeconds":null},
     "subscriptions":{"active":40,"stale":0,"errors":1,"oldestSuccessAt":"2026-12-13T14:00:00.000Z"},
     "homeEdition":{"generatedAt":"2026-12-13T11:00:00.000Z"},
     "push":{"devices":1,"configured":false},
     "releaseSha":"18025023fa0ec42c"}
    """#

    /// `GET /v1/stats?days=7` as `usageStats` answers.
    static let stats = #"""
    {"period":{"from":"2026-12-07T00:00:00.000Z","to":"2026-12-13T16:00:00.000Z","days":7},
     "activity":{"daysActive":3,"sessions":5,"shown":40,"opened":9,"openedItems":8,"finished":2,"saved":4,"searches":1},
     "backlog":{"open":120,"saved":4,"finished":2,"archived":1,"change":1},
     "inbox":{"arrived":30,"saved":3,"dismissed":10,"waiting":17,"medianHoursToTriage":5.5},
     "home":{"editionsPublished":6,"opensBySection":[{"surface":"home","section":"Your picks","opened":4},{"surface":"inbox","section":null,"opened":1}]},
     "byType":[{"type":"video","opened":5,"finished":1},{"type":"article","opened":4,"finished":1}],
     "creators":[{"name":"Someone","opened":3,"finished":1,"dismissed":0,"shown":6}],
     "daily":[{"date":"2026-12-08","opened":4,"finished":1,"saved":2},{"date":"2026-12-13","opened":5,"finished":1,"saved":2}]}
    """#

    func testDecodesStatus() throws {
        let status = try JSONDecoder().decode(NextStatus.self, from: Data(Self.status.utf8))
        XCTAssertFalse(status.healthy)
        XCTAssertEqual(status.openAlerts.map(\.title), ["Background jobs failed"])
        XCTAssertEqual(status.resolvedAlerts.map(\.title), ["Scheduled work stopped"])
        XCTAssertEqual(status.jobs.failed, 2)
        XCTAssertNil(status.jobs.oldestReadyAgeSeconds)
        XCTAssertEqual(status.cron.ageSeconds, 30)
        XCTAssertEqual(status.push, .init(devices: 1, configured: false))
    }

    func testNamesEveryAlertPlainly() {
        XCTAssertEqual(NextStatus.title(forAlert: "queue_stalled"), "Background work is stuck")
        XCTAssertEqual(NextStatus.title(forAlert: "jobs_failed"), "Background jobs failed")
        XCTAssertEqual(NextStatus.title(forAlert: "subscriptions_stale"), "Subscriptions are behind")
        XCTAssertEqual(NextStatus.title(forAlert: "cron_stale"), "Scheduled work stopped")
        XCTAssertEqual(NextStatus.title(forAlert: "cron_failed"), "Scheduled run failed")
        XCTAssertEqual(NextStatus.title(forAlert: "home_edition_stale"), "No new Home edition")
        XCTAssertEqual(NextStatus.title(forAlert: "cloudflare_monitor"), "Cloudflare alert")
        XCTAssertEqual(NextStatus.title(forAlert: "something_new"), "Something New")
    }

    func testDecodesStatsAndFillsEveryDay() throws {
        let stats = try JSONDecoder().decode(NextStats.self, from: Data(Self.stats.utf8))
        XCTAssertEqual(stats.activity.opened, 9)
        XCTAssertEqual(stats.inbox.medianHoursToTriage, 5.5)
        XCTAssertEqual(stats.home.opensBySection.map(\.section), ["Your picks", nil])
        let days = stats.filledDays()
        XCTAssertEqual(days.map(\.date), [
            "2026-12-07", "2026-12-08", "2026-12-09", "2026-12-10", "2026-12-11", "2026-12-12", "2026-12-13",
        ])
        XCTAssertEqual(days.map(\.opened), [0, 4, 0, 0, 0, 0, 5])
        XCTAssertEqual(NextStats.typeTitle("podcast_episode"), "Podcasts")
    }

    func testStatsAndDeviceRequests() async throws {
        NextBookmarkServer.reset { request in
            switch (request.method, request.path) {
            case ("GET", "/v1/stats"): .json(Self.stats)
            case ("POST", "/v1/devices"):
                .json(#"{"id":"dev_1","environment":"sandbox","createdAt":"x","updatedAt":"x"}"#)
            case ("DELETE", _): .json("", status: 204)
            case ("POST", "/v1/devices/test"): .error(503, code: "push_not_configured")
            default: .error(404)
            }
        }
        let client = NextBookmarkServer.client()
        _ = try await client.stats(days: 500)
        let device = try await client.registerDevice(token: "ab01", environment: "sandbox", appVersion: "0.1 (2026121301)")
        XCTAssertEqual(device.id, "dev_1")
        try await client.removeDevice(id: "dev_1")
        do {
            try await client.sendTestNotification()
            XCTFail("Expected push_not_configured")
        } catch let NextAPIError.service(status, code, _, _) {
            XCTAssertEqual(status, 503)
            XCTAssertEqual(code, "push_not_configured")
        }
        let log = NextBookmarkServer.log
        XCTAssertEqual(log[0].query, ["days": "365"], "Clamped to what the API takes")
        XCTAssertEqual(log[1].body, #"{"appVersion":"0.1 (2026121301)","environment":"sandbox","token":"ab01"}"#)
        XCTAssertEqual(log[2].method, "DELETE")
        XCTAssertEqual(log[2].path, "/v1/devices/dev_1")
    }

    func testReadsAdminFromMeAndTreatsAnythingElseAsNotAdmin() async throws {
        XCTAssertEqual(
            try JSONDecoder().decode(NextMe.self, from: Data(#"{"id":"u1","contributor":true,"scopes":null,"admin":true}"#.utf8)),
            NextMe(id: "u1", admin: true))
        XCTAssertFalse(try JSONDecoder().decode(NextMe.self, from: Data(#"{"id":"u1","contributor":true,"scopes":null}"#.utf8)).admin)
        XCTAssertFalse(try JSONDecoder().decode(NextMe.self, from: Data(#"{"id":"u1","admin":"yes"}"#.utf8)).admin)

        NextBookmarkServer.reset { request in
            request.path == "/v1/me" ? .json(#"{"id":"u1","admin":true}"#) : .error(404)
        }
        let admin = await NextBookmarkServer.client().isAdmin()
        XCTAssertTrue(admin)
        XCTAssertEqual(NextBookmarkServer.log.map(\.path), ["/v1/me"])
        NextBookmarkServer.reset { _ in .json(#"{"id":"u1","admin":false}"#) }
        let reader = await NextBookmarkServer.client().isAdmin()
        XCTAssertFalse(reader)
        NextBookmarkServer.reset { _ in .error(500) }
        let failed = await NextBookmarkServer.client().isAdmin()
        XCTAssertFalse(failed, "An error is not admin")
    }

    func testPushTokensAreLowercaseHexAndStatusLinksAreRecognised() {
        XCTAssertEqual(NextPush.hex(Data([0x00, 0xAB, 0x10, 0xFF])), "00ab10ff")
        XCTAssertTrue(NextPush.isStatusLink(URL(string: "zine://status")!))
        XCTAssertFalse(NextPush.isStatusLink(URL(string: "zine://widget/home")!))
        XCTAssertFalse(NextPush.isStatusLink(URL(string: "https://status.example.com")!))
    }

    func testKeepsThirtyDaysOfDiagnostics() throws {
        let now = Date()
        var summary = NextDiagnosticsSummary()
        summary.add(diagnostics: [
            .init(kind: .crash, date: now.addingTimeInterval(-3600), build: "2026121301", detail: "signal 11"),
            .init(kind: .hang, date: now.addingTimeInterval(-40 * 86_400), build: "2026110101", detail: nil),
        ], metrics: [
            .init(date: now.addingTimeInterval(-86_400), build: "2026121301", launchMilliseconds: 420, hangMilliseconds: 0),
            .init(date: now.addingTimeInterval(-31 * 86_400), build: "2026110101"),
        ], now: now)
        XCTAssertEqual(summary.diagnostics.map(\.kind), [.crash])
        XCTAssertEqual(summary.count(of: .crash), 1)
        XCTAssertEqual(summary.count(of: .hang), 0)
        XCTAssertEqual(summary.metrics.map(\.launchMilliseconds), [420])

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("diag-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        summary.save(to: file)
        let loaded = NextDiagnosticsSummary.load(from: file)
        XCTAssertEqual(loaded.diagnostics.first?.detail, "signal 11")
    }
}
