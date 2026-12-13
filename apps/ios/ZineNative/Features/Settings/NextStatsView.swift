import Charts
import SwiftUI

/// Settings > Your stats: the usage history summed over 7, 30 or 90 days (`GET /v1/stats`).
struct NextStatsView: View {
    let client: NextAPIClient

    enum Period: Int, CaseIterable, Identifiable {
        case week = 7, month = 30, quarter = 90
        var id: Int { rawValue }
        var title: String { "\(rawValue) days" }
    }

    @State private var period = Period.week
    @State private var stats: [Period: NextStats] = [:]
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Picker("Period", selection: $period) {
                    ForEach(Period.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .strongHaptic(on: period)
                .accessibilityIdentifier("next-stats-period")

                if let stats = stats[period] {
                    content(stats)
                } else if let failure {
                    StatusCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Couldn’t load your stats")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .foregroundStyle(ZineTheme.primaryText)
                            Text(failure)
                                .font(.system(.subheadline, design: .rounded))
                                .foregroundStyle(ZineTheme.secondaryText)
                            Button("Try again") { Task { await load(period, force: true) } }
                                .buttonStyle(.zineHaptic)
                                .foregroundStyle(ZineTheme.brandAccent)
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
        .background(ZineTheme.canvas)
        .navigationTitle("Your stats")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load(period, force: true) }
        .task(id: period) { await load(period) }
        .nextScreen("stats")
        .accessibilityIdentifier("next-stats")
    }

    private func load(_ period: Period, force: Bool = false) async {
        if stats[period] != nil, !force { return }
        do {
            stats[period] = try await client.stats(days: period.rawValue)
            failure = nil
        } catch is CancellationError {
        } catch {
            failure = NextAPIClient.describe(error)
        }
    }

    @ViewBuilder private func content(_ stats: NextStats) -> some View {
        let activity = stats.activity
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            tile("Days active", "\(activity.daysActive)", of: "of \(stats.period.days)")
            tile("Opens", "\(activity.opened)", of: activity.openedItems == activity.opened ? nil : "\(activity.openedItems) items")
            tile("Finishes", "\(activity.finished)")
            tile("Saves", "\(activity.saved)")
        }

        StatusSection("Opens and finishes by day") {
            dailyChart(stats)
                .padding(.vertical, 12)
        }

        StatusSection("Backlog") {
            StatusRow("Open saves now", value: "\(stats.backlog.open)")
            StatusRow(
                "Change over the period",
                detail: "\(stats.backlog.saved) saved, \(stats.backlog.finished) finished, \(stats.backlog.archived) archived",
                value: Self.signed(stats.backlog.change))
        }

        StatusSection("Inbox") {
            StatusRow("Arrived", value: "\(stats.inbox.arrived)")
            StatusRow("Saved", value: "\(stats.inbox.saved)")
            StatusRow("Dismissed", value: "\(stats.inbox.dismissed)")
            StatusRow("Waiting now", value: "\(stats.inbox.waiting)")
            StatusRow(
                "Median time to triage",
                value: stats.inbox.medianHoursToTriage.map(Self.hours) ?? "–")
        }

        if !stats.byType.isEmpty {
            StatusSection("By type") {
                ForEach(stats.byType) { row in
                    StatusRow(
                        NextStats.typeTitle(row.type), detail: "\(row.finished) finished",
                        value: "\(row.opened) opened")
                }
            }
        }

        if !stats.creators.isEmpty {
            StatusSection("Top creators") {
                ForEach(stats.creators) { creator in
                    StatusRow(
                        creator.name,
                        detail: creator.dismissed > 0 ? "\(creator.dismissed) dismissed" : nil,
                        value: "\(creator.opened) opened · \(creator.finished) finished")
                }
            }
        }

        if !stats.home.opensBySection.isEmpty {
            StatusSection("Opens by Home section") {
                ForEach(stats.home.opensBySection) { row in
                    StatusRow(
                        row.section ?? "No section",
                        detail: row.surface.map { $0.replacingOccurrences(of: "_", with: " ").capitalized },
                        value: "\(row.opened)")
                }
            }
        }

        if stats.home.editionsPublished > 0 || activity.searches > 0 || activity.sessions > 0 {
            StatusSection("Also") {
                StatusRow("Sessions", value: "\(activity.sessions)")
                StatusRow("Cards shown", value: "\(activity.shown)")
                StatusRow("Searches", value: "\(activity.searches)")
                StatusRow("Home editions", value: "\(stats.home.editionsPublished)")
            }
        }
    }

    private func dailyChart(_ stats: NextStats) -> some View {
        let days = stats.filledDays()
        return Chart {
            ForEach(days) { day in
                BarMark(
                    x: .value("Day", NextStats.dayFormatter.date(from: day.date) ?? .distantPast, unit: .day),
                    y: .value("Count", day.opened))
                    .foregroundStyle(by: .value("Kind", "Opens"))
                    .position(by: .value("Kind", "Opens"))
                BarMark(
                    x: .value("Day", NextStats.dayFormatter.date(from: day.date) ?? .distantPast, unit: .day),
                    y: .value("Count", day.finished))
                    .foregroundStyle(by: .value("Kind", "Finishes"))
                    .position(by: .value("Kind", "Finishes"))
            }
        }
        .chartForegroundStyleScale(["Opens": ZineTheme.brandAccent, "Finishes": ZineTheme.secondaryText])
        .chartLegend(position: .top, alignment: .leading)
        .frame(height: 200)
        .accessibilityLabel("Opens and finishes per day")
    }

    private func tile(_ title: String, _ value: String, of detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(.subheadline, design: .rounded, weight: .medium))
                .foregroundStyle(ZineTheme.secondaryText)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(ZineTheme.primaryText)
                if let detail {
                    Text(detail)
                        .font(.system(.footnote, design: .rounded))
                        .foregroundStyle(ZineTheme.secondaryText)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ZineTheme.surface, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }

    static func signed(_ value: Int) -> String { value > 0 ? "+\(value)" : "\(value)" }

    static func hours(_ value: Double) -> String {
        value < 1 ? "\(Int((value * 60).rounded())) min" : (value < 48 ? String(format: "%.1f h", value) : String(format: "%.0f days", value / 24))
    }
}
