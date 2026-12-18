import Foundation
import XCTest
@testable import ZineCore

final class NextActivityTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("NextActivityTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var file: URL { directory.appendingPathComponent("activity.json") }

    private func event(_ n: Int) -> NextActivityEvent {
        NextActivityEvent(.screenViewed, props: ["screen": "home"], id: "evt_\(String(format: "%05d", n))")
    }

    /// Records what was sent; `answers` decides each call's outcome in turn (default: taken).
    private final class Sink: @unchecked Sendable {
        let lock = NSLock()
        var batches: [[NextActivityEvent]] = []
        var answers: [Error?] = []

        func send(_ batch: [NextActivityEvent]) throws {
            let answer: Error? = lock.withLock {
                batches.append(batch)
                return answers.isEmpty ? nil : answers.removeFirst()
            }
            if let answer { throw answer }
        }

        var sizes: [Int] { lock.withLock { batches.map(\.count) } }
    }

    private func recorder(_ sink: Sink, file: URL? = nil, calendar: Calendar = .current) -> NextActivityRecorder {
        NextActivityRecorder(fileURL: file, calendar: calendar) { try sink.send($0) }
    }

    // MARK: Events

    func testEncodesAnEventAsTheAPITakesIt() throws {
        let date = Date(timeIntervalSince1970: 1_765_630_800.25)
        let event = NextActivityEvent(
            .itemShown, at: date, itemID: "itm_1", surface: "Home",
            props: ["section": "Your picks", "position": 2, "editionId": "hed_1"], id: "evt_fixed")
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(event)) as! [String: Any]
        XCTAssertEqual(json["id"] as? String, "evt_fixed")
        XCTAssertEqual(json["type"] as? String, "item_shown")
        XCTAssertEqual(json["itemId"] as? String, "itm_1")
        XCTAssertEqual(json["surface"] as? String, "home")
        XCTAssertEqual(json["props"] as? NSDictionary, ["section": "Your picks", "position": 2, "editionId": "hed_1"])
        let at = try XCTUnwrap(json["at"] as? String)
        XCTAssertNotNil(at.range(of: #"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}(Z|[+-]\d\d:\d\d)$"#, options: .regularExpression), at)
        XCTAssertEqual(ISO8601DateFormatter.withFractional.date(from: at), date)

        let bare = try JSONSerialization.jsonObject(with: JSONEncoder().encode(NextActivityEvent(.sessionStarted))) as! [String: Any]
        XCTAssertNil(bare["props"], "No props, no key")
        XCTAssertNil(bare["itemId"])
        XCTAssertTrue(UUID(uuidString: bare["id"] as! String) != nil, "A UUID made on the device")
    }

    func testKeepsAtMostTwelvePropsOfEightyCharacters() {
        var props: [String: NextActivityValue] = [:]
        for n in 0..<14 { props[String(format: "p%02d", n)] = .number(Double(n)) }
        props["p00"] = .string(String(repeating: "x", count: 200))
        props["p01"] = .number(.nan)
        props["p02"] = .bool(true)
        let event = NextActivityEvent(.searchRun, props: props)
        XCTAssertEqual(event.props?.count, 12)
        XCTAssertEqual(event.props?["p00"], .string(String(repeating: "x", count: 80)))
        XCTAssertNil(event.props?["p01"], "Not a finite number")
        XCTAssertEqual(event.props?["p02"], .bool(true))
        XCTAssertNil(event.props?["p13"], "The thirteenth by name is dropped")
    }

    func testLabelsAreLowercaseSnakeCase() {
        XCTAssertEqual(NextActivity.label("Home"), "home")
        XCTAssertEqual(NextActivity.label("Jump back"), "jump_back")
        XCTAssertNil(NextActivity.label("1st"))
        XCTAssertNil(NextActivity.label("café"))
    }

    // MARK: Batching

    func testSendsInBatchesOfAHundredAndForgetsWhatWasTaken() async {
        let sink = Sink()
        let recorder = recorder(sink)
        for n in 0..<250 { await recorder.record(event(n)) }
        let sent = await recorder.flush()
        XCTAssertEqual(sent, 250)
        XCTAssertEqual(sink.sizes, [100, 100, 50])
        XCTAssertEqual(sink.batches.first?.first?.id, "evt_00000", "Oldest first")
        let pending = await recorder.pending
        XCTAssertTrue(pending.isEmpty)
        let again = await recorder.flush()
        XCTAssertEqual(again, 0)
        XCTAssertEqual(sink.sizes.count, 3, "Nothing left to send")
    }

    func testKeepsABatchOnNoConnection401429And5xx() async {
        let keep: [Error] = [
            NextAPIError.transport(path: "/v1/activity", code: -1009, description: "offline"),
            NextAPIError.service(status: 401, code: "unauthorized", message: "", requestID: nil),
            NextAPIError.service(status: 429, code: "rate_limited", message: "", requestID: nil),
            NextAPIError.service(status: 500, code: "internal", message: "", requestID: nil),
            NextAPIError.service(status: 503, code: "unavailable", message: "", requestID: nil),
            NextAPIError.token("expired"),
        ]
        for error in keep {
            let sink = Sink()
            sink.answers = [error]
            let recorder = recorder(sink)
            for n in 0..<3 { await recorder.record(event(n)) }
            let sent = await recorder.flush()
            XCTAssertEqual(sent, 0, "\(error)")
            let pending = await recorder.pending
            XCTAssertEqual(pending.map(\.id), ["evt_00000", "evt_00001", "evt_00002"], "\(error)")
            // The next send delivers them.
            let later = await recorder.flush()
            XCTAssertEqual(later, 3, "\(error)")
        }
    }

    func testDropsABatchTheServerRefusesWithAnother4xxAndGoesOn() async {
        let sink = Sink()
        sink.answers = [NextAPIError.service(status: 422, code: "validation_error", message: "", requestID: nil)]
        let recorder = recorder(sink)
        for n in 0..<150 { await recorder.record(event(n)) }
        let sent = await recorder.flush()
        XCTAssertEqual(sent, 50, "The refused hundred are dropped; the next fifty go")
        XCTAssertEqual(sink.sizes, [100, 50])
        let pending = await recorder.pending
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(NextActivityRecorder.disposition(of: NextAPIError.service(status: 400, code: "", message: "", requestID: nil)), .drop)
        XCTAssertEqual(NextActivityRecorder.disposition(of: NextAPIError.service(status: 404, code: "", message: "", requestID: nil)), .drop)
        XCTAssertEqual(NextActivityRecorder.disposition(of: CancellationError()), .keep)
    }

    func testKeepsTheNewestTwoThousand() async {
        let recorder = recorder(Sink())
        for n in 0..<2005 { await recorder.record(event(n)) }
        let pending = await recorder.pending
        XCTAssertEqual(pending.count, 2000)
        XCTAssertEqual(pending.first?.id, "evt_00005")
        XCTAssertEqual(pending.last?.id, "evt_02004")
    }

    func testKeepsEventsRecordedWhileABatchIsOnItsWay() async {
        let gate = Gate()
        let recorder = NextActivityRecorder(fileURL: nil) { _ in await gate.wait() }
        await recorder.record(event(1))
        let flushing = Task { await recorder.flush() }
        await gate.waitUntilWaiting()
        await recorder.record(event(2))
        await gate.open()
        let sent = await flushing.value
        XCTAssertEqual(sent, 2, "The second goes in the next batch, not lost with the first")
        let pending = await recorder.pending
        XCTAssertTrue(pending.isEmpty)
    }

    func testSurvivesARelaunch() async {
        let first = recorder(Sink(), file: file)
        await first.record(event(1))
        await first.recordShown(itemID: "itm_1", origin: NextOpenContext(surface: "home", section: "Picks", position: 0))
        let second = recorder(Sink(), file: file)
        let pending = await second.pending
        XCTAssertEqual(pending.count, 2)
        let again = await second.recordShown(itemID: "itm_1", origin: NextOpenContext(surface: "home"))
        XCTAssertFalse(again, "The day's ledger is kept with the queue")
    }

    // MARK: item_shown

    func testRecordsACardOncePerSurfacePerLocalDay() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let recorder = recorder(Sink(), calendar: calendar)
        let morning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 9)))
        let night = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 23, minute: 30)))
        let tomorrow = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 0, minute: 10)))
        let home = NextOpenContext(surface: "home", section: "Your picks", position: 1, editionId: "hed_1")

        let first = await recorder.recordShown(itemID: "itm_1", origin: home, at: morning)
        let sameDay = await recorder.recordShown(itemID: "itm_1", origin: home, at: night)
        let inbox = await recorder.recordShown(itemID: "itm_1", origin: NextOpenContext(surface: "inbox", position: 0), at: night)
        let nextDay = await recorder.recordShown(itemID: "itm_1", origin: home, at: tomorrow)
        let noSurface = await recorder.recordShown(itemID: "itm_2", origin: NextOpenContext(), at: tomorrow)
        XCTAssertEqual([first, sameDay, inbox, nextDay, noSurface], [true, false, true, true, false])

        let shown = await recorder.pending
        XCTAssertEqual(shown.map(\.type), ["item_shown", "item_shown", "item_shown"])
        XCTAssertEqual(shown.first?.itemId, "itm_1")
        XCTAssertEqual(shown.first?.surface, "home")
        XCTAssertEqual(shown.first?.props, ["section": "Your picks", "position": 1, "editionId": "hed_1"])
    }

    // MARK: Requests

    func testPostsBatchesToActivity() async throws {
        NextBookmarkServer.reset { _ in .json(#"{"accepted":1,"ignored":0}"#) }
        let event = NextActivityEvent(.screenViewed, at: Date(timeIntervalSince1970: 0), props: ["screen": "stats"], id: "evt_00000001")
        try await NextBookmarkServer.client().sendActivity([event])
        let request = try XCTUnwrap(NextBookmarkServer.log.first)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/v1/activity")
        XCTAssertEqual(request.contentType, "application/json")
        let body = try XCTUnwrap(request.body)
        XCTAssertTrue(body.hasPrefix(#"{"events":[{"at":""#), body)
        XCTAssertTrue(body.contains(#""id":"evt_00000001","props":{"screen":"stats"},"type":"screen_viewed"}]}"#), body)
    }

    func testAnOpenSendsWhereItCameFrom() async throws {
        NextBookmarkServer.reset { _ in .json(#"{"itemId":"itm_1","openedAt":"2026-12-13T16:00:00.000Z"}"#) }
        let context = NextOpenContext(surface: "home", section: "  Your picks ", position: 3, editionId: "hed_9").to(.reader)
        try await NextBookmarkServer.client().recordOpen(itemID: "itm_1", context: context)
        try await NextBookmarkServer.client().recordOpen(itemID: "itm_1")
        let log = NextBookmarkServer.log
        XCTAssertEqual(log.map(\.path), ["/v1/items/itm_1/opened", "/v1/items/itm_1/opened"])
        XCTAssertEqual(log[0].body, #"{"destination":"reader","editionId":"hed_9","position":3,"section":"Your picks","surface":"home"}"#)
        XCTAssertEqual(log[0].contentType, "application/json")
        XCTAssertNil(log[1].body, "No context, no body, as before")
        XCTAssertNil(log[1].contentType)
    }

    func testOpenDestinations() {
        let origin = NextOpenContext(surface: "library", section: "In progress", position: 0)
        XCTAssertEqual(origin.toLink(platform: "youtube").destination, "platform")
        XCTAssertEqual(origin.toLink(platform: nil).destination, "safari")
        XCTAssertEqual(origin.toLink(platform: "web").destination, "safari")
        XCTAssertEqual(origin.to(.reader).destination, "reader")
        XCTAssertEqual(NextOpenContext(section: String(repeating: "s", count: 100)).section?.count, 80)
        XCTAssertTrue(NextOpenContext(section: "  ").isEmpty)
    }

    // MARK: Sessions, progress, search

    func testASessionStartsAfterThirtyMinutesAway() {
        let now = Date()
        XCTAssertFalse(NextActivity.startsSession(leftAt: nil, now: now))
        XCTAssertFalse(NextActivity.startsSession(leftAt: now.addingTimeInterval(-29 * 60), now: now))
        XCTAssertTrue(NextActivity.startsSession(leftAt: now.addingTimeInterval(-30 * 60), now: now))
    }

    func testProgressCrossesEachMarkOnce() {
        var fresh = NextProgressMilestones()
        XCTAssertEqual(fresh.reach(0.1), [])
        XCTAssertEqual(fresh.reach(0.3), [25])
        XCTAssertEqual(fresh.reach(0.28), [])
        XCTAssertEqual(fresh.reach(0.95), [50, 90])
        XCTAssertEqual(fresh.reach(1), [])

        var resumed = NextProgressMilestones(start: 0.6)
        XCTAssertEqual(resumed.reach(0.7), [], "25 and 50 were passed before this reading")
        XCTAssertEqual(resumed.reach(0.9), [90])
    }

    func testASearchIsSentOnceWithWhereAResultWasOpened() throws {
        var search = NextSearchActivity(mode: "library")
        XCTAssertNil(search.searched(results: 4, filter: "videos"))
        let replaced = try XCTUnwrap(search.searched(results: 2))
        XCTAssertEqual(replaced.type, "search_run")
        XCTAssertEqual(replaced.surface, "search")
        XCTAssertEqual(replaced.props, ["mode": "library", "results": 4, "filter": "videos"])
        let opened = try XCTUnwrap(search.opened(position: 1))
        XCTAssertEqual(opened.props, ["mode": "library", "results": 2, "openedPosition": 1])
        XCTAssertNil(search.opened(position: 0), "Already sent")
        XCTAssertNil(search.finish())
        _ = search.searched(results: 0)
        XCTAssertEqual(search.finish()?.props, ["mode": "library", "results": 0])
    }

    // MARK: Home origins

    func testPlacesHomeCardsInTheirSections() {
        func card(_ id: String) -> NextCardItem {
            NextCardItem(
                id: id, kind: .article, url: URL(string: "https://example.com/\(id)")!, title: id,
                creator: .init(name: "C"))
        }
        func block(_ group: String, _ hero: String, _ rows: [String], index: Int, slot: Int) -> NextHomeBlock {
            NextHomeBlock(group: group, spread: NextSpread(hero: card(hero), rows: rows.map(card)), index: index, slot: slot)
        }
        let elements: [NextHomeElement] = [
            .rail(id: "inbox", title: "Inbox", cards: [card("a"), card("b")]),
            .section(id: "collection-1", title: "Your picks", blocks: [
                block("c1", "c", ["d", "e"], index: 0, slot: 0), block("c1", "f", [], index: 1, slot: 1),
            ]),
            .block(block("saves", "g", ["h"], index: 2, slot: 0), heading: "Everything else"),
            .block(block("saves", "i", ["a"], index: 3, slot: 1), heading: nil),
        ]
        let origins = NextHomeFeed.origins(elements, surface: "home", editionId: "hed_1", fallbackSection: "Saves")
        XCTAssertEqual(origins["a"], NextOpenContext(surface: "home", section: "Inbox", position: 0, editionId: "hed_1"),
                       "A card shown twice keeps its first place")
        XCTAssertEqual(origins["b"]?.position, 1)
        XCTAssertEqual(origins["c"]?.section, "Your picks")
        XCTAssertEqual(origins["e"]?.position, 2)
        XCTAssertEqual(origins["f"]?.position, 3, "Counting across the section's blocks")
        XCTAssertEqual(origins["g"]?.section, "Everything else")
        XCTAssertEqual(origins["i"]?.section, "Everything else")
        XCTAssertEqual(origins["i"]?.position, 2, "Loose blocks share one count")

        let plain = NextHomeFeed.origins(
            [.block(block("saves", "x", [], index: 0, slot: 0), heading: nil)],
            surface: "home", editionId: nil, fallbackSection: "Videos")
        XCTAssertEqual(plain["x"], NextOpenContext(surface: "home", section: "Videos", position: 0))
    }

    // MARK: Visibility events

    func testFailureRouteKeepsOnlyRouteWords() {
        XCTAssertEqual(NextAPIFailure.route("/v1/items/itm_8f2a91/opened"), "/v1/items/:id/opened")
        XCTAssertEqual(NextAPIFailure.route("/v1/inbox?limit=40&cursor=abc"), "/v1/inbox")
        XCTAssertEqual(NextAPIFailure.route("/v1/zines/Ab3dE/open"), "/v1/zines/:id/open")
        XCTAssertEqual(NextAPIFailure.route("/v1/people/%40someone"), "/v1/people/:id")
        XCTAssertEqual(NextAPIFailure.route("/v1/home/edition"), "/v1/home/edition")
    }

    func testFailureEventCarriesLabelsAndNumbersOnly() throws {
        let failure = NextAPIFailure(kind: .service, method: "GET", path: "/v1/items/itm_1/reader", status: 500, code: "internal")
        let event = failure.event
        XCTAssertEqual(event.type, "app_error")
        XCTAssertEqual(event.props?["route"], .string("GET /v1/items/:id/reader"))
        XCTAssertEqual(event.props?["status"], .number(500))
        XCTAssertEqual(event.props?["kind"], .string("service"))
        XCTAssertEqual(event.props?["code"], .string("internal"))
        XCTAssertNil(event.itemId)
    }

    func testTheSameFailureIsReportedOncePerTenMinutes() {
        var throttle = NextFailureThrottle()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let offline = NextAPIFailure(kind: .transport, method: "GET", path: "/v1/inbox", status: -1009)
        let other = NextAPIFailure(kind: .transport, method: "GET", path: "/v1/library", status: -1009)
        XCTAssertTrue(throttle.allows(offline, at: start))
        XCTAssertFalse(throttle.allows(offline, at: start.addingTimeInterval(60)))
        XCTAssertTrue(throttle.allows(other, at: start.addingTimeInterval(60)))
        XCTAssertTrue(throttle.allows(offline, at: start.addingTimeInterval(11 * 60)))
    }

    func testAppInfoNamesTheSystemAndDevice() {
        let props = NextAppInfo.props
        guard case let .string(os)? = props["os"], case let .string(device)? = props["device"] else {
            return XCTFail("os and device are strings")
        }
        XCTAssertFalse(os.isEmpty)
        XCTAssertFalse(device.isEmpty)
    }

    func testDiagnosticsAreSentOnceWithStableIDs() throws {
        let suite = "NextDiagnosticsUploadTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var summary = NextDiagnosticsSummary()
        let crash = NextDiagnosticsSummary.Diagnostic(kind: .crash, date: Date().addingTimeInterval(-3600), build: "2026121801", detail: "signal 11")
        let hang = NextDiagnosticsSummary.Diagnostic(kind: .hang, date: Date().addingTimeInterval(-60), build: "2026121801", detail: "2.1 s")
        summary.add(diagnostics: [crash, hang])

        var recorded: [NextActivityEvent] = []
        NextDiagnosticsUpload.send(summary: summary, defaults: defaults) { recorded.append($0) }
        XCTAssertEqual(recorded.map(\.type), ["app_diagnostic", "app_diagnostic"])
        XCTAssertEqual(recorded.first?.id, "diag_" + crash.id.uuidString)
        XCTAssertEqual(recorded.first?.props?["kind"], .string("crash"))
        XCTAssertEqual(recorded.first?.props?["detail"], .string("signal 11"))

        NextDiagnosticsUpload.send(summary: summary, defaults: defaults) { recorded.append($0) }
        XCTAssertEqual(recorded.count, 2, "nothing is sent twice")
    }
}

/// Holds a send until the test opens it.
private actor Gate {
    private var waiter: CheckedContinuation<Void, Never>?
    private var watchers: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            waiter = continuation
            watchers.forEach { $0.resume() }
            watchers = []
        }
    }

    func waitUntilWaiting() async {
        if waiter != nil { return }
        await withCheckedContinuation { watchers.append($0) }
    }

    func open() {
        isOpen = true
        waiter?.resume()
        waiter = nil
    }
}

extension ISO8601DateFormatter {
    static var withFractional: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }
}
