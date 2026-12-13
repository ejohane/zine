import SwiftUI
import UserNotifications

/// Settings > Status: whether Zine's service is healthy for you (`GET /v1/status`), its open and
/// recent alerts, the scheduler, jobs, the Home edition, push devices with a test notification,
/// and what MetricKit reported on this device in the last 30 days. A tapped alert notification
/// (`zine://status`) opens it.
struct NextStatusView: View {
    let client: NextAPIClient

    @State private var status: NextStatus?
    @State private var failure: String?
    @State private var isLoading = false
    @State private var diagnostics = NextDiagnosticsSummary()
    @State private var testMessage: String?
    @State private var isSendingTest = false
    @State private var push = ZinePush.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let status {
                    health(status)
                    if !status.openAlerts.isEmpty { alerts("Open alerts", status.openAlerts) }
                    if !status.resolvedAlerts.isEmpty { alerts("Resolved in the last 7 days", status.resolvedAlerts) }
                    service(status)
                    notifications(status)
                } else if let failure {
                    StatusCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Couldn’t load status")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .foregroundStyle(ZineTheme.primaryText)
                            Text(failure)
                                .font(.system(.subheadline, design: .rounded))
                                .foregroundStyle(ZineTheme.secondaryText)
                            Button("Try again") { Task { await load() } }
                                .buttonStyle(.zineHaptic)
                                .foregroundStyle(ZineTheme.brandAccent)
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
                device
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
        .background(ZineTheme.canvas)
        .navigationTitle("Status")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .nextScreen("status")
        .accessibilityIdentifier("next-status")
    }

    private func load() async {
        diagnostics = ZineDiagnostics.summary()
        await push.refreshAuthorization()
        isLoading = true
        defer { isLoading = false }
        do {
            status = try await client.status()
            failure = nil
        } catch is CancellationError {
        } catch {
            failure = NextAPIClient.describe(error)
        }
    }

    // MARK: Sections

    private func health(_ status: NextStatus) -> some View {
        StatusCard {
            HStack(spacing: 14) {
                Image(systemName: status.healthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 30, weight: .semibold))
                    // Semantic status feedback (DESIGN_SYSTEM.md): green healthy, orange not.
                    .foregroundStyle(status.healthy ? Color.green : Color.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.healthy ? "All good" : "Something needs attention")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .foregroundStyle(ZineTheme.primaryText)
                    Text("Checked \(NextStatusText.relative(status.observedAt))")
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(ZineTheme.secondaryText)
                }
                Spacer()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("next-status-health")
    }

    private func alerts(_ title: String, _ alerts: [NextStatus.Alert]) -> some View {
        StatusSection(title) {
            ForEach(alerts) { alert in
                StatusRow(
                    alert.title,
                    detail: alert.isOpen
                        ? "Since \(NextStatusText.relative(alert.firstSeenAt))"
                        : "Resolved \(NextStatusText.relative(alert.resolvedAt ?? alert.lastSeenAt))",
                    symbol: alert.isOpen ? "exclamationmark.circle.fill" : "checkmark.circle",
                    symbolColor: alert.isOpen ? .orange : ZineTheme.secondaryText)
            }
        }
    }

    private func service(_ status: NextStatus) -> some View {
        StatusSection("Service") {
            StatusRow(
                "Last scheduled run",
                detail: status.cron.lastSucceededAt.map { "Succeeded \(NextStatusText.relative($0))" } ?? "None yet",
                value: status.cron.lastFailedAt.map { _ in status.cron.errorCategory ?? "" })
            StatusRow("Failed jobs", value: "\(status.jobs.failed)")
            StatusRow(
                "Waiting jobs",
                detail: status.jobs.oldestReadyAgeSeconds.map { "Oldest waiting \(NextStatusText.age($0))" },
                value: "\(status.jobs.ready)")
            StatusRow(
                "Subscriptions",
                detail: status.subscriptions.stale > 0 ? "\(status.subscriptions.stale) behind" : nil,
                value: "\(status.subscriptions.active)")
            StatusRow(
                "Home edition",
                detail: status.homeEdition.generatedAt.map { "Made \(NextStatusText.relative($0))" } ?? "None yet")
            if let release = status.releaseSha {
                StatusRow("Release", value: String(release.prefix(7)))
            }
        }
    }

    private func notifications(_ status: NextStatus) -> some View {
        StatusSection("Notifications") {
            StatusRow(
                "Push devices",
                detail: status.push.configured ? nil : "The server has no push key yet",
                value: "\(status.push.devices)")
            StatusRow("This device", detail: NextStatusText.permission(push.authorization, registered: push.isRegistered))
            Button {
                Task { await sendTest() }
            } label: {
                HStack {
                    Text(isSendingTest ? "Sending…" : "Send test notification")
                        .font(.system(.headline, design: .rounded, weight: .semibold))
                    Spacer()
                    Image(systemName: "bell.badge")
                }
                .foregroundStyle(ZineTheme.brandAccent)
                .padding(.vertical, 12)
            }
            .buttonStyle(.zineHaptic)
            .disabled(isSendingTest)
            .accessibilityIdentifier("next-status-test-push")
            if let testMessage {
                Text(testMessage)
                    .font(.system(.footnote, design: .rounded))
                    .foregroundStyle(ZineTheme.secondaryText)
                    .padding(.bottom, 8)
            }
        }
    }

    private func sendTest() async {
        isSendingTest = true
        defer { isSendingTest = false }
        do {
            try await client.sendTestNotification()
            testMessage = "Sent. It should arrive on every registered device in a few seconds."
        } catch let NextAPIError.service(status, code, _, _) where status == 503 || code == "push_not_configured" {
            testMessage = "The server has no APNs key yet, so it can’t send notifications."
        } catch {
            testMessage = NextAPIClient.describe(error)
        }
    }

    /// MetricKit's last 30 days on this device.
    private var device: some View {
        StatusSection("This device, last 30 days") {
            let crashes = diagnostics.count(of: .crash)
            let hangs = diagnostics.count(of: .hang)
            StatusRow("Crashes", value: "\(crashes)")
            StatusRow("Hangs", value: "\(hangs)")
            StatusRow("CPU and disk exceptions", value: "\(diagnostics.count(of: .cpu) + diagnostics.count(of: .disk))")
            if let metrics = diagnostics.metrics.first {
                StatusRow(
                    "Launch time",
                    detail: "Build \(metrics.build), \(metrics.date.formatted(date: .abbreviated, time: .omitted))",
                    value: metrics.launchMilliseconds.map { String(format: "%.0f ms", $0) } ?? "–")
                StatusRow("Hang time", value: metrics.hangMilliseconds.map { String(format: "%.0f ms", $0) } ?? "–")
            }
            if diagnostics.diagnostics.isEmpty {
                Text(diagnostics.metrics.isEmpty
                     ? "Nothing reported yet. iOS delivers these reports about once a day."
                     : "No crashes or hangs reported.")
                    .font(.system(.footnote, design: .rounded))
                    .foregroundStyle(ZineTheme.secondaryText)
                    .padding(.vertical, 10)
            } else {
                ForEach(diagnostics.diagnostics.prefix(20)) { report in
                    StatusRow(
                        report.title,
                        detail: [report.detail, "build \(report.build)"].compactMap { $0 }.joined(separator: " · "),
                        value: report.date.formatted(date: .abbreviated, time: .shortened))
                }
            }
        }
    }
}

// MARK: - Parts

enum NextStatusText {
    static func date(_ iso: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: iso) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: iso)
    }

    static func relative(_ iso: String, now: Date = Date()) -> String {
        guard let date = date(iso) else { return iso }
        return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
    }

    static func age(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = [.day, .hour, .minute, .second]
        return formatter.string(from: seconds) ?? "\(Int(seconds)) s"
    }

    static func permission(_ status: UNAuthorizationStatus, registered: Bool) -> String {
        switch status {
        case .authorized, .provisional, .ephemeral: registered ? "Alerts on, registered" : "Alerts on, registering…"
        case .denied: "Alerts off in iOS Settings"
        default: "Alerts not turned on (Settings > Alerts)"
        }
    }
}

struct StatusCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ZineTheme.surface, in: .rect(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20).stroke(ZineTheme.border.opacity(0.7), lineWidth: 1)
            }
    }
}

struct StatusSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(.caption2, design: .rounded, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(ZineTheme.tertiaryText)
                .padding(.leading, 3)
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ZineTheme.surface, in: .rect(cornerRadius: 18))
        }
    }
}

struct StatusRow: View {
    let title: String
    var detail: String?
    var value: String?
    var symbol: String?
    var symbolColor: Color = ZineTheme.secondaryText

    init(_ title: String, detail: String? = nil, value: String? = nil, symbol: String? = nil, symbolColor: Color = ZineTheme.secondaryText) {
        self.title = title
        self.detail = detail
        self.value = value
        self.symbol = symbol
        self.symbolColor = symbolColor
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(symbolColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.body, design: .rounded, weight: .medium))
                    .foregroundStyle(ZineTheme.primaryText)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(.footnote, design: .rounded))
                        .foregroundStyle(ZineTheme.secondaryText)
                }
            }
            Spacer(minLength: 8)
            if let value, !value.isEmpty {
                Text(value)
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(ZineTheme.primaryText)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}
