import MetricKit
import Observation
import UIKit
import UserNotifications

/// The app delegate SwiftUI keeps beside `ZineNativeApp`: the APNs device token, tapped
/// notifications and MetricKit.
final class ZineAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        NextActivityVisibility.screenBounds = UIScreen.main.bounds
        guard !ZineAppDelegate.isFixture else { return true }
        UNUserNotificationCenter.current().delegate = self
        ZineDiagnostics.shared.start()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        MainActor.assumeIsolated { ZinePush.shared.received(token: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        MainActor.assumeIsolated { ZinePush.shared.failed(error) }
    }

    /// An alert that arrives while Zine is open still shows as a banner.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// A tapped notification opens its `link` (`zine://status`, or `zine://home` for an edition).
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let link = response.notification.request.content.userInfo["link"] as? String
        let url = link.flatMap(URL.init(string:)) ?? NextPush.statusURL
        await MainActor.run {
            ZineDeepLinks.shared.pending = url
            ZineDeepLinks.shared.pushOpened = url.host() ?? "unknown"
        }
    }

    /// Screenshot and fixture launches record nothing and ask for nothing.
    static var isFixture: Bool {
#if DEBUG
        ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-screenshot") }
            || ScreenshotAppShellView.isActive || NextLibraryFixtureServer.isActive
#else
        false
#endif
    }
}

/// After a reader's first follow, Home offers to send tomorrow's edition as a notification
/// (docs/starter-edition.md), the one moment there is something concrete to promise. Asked once;
/// Settings keeps the switch afterwards.
@MainActor
@Observable
final class ZineEditionReminder {
    static let shared = ZineEditionReminder()
    private static let askedKey = "zine.editionReminder.asked"

    /// Sources followed since launch that the offer would name; 0 means nothing to offer.
    private(set) var followedSources = 0

    var wasAsked: Bool { UserDefaults.standard.bool(forKey: Self.askedKey) }

    func followed(_ count: Int) {
        guard count > 0, !wasAsked, !ZineAppDelegate.isFixture else { return }
        followedSources += count
    }

    func markAsked() {
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        followedSources = 0
    }
}

/// A link from outside the views (a tapped notification), picked up by `AppRootView`.
@MainActor
@Observable
final class ZineDeepLinks {
    static let shared = ZineDeepLinks()
    var pending: URL?
    /// What a tapped notification opened (its link's host), until recorded as `push_opened`.
    var pushOpened: String?
}

// MARK: - Admin

/// Whether the signed-in account is an admin (`GET /v1/me`), read once after sign-in and kept
/// for the session. Settings > Insights, push alerts and the Status screen are for admins only;
/// a failed read counts as not admin until the next sign-in or launch.
@MainActor
@Observable
final class ZineAdmin {
    static let shared = ZineAdmin()

    private(set) var isAdmin = false
    @ObservationIgnored private var userID: String?

    func load(client: NextAPIClient, userID: String) async {
        guard !ZineAppDelegate.isFixture, self.userID != userID else { return }
        self.userID = userID
        isAdmin = false
        let admin = await client.isAdmin()
        if self.userID == userID { isAdmin = admin }
    }

    func signOut() {
        userID = nil
        isAdmin = false
    }
}

// MARK: - Push

/// Push notifications: service alerts for admins (`ZineAdmin`), and a new reader's morning
/// edition. Permission is asked from Settings or Home's offer after a first follow, never at launch.
/// Once allowed, each signed-in launch registers the APNs token with `POST /v1/devices`; signing
/// out deletes it there (`DELETE /v1/devices/{id}`).
@MainActor
@Observable
final class ZinePush {
    static let shared = ZinePush()

    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    private(set) var isRegistered = false
    private(set) var lastError: String?

    @ObservationIgnored private var client: NextAPIClient?
    @ObservationIgnored private var userID: String?

    private func deviceKey(_ userID: String) -> String { "zine.push.device.\(userID)" }

    /// The signed-in app: re-registers when notifications are allowed.
    func activate(client: NextAPIClient, userID: String) async {
        guard !ZineAppDelegate.isFixture else { return }
        self.client = client
        self.userID = userID
        await refreshAuthorization()
        if authorization == .authorized || authorization == .provisional {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func refreshAuthorization() async {
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if let userID { isRegistered = UserDefaults.standard.string(forKey: deviceKey(userID)) != nil }
    }

    /// From the Settings row: asks once; after a "Don't Allow" only iOS Settings can change it.
    func requestPermission() async {
        lastError = nil
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorization()
            if granted { UIApplication.shared.registerForRemoteNotifications() }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func received(token: Data) {
        guard let client, let userID else { return }
        let hex = NextPush.hex(token)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        Task {
            do {
                let device = try await client.registerDevice(
                    token: hex, environment: NextPush.environment, appVersion: "\(version) (\(build))",
                    timeZone: TimeZone.current.identifier)
                UserDefaults.standard.set(device.id, forKey: deviceKey(userID))
                isRegistered = true
                lastError = nil
            } catch {
                lastError = NextAPIClient.describe(error)
            }
        }
    }

    func failed(_ error: Error) {
        lastError = error.localizedDescription
    }

    /// Before signing out, while the token still works: this device gets no more alerts.
    func signOut() async {
        defer {
            client = nil
            userID = nil
            isRegistered = false
        }
        guard let client, let userID, let id = UserDefaults.standard.string(forKey: deviceKey(userID)) else { return }
        try? await client.removeDevice(id: id)
        UserDefaults.standard.removeObject(forKey: deviceKey(userID))
    }
}

// MARK: - MetricKit

/// Keeps a 30-day summary of MetricKit's diagnostics and metrics on the device
/// (`NextDiagnosticsSummary`), shown on the Status screen. Nothing is uploaded.
final class ZineDiagnostics: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = ZineDiagnostics()
    private let lock = NSLock()
    private var started = false

    func start() {
        let first = lock.withLock { () -> Bool in
            defer { started = true }
            return !started
        }
        guard first else { return }
        MXMetricManager.shared.add(self)
    }

    static func summary() -> NextDiagnosticsSummary {
        NextDiagnosticsSummary.load(from: NextDiagnosticsSummary.fileURL)
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        let metrics = payloads.map { payload in
            NextDiagnosticsSummary.Metrics(
                date: payload.timeStampEnd,
                build: payload.metaData?.applicationBuildVersion ?? payload.latestApplicationVersion,
                launchMilliseconds: payload.applicationLaunchMetrics.flatMap {
                    Self.average($0.histogrammedTimeToFirstDraw)
                },
                hangMilliseconds: payload.applicationResponsivenessMetrics.flatMap {
                    Self.total($0.histogrammedApplicationHangTime)
                })
        }
        update { $0.add(metrics: metrics) }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var found: [NextDiagnosticsSummary.Diagnostic] = []
        for payload in payloads {
            let date = payload.timeStampEnd
            func add(_ kind: NextDiagnosticsSummary.Diagnostic.Kind, _ meta: MXMetaData, _ detail: String?) {
                found.append(.init(kind: kind, date: date, build: meta.applicationBuildVersion, detail: detail))
            }
            for crash in payload.crashDiagnostics ?? [] {
                let parts = [
                    crash.exceptionType.map { "exception \($0)" }, crash.signal.map { "signal \($0)" },
                    crash.terminationReason,
                ].compactMap { $0 }
                add(.crash, crash.metaData, parts.isEmpty ? nil : parts.joined(separator: ", "))
            }
            for hang in payload.hangDiagnostics ?? [] {
                add(.hang, hang.metaData, Self.duration(hang.hangDuration))
            }
            for cpu in payload.cpuExceptionDiagnostics ?? [] {
                add(.cpu, cpu.metaData, "\(Self.duration(cpu.totalCPUTime)) of CPU")
            }
            for disk in payload.diskWriteExceptionDiagnostics ?? [] {
                let megabytes = disk.totalWritesCaused.converted(to: .megabytes).value
                add(.disk, disk.metaData, String(format: "%.0f MB written", megabytes))
            }
            for launch in payload.appLaunchDiagnostics ?? [] {
                add(.launch, launch.metaData, Self.duration(launch.launchDuration))
            }
        }
        update { $0.add(diagnostics: found) }
    }

    private func update(_ change: (inout NextDiagnosticsSummary) -> Void) {
        lock.withLock {
            var summary = Self.summary()
            change(&summary)
            summary.save(to: NextDiagnosticsSummary.fileURL)
        }
    }

    private static func duration(_ value: Measurement<UnitDuration>) -> String {
        let seconds = value.converted(to: .seconds).value
        return seconds >= 1 ? String(format: "%.1f s", seconds) : String(format: "%.0f ms", seconds * 1000)
    }

    /// The histogram's mean, in milliseconds, from each bucket's midpoint.
    private static func average(_ histogram: MXHistogram<UnitDuration>) -> Double? {
        let (sum, count) = midpoints(histogram)
        return count > 0 ? sum / Double(count) : nil
    }

    /// The histogram's total, in milliseconds, from each bucket's midpoint.
    private static func total(_ histogram: MXHistogram<UnitDuration>) -> Double? {
        let (sum, count) = midpoints(histogram)
        return count > 0 ? sum : nil
    }

    private static func midpoints(_ histogram: MXHistogram<UnitDuration>) -> (sum: Double, count: Int) {
        var sum = 0.0, count = 0
        for case let bucket as MXHistogramBucket<UnitDuration> in histogram.bucketEnumerator {
            let start = bucket.bucketStart.converted(to: .milliseconds).value
            let end = bucket.bucketEnd.converted(to: .milliseconds).value
            sum += (start + end) / 2 * Double(bucket.bucketCount)
            count += bucket.bucketCount
        }
        return (sum, count)
    }
}
