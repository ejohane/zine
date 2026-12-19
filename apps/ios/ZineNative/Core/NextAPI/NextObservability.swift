import Foundation

// The owner's service status (`GET /v1/status`), usage stats (`GET /v1/stats`), push devices
// (`/v1/devices`) and the app's own MetricKit summary. apps/api/docs/observability.md and
// apps/api/docs/activity.md describe the server side.

// MARK: - Admin

/// `GET /v1/me`. Only admins (`ADMIN_OWNERS` on the API, apps/api/docs/admin.md) see Settings >
/// Insights, push alerts and the Status screen; `/v1/stats` and `/v1/status` answer 404 to
/// everyone else. A missing or malformed `admin` field reads as not admin.
struct NextMe: Decodable, Equatable, Sendable {
    var id: String
    var admin: Bool

    init(id: String, admin: Bool) {
        self.id = id
        self.admin = admin
    }

    private enum CodingKeys: String, CodingKey { case id, admin }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        admin = (try? container.decodeIfPresent(Bool.self, forKey: .admin)) ?? false
    }
}

extension NextAPIClient {
    func me() async throws -> NextMe {
        try await get("/v1/me")
    }

    /// Whether this account is an admin; any failure means not.
    func isAdmin() async -> Bool {
        (try? await me())?.admin ?? false
    }
}

// MARK: - Status

struct NextStatus: Decodable, Equatable, Sendable {
    struct Alert: Decodable, Equatable, Identifiable, Sendable {
        var code: String
        var status: String
        var firstSeenAt: String
        var lastSeenAt: String
        var resolvedAt: String?
        var occurrences: Int?

        var id: String { code }
        var isOpen: Bool { status == "open" }
        var title: String { NextStatus.title(forAlert: code) }
    }

    struct Cron: Decodable, Equatable, Sendable {
        var lastStartedAt: String?
        var lastSucceededAt: String?
        var lastFailedAt: String?
        var errorCategory: String?
        var ageSeconds: Double?
    }

    struct Jobs: Decodable, Equatable, Sendable {
        var failed: Int
        var ready: Int
        var oldestReadyAgeSeconds: Double?
    }

    struct Subscriptions: Decodable, Equatable, Sendable {
        var active: Int
        var stale: Int
        var errors: Int
        var oldestSuccessAt: String?
    }

    struct HomeEdition: Decodable, Equatable, Sendable {
        var generatedAt: String?
    }

    struct Push: Decodable, Equatable, Sendable {
        var devices: Int
        var configured: Bool
    }

    var observedAt: String
    var healthy: Bool
    var alerts: [Alert]
    var cron: Cron
    var jobs: Jobs
    var subscriptions: Subscriptions
    var homeEdition: HomeEdition
    var push: Push
    var releaseSha: String?

    var openAlerts: [Alert] { alerts.filter(\.isOpen) }
    var resolvedAlerts: [Alert] { alerts.filter { !$0.isOpen } }

    /// An alert's code in plain words.
    static func title(forAlert code: String) -> String {
        switch code {
        case "queue_stalled": "Background work is stuck"
        case "jobs_failed": "Background jobs failed"
        case "subscriptions_stale": "Subscriptions are behind"
        case "cron_stale": "Scheduled work stopped"
        case "cron_failed": "Scheduled run failed"
        case "home_edition_stale": "No new Home edition"
        case "cloudflare_monitor": "Cloudflare alert"
        default: code.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

// MARK: - Stats

struct NextStats: Decodable, Equatable, Sendable {
    struct Period: Decodable, Equatable, Sendable {
        var from: String
        var to: String
        var days: Int
    }

    struct Activity: Decodable, Equatable, Sendable {
        var daysActive: Int
        var sessions: Int
        var shown: Int
        var opened: Int
        var openedItems: Int
        var finished: Int
        var saved: Int
        var searches: Int
    }

    struct Backlog: Decodable, Equatable, Sendable {
        var open: Int
        var saved: Int
        var finished: Int
        var archived: Int
        var change: Int
    }

    struct Inbox: Decodable, Equatable, Sendable {
        var arrived: Int
        var saved: Int
        var dismissed: Int
        var waiting: Int
        var medianHoursToTriage: Double?
    }

    struct SectionOpens: Decodable, Equatable, Identifiable, Sendable {
        var surface: String?
        var section: String?
        var opened: Int
        var id: String { "\(surface ?? "")|\(section ?? "")" }
    }

    struct Home: Decodable, Equatable, Sendable {
        var editionsPublished: Int
        var opensBySection: [SectionOpens]
    }

    struct TypeCount: Decodable, Equatable, Identifiable, Sendable {
        var type: String
        var opened: Int
        var finished: Int
        var id: String { type }
    }

    struct Creator: Decodable, Equatable, Identifiable, Sendable {
        var name: String
        var opened: Int
        var finished: Int
        var dismissed: Int
        var shown: Int
        var id: String { name }
    }

    struct Day: Decodable, Equatable, Identifiable, Sendable {
        var date: String
        var opened: Int
        var finished: Int
        var saved: Int
        var id: String { date }
    }

    var period: Period
    var activity: Activity
    var backlog: Backlog
    var inbox: Inbox
    var home: Home
    var byType: [TypeCount]
    var creators: [Creator]
    var daily: [Day]

    /// Every day of the period, oldest first, with zeros for days with nothing recorded (the API
    /// only returns days that have rows).
    func filledDays(calendar: Calendar = NextStats.utc) -> [Day] {
        let byDate = Dictionary(daily.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        guard let start = Self.dayFormatter.date(from: String(period.from.prefix(10))) else { return daily }
        return (0..<max(period.days, 0)).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let key = Self.dayFormatter.string(from: date)
            return byDate[key] ?? Day(date: key, opened: 0, finished: 0, saved: 0)
        }
    }

    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = utc
        formatter.timeZone = utc.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// A content type as the API names it, in words.
    static func typeTitle(_ type: String) -> String {
        switch type {
        case "article": "Articles"
        case "video": "Videos"
        case "podcast", "podcast_episode": "Podcasts"
        case "post", "thread": "Posts"
        case "book": "Books"
        default: type.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

// MARK: - Push devices

struct NextDevice: Decodable, Equatable, Sendable {
    var id: String
    var environment: String?
}

enum NextPush {
    /// A device token as `POST /v1/devices` takes it: lowercase hex.
    static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }

    /// `sandbox` for builds signed for development (Debug), `production` for TestFlight and the
    /// App Store.
    static var environment: String {
#if DEBUG
        "sandbox"
#else
        "production"
#endif
    }

    /// The link a tapped notification carries; `zine://status` opens the Status screen.
    static let statusURL = URL(string: "zine://status")!

    static func isStatusLink(_ url: URL) -> Bool {
        url.scheme == "zine" && url.host == "status"
    }
}

extension NextAPIClient {
    /// `GET /v1/status`: open and recent alerts, the scheduler, jobs, subscriptions, the Home
    /// edition's age and push devices.
    func status() async throws -> NextStatus {
        try await get("/v1/status")
    }

    /// `GET /v1/stats?days=`: the usage history summed over 1 to 365 days.
    func stats(days: Int) async throws -> NextStats {
        try await get("/v1/stats", query: [URLQueryItem(name: "days", value: String(min(max(days, 1), 365)))])
    }

    /// `POST /v1/devices`: registers (or moves) this device's APNs token.
    func registerDevice(
        token: String, environment: String, appVersion: String?, timeZone: String? = nil
    ) async throws -> NextDevice {
        struct Body: Encodable, Sendable {
            var token: String; var environment: String; var appVersion: String?; var timeZone: String?
        }
        return try await send("POST", "/v1/devices", body: Body(
            token: token, environment: environment, appVersion: appVersion.map { String($0.prefix(40)) },
            timeZone: timeZone))
    }

    /// `DELETE /v1/devices/{id}`: no more notifications to this device.
    func removeDevice(id: String) async throws {
        try await change("DELETE", "/v1/devices/" + Self.pathSegment(id))
    }

    /// `POST /v1/devices/test`: a test notification to every device. 503 `push_not_configured`
    /// when the server has no APNs key.
    func sendTestNotification() async throws {
        try await change("POST", "/v1/devices/test")
    }
}

// MARK: - MetricKit summary

/// The last 30 days of what MetricKit reported on this device: crashes, hangs, CPU and disk
/// exceptions (`MXDiagnosticPayload`), and launch and hang times (`MXMetricPayload`). Kept on the
/// device and shown on the Status screen; each diagnostic is also sent once as `app_diagnostic`
/// (`NextDiagnosticsUpload`), so an admin sees a friend's crashes.
struct NextDiagnosticsSummary: Codable, Equatable, Sendable {
    struct Diagnostic: Codable, Equatable, Identifiable, Sendable {
        enum Kind: String, Codable, Sendable {
            case crash, hang, cpu, disk, launch
        }

        var id: UUID = UUID()
        var kind: Kind
        var date: Date
        var build: String
        var detail: String?

        var title: String {
            switch kind {
            case .crash: "Crash"
            case .hang: "Hang"
            case .cpu: "CPU exception"
            case .disk: "Disk writes exception"
            case .launch: "Slow launch"
            }
        }
    }

    struct Metrics: Codable, Equatable, Identifiable, Sendable {
        var id: UUID = UUID()
        var date: Date
        var build: String
        /// Average time to first draw, in milliseconds.
        var launchMilliseconds: Double?
        /// Total hang time over the period, in milliseconds.
        var hangMilliseconds: Double?
    }

    static let keptDays = 30
    static let maxDiagnostics = 200

    var diagnostics: [Diagnostic] = []
    var metrics: [Metrics] = []

    /// Adds what a payload reported and drops anything older than 30 days.
    mutating func add(diagnostics new: [Diagnostic] = [], metrics newMetrics: [Metrics] = [], now: Date = Date()) {
        diagnostics = (diagnostics + new).sorted { $0.date > $1.date }
        metrics = (metrics + newMetrics).sorted { $0.date > $1.date }
        prune(now: now)
    }

    mutating func prune(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Double(Self.keptDays) * 86_400)
        diagnostics = Array(diagnostics.filter { $0.date >= cutoff }.prefix(Self.maxDiagnostics))
        metrics = metrics.filter { $0.date >= cutoff }
    }

    func count(of kind: Diagnostic.Kind) -> Int { diagnostics.filter { $0.kind == kind }.count }

    static func load(from url: URL?) -> NextDiagnosticsSummary {
        guard let url, let data = try? Data(contentsOf: url),
              var summary = try? decoder.decode(NextDiagnosticsSummary.self, from: data) else { return .init() }
        summary.prune()
        return summary
    }

    func save(to url: URL?) {
        guard let url, let data = try? Self.encoder.encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static var fileURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appendingPathComponent("NextDiagnostics.json")
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

// MARK: - Sending diagnostics

/// Each MetricKit diagnostic goes once as an `app_diagnostic` event, with an id made from the
/// diagnostic's own, so sending it again (a lost answer, a reinstall) still counts it once.
enum NextDiagnosticsUpload {
    static let sentKey = "next.diagnostics.sent"

    /// The diagnostics not sent yet, oldest first.
    static func pending(_ summary: NextDiagnosticsSummary, sent: Set<String>) -> [NextDiagnosticsSummary.Diagnostic] {
        summary.diagnostics.filter { !sent.contains($0.id.uuidString) }.sorted { $0.date < $1.date }
    }

    static func event(_ diagnostic: NextDiagnosticsSummary.Diagnostic) -> NextActivityEvent {
        var props: [String: NextActivityValue] = ["kind": .string(diagnostic.kind.rawValue), "build": .string(diagnostic.build)]
        if let detail = diagnostic.detail { props["detail"] = .string(detail) }
        return NextActivityEvent(.appDiagnostic, at: diagnostic.date, props: props, id: "diag_" + diagnostic.id.uuidString)
    }

    /// Hands what is waiting to `record` and remembers it as sent. The ids kept are those still in
    /// the summary, so the list never grows past its 200 diagnostics.
    static func send(
        summary: NextDiagnosticsSummary, defaults: UserDefaults = .standard, record: (NextActivityEvent) -> Void
    ) {
        let sent = Set(defaults.stringArray(forKey: sentKey) ?? [])
        let waiting = pending(summary, sent: sent)
        guard !waiting.isEmpty else { return }
        waiting.forEach { record(event($0)) }
        let current = Set(summary.diagnostics.map(\.id.uuidString))
        defaults.set(Array(sent.union(waiting.map(\.id.uuidString)).intersection(current)), forKey: sentKey)
    }
}
