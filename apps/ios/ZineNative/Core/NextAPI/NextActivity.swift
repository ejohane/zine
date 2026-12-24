import Foundation

// Usage history from the app (`POST /v1/activity`, apps/api/docs/activity.md): what only the app
// can see. A session starting, a screen, a card on screen, how far into an item, a search. Saves,
// Inbox triage, archives and finishes are recorded by the API as they happen, so they are never
// sent from here. Opens are sent with `POST /v1/items/{id}/opened` and their `NextOpenContext`.
//
// Events hold ids, short labels and numbers only: never a search's words, a URL or saved text.

/// A property value: a string (80 characters at most), a number or a boolean.
enum NextActivityValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .number(value):
            // Whole numbers go as integers (`3`, not `3.0`).
            if value.rounded() == value, abs(value) < 1e15 { try container.encode(Int64(value)) } else { try container.encode(value) }
        case let .bool(value): try container.encode(value)
        }
    }
}

extension NextActivityValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral, ExpressibleByFloatLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(floatLiteral value: Double) { self = .number(value) }
}

/// One usage event as `POST /v1/activity` takes it.
struct NextActivityEvent: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Sendable {
        case sessionStarted = "session_started"
        case screenViewed = "screen_viewed"
        case itemShown = "item_shown"
        case itemProgressed = "item_progressed"
        case searchRun = "search_run"
        /// The app went to the background, with how long it was in front (`foregroundSeconds`).
        case appBackgrounded = "app_backgrounded"
        /// A first-run step: `step` (zine, follow, save), `action` (viewed, completed, skipped).
        case onboardingStep = "onboarding_step"
        /// A request that failed: `kind`, `route` (ids replaced by `:id`), `status`, `code`.
        case appError = "app_error"
        /// A MetricKit crash, hang or exception report: `kind`, `build`, `detail`.
        case appDiagnostic = "app_diagnostic"
        /// The app opened from a tapped notification: `kind` (`home` for an edition, `status`).
        case pushOpened = "push_opened"
    }

    /// Made on the device, so a batch sent twice after a lost answer counts once.
    var id: String
    var type: String
    /// Device time, ISO 8601 with its offset.
    var at: String
    var itemId: String?
    var surface: String?
    var props: [String: NextActivityValue]?

    static let maxProps = 12
    static let maxStringLength = 80

    init(
        _ kind: Kind, at date: Date = Date(), itemID: String? = nil, surface: String? = nil,
        props: [String: NextActivityValue] = [:], id: String = UUID().uuidString
    ) {
        self.id = id
        self.type = kind.rawValue
        self.at = Self.timestamp(date)
        self.itemId = itemID
        self.surface = surface.flatMap(NextActivity.label)
        let cleaned = Self.clean(props)
        self.props = cleaned.isEmpty ? nil : cleaned
    }

    /// At most 12 properties (by name, so the same ones are kept each time), strings cut to 80
    /// characters, numbers that are not finite dropped.
    static func clean(_ props: [String: NextActivityValue]) -> [String: NextActivityValue] {
        var kept: [String: NextActivityValue] = [:]
        for key in props.keys.sorted() {
            guard kept.count < maxProps, let value = props[key] else { break }
            switch value {
            case let .string(text): kept[key] = .string(String(text.prefix(maxStringLength)))
            case let .number(number) where number.isFinite: kept[key] = value
            case .number: continue
            case .bool: kept[key] = value
            }
        }
        return kept
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter.string(from: date)
    }
}

/// Where an open came from, sent as the body of `POST /v1/items/{id}/opened`.
struct NextOpenContext: Codable, Hashable, Sendable {
    /// `home`, `inbox`, `library`, `people`, `creator`, `search`, `bookmark`, `reader`, `widget`, `share`.
    var surface: String?
    /// The Home section's title or the list's name.
    var section: String?
    /// The card's place in its section or list, from 0.
    var position: Int?
    var editionId: String?
    /// `reader`, `player`, `platform` or `safari`.
    var destination: String?
    /// For an open sent after it happened (a widget tap): when it was, and an id that makes
    /// sending it twice count once.
    var openedAt: String?
    var openId: String?

    init(surface: String? = nil, section: String? = nil, position: Int? = nil, editionId: String? = nil, destination: String? = nil) {
        self.surface = surface.flatMap(NextActivity.label)
        let section = section?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.section = section.flatMap { $0.isEmpty ? nil : String($0.prefix(80)) }
        self.position = position.map { min(max($0, 0), 10_000) }
        self.editionId = editionId.flatMap { $0.isEmpty ? nil : String($0.prefix(100)) }
        self.destination = destination.flatMap(NextActivity.label)
    }

    /// A widget tap that opened the item in its own app.
    init(_ open: WidgetOpen) {
        self.init(surface: "widget", destination: Destination.platform.rawValue)
        openedAt = NextActivityEvent.timestamp(open.at)
        openId = open.id
    }

    var isEmpty: Bool { self == NextOpenContext() }

    enum Destination: String, Sendable {
        case reader, player, platform, safari
    }

    func to(_ destination: Destination) -> NextOpenContext {
        var copy = self
        copy.destination = destination.rawValue
        return copy
    }

    /// Where opening the item's link goes: a web page to Safari (in the app's browser), anything on
    /// a platform (YouTube, Spotify, X) to its app.
    func toLink(platform: String?) -> NextOpenContext {
        to(platform == nil || platform == "web" || platform == "" ? .safari : .platform)
    }

    /// The props an `item_shown` carries.
    var shownProps: [String: NextActivityValue] {
        var props: [String: NextActivityValue] = [:]
        if let section { props["section"] = .string(section) }
        if let position { props["position"] = .number(Double(position)) }
        if let editionId { props["editionId"] = .string(editionId) }
        return props
    }
}

enum NextActivity {
    /// A surface or destination as the API takes it: lowercase snake case, up to 32 characters.
    static func label(_ text: String) -> String? {
        let lowered = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }
        let label = String(String(lowered).prefix(32))
        guard let first = label.unicodeScalars.first, CharacterSet.lowercaseLetters.contains(first),
              label.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" })
        else { return nil }
        return label
    }

    /// A session starts at a cold launch, and on coming back after this long away.
    static let sessionGap: TimeInterval = 30 * 60

    /// Whether coming to the foreground at `now` starts a session, having left at `leftAt`.
    static func startsSession(leftAt: Date?, now: Date) -> Bool {
        guard let leftAt else { return false }
        return now.timeIntervalSince(leftAt) >= sessionGap
    }
}

/// The milestones an item's progress crosses: 25, 50 and 90 percent, each once. One already passed
/// where the reading starts does not count.
struct NextProgressMilestones: Sendable {
    static let marks = [25, 50, 90]
    private(set) var crossed: Set<Int>

    init(start fraction: Double? = nil) {
        let percent = (fraction ?? 0) * 100
        crossed = Set(Self.marks.filter { Double($0) <= percent })
    }

    /// The milestones newly reached at `fraction` (0 to 1), lowest first.
    mutating func reach(_ fraction: Double) -> [Int] {
        let percent = min(1, max(0, fraction)) * 100
        let new = Self.marks.filter { !crossed.contains($0) && Double($0) <= percent }
        crossed.formUnion(new)
        return new
    }
}

/// A search on one screen, sent once: when its results are replaced by the next search's, when a
/// result is opened (with `openedPosition`), or when the screen goes away.
struct NextSearchActivity: Sendable {
    let mode: String
    let surface: String
    private var pending: (results: Int, filter: String?)?

    init(mode: String, surface: String = "search") {
        self.mode = mode
        self.surface = surface
    }

    /// Results arrived for a new search. Returns the previous search's event, if it was never sent.
    mutating func searched(results: Int, filter: String? = nil, at date: Date = Date()) -> NextActivityEvent? {
        let previous = finish(at: date)
        pending = (results, filter)
        return previous
    }

    /// A result was opened: the search is sent with where the result was.
    mutating func opened(position: Int, at date: Date = Date()) -> NextActivityEvent? {
        finish(openedPosition: position, at: date)
    }

    /// The screen went away, or the search was cleared.
    mutating func finish(openedPosition: Int? = nil, at date: Date = Date()) -> NextActivityEvent? {
        guard let pending else { return nil }
        self.pending = nil
        var props: [String: NextActivityValue] = ["mode": .string(mode), "results": .number(Double(pending.results))]
        if let filter = pending.filter { props["filter"] = .string(filter) }
        if let openedPosition { props["openedPosition"] = .number(Double(openedPosition)) }
        return NextActivityEvent(.searchRun, at: date, surface: surface, props: props)
    }
}

/// Which app this is, sent with `session_started` so an admin can tell builds and devices apart.
enum NextAppInfo {
    static var props: [String: NextActivityValue] {
        var props: [String: NextActivityValue] = ["os": .string(os), "device": .string(device)]
        let info = Bundle.main.infoDictionary
        if let version = info?["CFBundleShortVersionString"] as? String { props["appVersion"] = .string(version) }
        if let build = info?["CFBundleVersion"] as? String { props["build"] = .string(build) }
        return props
    }

    /// "iOS 26.2" (or "macOS 15.1" in headless tests).
    static var os: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
        let name = "iOS"
        #else
        let name = "macOS"
        #endif
        let patch = version.patchVersion > 0 ? ".\(version.patchVersion)" : ""
        return "\(name) \(version.majorVersion).\(version.minorVersion)\(patch)"
    }

    /// The model identifier, such as "iPhone17,1" or "iPad14,5".
    static var device: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated + " (Simulator)"
        }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { buffer in
            String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}

/// A request that failed, as `app_error` reports it: never the path's ids, a query or a body.
struct NextAPIFailure: Equatable, Sendable {
    enum Kind: String, Sendable {
        /// The server answered with an error status.
        case service
        /// No answer: offline, timed out, TLS.
        case transport
        /// An answer this build cannot read.
        case decode
        /// The sign-in token could not be fetched.
        case token
    }

    var kind: Kind
    var method: String
    var route: String
    var status: Int?
    var code: String?

    init(kind: Kind, method: String, path: String, status: Int? = nil, code: String? = nil) {
        self.kind = kind
        self.method = method
        self.route = Self.route(path)
        self.status = status
        self.code = code.map { String($0.prefix(40)) }
    }

    /// `/v1/items/itm_123/opened?x=1` becomes `/v1/items/:id/opened`: a segment stays only when it
    /// is a plain lowercase word (a route's own name) or a version (`v1`), so ids never leave.
    static func route(_ path: String) -> String {
        let bare = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        let segments = bare.split(separator: "/", omittingEmptySubsequences: false).map { segment -> String in
            if segment.isEmpty { return "" }
            let scalars = segment.unicodeScalars
            let word = scalars.allSatisfy { ("a"..."z").contains($0) || $0 == "_" || $0 == "-" }
            let version = scalars.first == "v" && scalars.count > 1 && scalars.dropFirst().allSatisfy { ("0"..."9").contains($0) }
            return (word && segment.count <= 24 && segment.first != "-") || version ? String(segment) : ":id"
        }
        return String(segments.joined(separator: "/").prefix(70))
    }

    var key: String { "\(kind.rawValue) \(method) \(route) \(status.map(String.init) ?? "-")" }

    var event: NextActivityEvent {
        var props: [String: NextActivityValue] = ["kind": .string(kind.rawValue), "route": .string("\(method) \(route)")]
        if let status { props["status"] = .number(Double(status)) }
        if let code { props["code"] = .string(code) }
        return NextActivityEvent(.appError, props: props)
    }
}

/// The same failure is reported once per ten minutes, so a screen retrying offline sends one event.
struct NextFailureThrottle: Sendable {
    static let window: TimeInterval = 10 * 60
    private var lastSent: [String: Date] = [:]

    mutating func allows(_ failure: NextAPIFailure, at date: Date = Date()) -> Bool {
        if let last = lastSent[failure.key], date.timeIntervalSince(last) < Self.window { return false }
        lastSent = lastSent.filter { date.timeIntervalSince($0.value) < Self.window }
        lastSent[failure.key] = date
        return true
    }
}

// MARK: - The recorder

/// Keeps usage events in memory and in a file, and sends them in batches of up to 100. A batch is
/// removed once the server takes it (2xx). On no connection, 401, 429 or 5xx it is kept for the
/// next send; on any other 4xx it can never be taken, so it is dropped (and logged). At most 2,000
/// events are kept; past that the oldest go first.
///
/// `item_shown` is recorded once per item per surface per local day; the day's ledger is kept in
/// the same file, so a relaunch does not count a card again.
actor NextActivityRecorder {
    typealias Sender = @Sendable ([NextActivityEvent]) async throws -> Void

    enum Disposition: Equatable, Sendable { case keep, drop }

    static let capacity = 2000
    static let batchSize = 100

    private struct Stored: Codable {
        var events: [NextActivityEvent]
        var shownDay: String?
        var shown: [String]
    }

    private var events: [NextActivityEvent]
    private var shownDay: String?
    private var shown: Set<String>
    private let fileURL: URL?
    private let send: Sender
    private let calendar: Calendar
    private var isSending = false

    init(fileURL: URL?, calendar: Calendar = .current, send: @escaping Sender) {
        self.fileURL = fileURL
        self.send = send
        self.calendar = calendar
        let stored = fileURL.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        events = stored?.events ?? []
        shownDay = stored?.shownDay
        shown = Set(stored?.shown ?? [])
    }

    /// The file for a signed-in user, in Application Support.
    static func fileURL(userID: String) -> URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let directory = support.appendingPathComponent("NextActivity", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safe = userID.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        return directory.appendingPathComponent("\(safe).json")
    }

    var pending: [NextActivityEvent] { events }

    func record(_ event: NextActivityEvent) {
        events.append(event)
        if events.count > Self.capacity { events.removeFirst(events.count - Self.capacity) }
        save()
    }

    /// Records `item_shown` unless the item was already shown on that surface today. Returns
    /// whether it was recorded.
    @discardableResult
    func recordShown(itemID: String, origin: NextOpenContext, at date: Date = Date()) -> Bool {
        guard let surface = origin.surface else { return false }
        let day = Self.dayKey(date, calendar: calendar)
        if day != shownDay {
            shownDay = day
            shown = []
        }
        guard shown.insert("\(surface)|\(itemID)").inserted else { return false }
        record(NextActivityEvent(.itemShown, at: date, itemID: itemID, surface: surface, props: origin.shownProps))
        return true
    }

    /// Sends everything waiting, a batch at a time, until it is all sent or a batch has to wait.
    /// Returns the number of events the server took.
    @discardableResult
    func flush() async -> Int {
        guard !isSending else { return 0 }
        isSending = true
        defer { isSending = false }
        var sent = 0
        while !events.isEmpty {
            let batch = Array(events.prefix(Self.batchSize))
            let ids = Set(batch.map(\.id))
            do {
                try await send(batch)
                sent += batch.count
            } catch {
                if Self.disposition(of: error) == .keep { return sent }
                NextAPIClient.log("activity batch of \(batch.count) dropped: \(String(reflecting: error))")
            }
            // Events recorded while the batch was on its way stay.
            events.removeAll { ids.contains($0.id) }
            save()
        }
        return sent
    }

    static func disposition(of error: Error) -> Disposition {
        guard case let NextAPIError.service(status, _, _, _) = error else { return .keep }
        if status == 401 || status == 408 || status == 429 || status >= 500 { return .keep }
        return (400..<500).contains(status) ? .drop : .keep
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func save() {
        guard let fileURL else { return }
        let stored = Stored(events: events, shownDay: shownDay, shown: shown.sorted())
        if let data = try? JSONEncoder().encode(stored) { try? data.write(to: fileURL, options: .atomic) }
    }

    /// Forgets everything (sign-out).
    func removeAll() {
        events = []
        shown = []
        shownDay = nil
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }
}

extension NextAPIClient {
    /// `POST /v1/activity` with 1 to 100 events; answers `{accepted, ignored}`.
    func sendActivity(_ events: [NextActivityEvent]) async throws {
        struct Batch: Encodable, Sendable { var events: [NextActivityEvent] }
        try await change("POST", "/v1/activity", body: Batch(events: events))
    }
}
