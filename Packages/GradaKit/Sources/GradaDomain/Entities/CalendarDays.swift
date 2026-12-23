import Foundation

/// Calendar days stepped safely where a day has no midnight. Where daylight saving starts at midnight (America/Santiago,
/// Paraguay, Cuba, Lebanon, Egypt), that day starts at 01:00; a day added to its start lands at 01:00 on the next day
/// too, and the result misses the `startOfDay` keys days are stored and looked up by (#254, #255).
nonisolated extension Calendar {
    /// Start of the calendar day `days` after the one containing `date`; negative for days before. Steps from noon,
    /// which every day has, then takes the start of that day.
    public func dayStart(byAdding days: Int, to date: Date) -> Date {
        startOfDay(for: self.date(byAdding: .day, value: days, to: noon(of: date))!)
    }

    /// Calendar days from the day containing `start` to the day containing `end`; negative when `end`'s day is
    /// earlier. Counted between noons: from a day that starts at 01:00, whole days to a later midnight come out one short.
    public func days(from start: Date, to end: Date) -> Int {
        dateComponents([.day], from: noon(of: start), to: noon(of: end)).day!
    }

    private func noon(of date: Date) -> Date {
        self.date(bySettingHour: 12, minute: 0, second: 0, of: date)!
    }

    /// Start of each of the `count` days ending on the day containing `date`, oldest first.
    public func dayStarts(_ count: Int, endingOn date: Date) -> [Date] {
        (0..<count).reversed().map { dayStart(byAdding: -$0, to: date) }
    }

    /// Start of the day containing `interval.start` and of each later day that starts before `interval.end`.
    public func dayStarts(in interval: DateInterval) -> [Date] {
        var days: [Date] = []
        var day = startOfDay(for: interval.start)
        while day < interval.end {
            days.append(day)
            day = dayStart(byAdding: 1, to: day)
        }
        return days
    }
}
