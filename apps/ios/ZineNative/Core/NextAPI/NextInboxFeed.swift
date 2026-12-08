import Foundation

/// The redesigned Inbox tab (Erik, 7 Dec 2026): one chronological list of what waits in the new
/// API's inbox, newest first, under a heading for each day it arrived. No format filters and no
/// grid: one column on every screen. Mockups: `inbox-mockups-v2` in the project's files.
enum NextInboxFeed {
    /// One day's arrivals, newest first.
    struct Day: Identifiable, Hashable, Sendable {
        /// The day's start, as an ISO date (`2026-12-07`), so headings keep their identity.
        var id: String
        var title: String
        var items: [NextItem]
    }

    /// When an item arrived: the inbox's own order, else when it was published.
    static func arrival(_ item: NextItem) -> Date? {
        let stamps = [item.ingestedAt, item.occurrences.compactMap(\.createdAt).max(), item.content.publishedAt]
        for stamp in stamps.compactMap({ $0 }) {
            if let date = NextBookmarkText.parseDate(stamp) { return date }
        }
        return nil
    }

    /// The items by the time each row shows, newest first. The API orders by its own arrival
    /// stamp with older tie-breaks, which can put a row out of step with its time; items with no
    /// date keep their place after the one before them.
    static func newestFirst(_ items: [NextItem]) -> [NextItem] {
        var last: Date = .distantFuture
        let keyed = items.enumerated().map { index, item -> (Date, Int, NextItem) in
            let date = arrival(item) ?? last
            last = date
            return (date, index, item)
        }
        return keyed.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }.map(\.2)
    }

    /// The items under a heading per calendar day, in the order given (the API's, newest first).
    /// An item with no date joins the day before it, so nothing is dropped or moved.
    static func days(_ items: [NextItem], now: Date = Date(), calendar: Calendar = .current) -> [Day] {
        var days: [Day] = []
        for item in items {
            let date = arrival(item)
            let id = date.map { dayID(calendar.startOfDay(for: $0), calendar: calendar) } ?? days.last?.id ?? "undated"
            if days.last?.id == id {
                days[days.count - 1].items.append(item)
            } else if let index = days.firstIndex(where: { $0.id == id }) {
                // Out of order (an older server, a clock change): keep one heading per day.
                days[index].items.append(item)
            } else {
                let title = date.map { dayTitle($0, now: now, calendar: calendar) } ?? "Earlier"
                days.append(Day(id: id, title: title, items: [item]))
            }
        }
        return days
    }

    /// A day's identity: its start as an ISO date in the calendar's time zone (`2026-12-07`).
    static func dayID(_ day: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "Today", "Yesterday", the weekday and date within the week ("Saturday, Dec 5"), the date
    /// this year ("Nov 3"), else with the year ("Nov 3, 2025").
    static func dayTitle(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? .current
        if days > 0 && days < 7 {
            formatter.setLocalizedDateFormatFromTemplate("EEEEMMMd")
        } else if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            formatter.setLocalizedDateFormatFromTemplate("MMMd")
        } else {
            formatter.setLocalizedDateFormatFromTemplate("yMMMd")
        }
        return formatter.string(from: date)
    }

    /// The time an item arrived, as the row's first line ("9:12 AM").
    static func timeLabel(_ item: NextItem, calendar: Calendar = .current) -> String? {
        guard let date = arrival(item) else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? .current
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }

    /// What the row's capsule says: the length to play or read, or how many posts.
    static func lengthLabel(_ item: NextItem) -> String? {
        let content = item.content
        if let seconds = content.durationSeconds, seconds > 0 {
            let minutes = max(1, Int((seconds / 60).rounded()))
            return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) hr \(minutes % 60) min"
        }
        if let minutes = content.readMinutes, minutes > 0 { return "\(minutes) min read" }
        if let posts = content.threadPosts, posts > 1 { return "\(posts) posts" }
        return nil
    }

    /// Things you play lead their capsule with a play triangle; the rest with a book.
    static func isPlayable(_ item: NextItem) -> Bool {
        ["video", "short_video", "podcast_episode"].contains(item.content.type)
    }

    /// The row's title. A post has no title of its own, so its words stand in, on one line.
    static func title(_ item: NextItem) -> String {
        let content = item.content
        let words = content.title ?? content.preview ?? content.description ?? content.summary ?? ""
        let flat = words.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.isEmpty ? (item.creatorName ?? content.url) : flat
    }
}
