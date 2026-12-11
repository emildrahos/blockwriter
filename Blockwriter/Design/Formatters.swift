import Foundation

/// Display formatting for dates and durations (stored in UTC, shown in local time, SPEC §5.10).
@MainActor
enum Formatters {
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    /// "2 hr. ago" for the last week, else a short date.
    static func relative(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return "just now" }
        if now.timeIntervalSince(date) < 7 * 24 * 3600 {
            return relativeFormatter.localizedString(for: date, relativeTo: now)
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// Absolute local date and time, e.g. for tooltips and the inspector.
    static func dateTime(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    /// "7 h 40 min", "12 min", "< 1 min".
    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return seconds > 0 ? "< 1 min" : "—" }
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}
