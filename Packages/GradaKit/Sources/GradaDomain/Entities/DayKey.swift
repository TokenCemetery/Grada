import Foundation

public nonisolated enum DayKey {
    public static func make(_ day: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    /// The start of the day `key` names in `calendar`'s time zone; nil when it isn't "yyyy-MM-dd".
    public static func date(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let noon = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
        else { return nil }
        // Through noon, as a day may have no midnight (#254).
        return calendar.startOfDay(for: noon)
    }
}
