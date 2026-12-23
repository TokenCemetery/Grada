import Foundation

/// When the user sleeps and wakes, for the reports: their own times, or the usual ones from recent nights.
/// Kept on this device.
public nonisolated enum SleepSchedule {
    public static let usesUsualTimesKey = "sleepSchedule.usesUsualTimes"
    /// Minutes after midnight.
    public static let wakeMinutesKey = "sleepSchedule.wakeMinutes"
    /// Minutes after midnight; before noon means after midnight.
    public static let bedtimeMinutesKey = "sleepSchedule.bedtimeMinutes"
    /// Minutes before bedtime that the evening report comes.
    public static let windDownMinutesKey = "sleepSchedule.windDownMinutes"
    public static let morningReportKey = "sleepSchedule.morningReport"
    public static let eveningReportKey = "sleepSchedule.eveningReport"
    public static let checkInKey = "sleepSchedule.checkIn"
    /// Until there are enough nights for usual times.
    public static let defaultWakeMinutes = 7 * 60
    public static let defaultBedtimeMinutes = 23 * 60
    /// No study sets how long before bed to wind down (Irish et al. 2015 found sleep hygiene advice largely
    /// untested), so this is Grada's choice.
    public static let defaultWindDownMinutes = 60

    /// The wake-up on `day`: the user's own time, else `usual`, else the default.
    public static func wake(on day: Date, usual: Date?, defaults: UserDefaults = .standard, calendar: Calendar) -> Date {
        if usesUsualTimes(defaults), let usual { return usual }
        let minutes = usesUsualTimes(defaults) ? defaultWakeMinutes : defaults.object(forKey: wakeMinutesKey) as? Int ?? defaultWakeMinutes
        return time(minutes, on: day, calendar: calendar)
    }

    /// The bedtime on the evening of `day`: the user's own time, else `usual`, else the default.
    public static func bedtime(on day: Date, usual: Date?, defaults: UserDefaults = .standard, calendar: Calendar) -> Date {
        if usesUsualTimes(defaults), let usual { return usual }
        let minutes = usesUsualTimes(defaults) ? defaultBedtimeMinutes
            : defaults.object(forKey: bedtimeMinutesKey) as? Int ?? defaultBedtimeMinutes
        // A bedtime before noon is after midnight, so on the next calendar day.
        let start = calendar.startOfDay(for: day)
        let evening = minutes < 12 * 60 ? calendar.dayStart(byAdding: 1, to: start) : start
        return time(minutes, on: evening, calendar: calendar)
    }

    /// The clock time `minutes` after midnight on `day`. Adding seconds to midnight would be an hour off on the
    /// days clocks change.
    public static func time(_ minutes: Int, on day: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)!
    }

    public static func windDown(_ defaults: UserDefaults = .standard) -> TimeInterval {
        Double(defaults.object(forKey: windDownMinutesKey) as? Int ?? defaultWindDownMinutes) * 60
    }

    private static func usesUsualTimes(_ defaults: UserDefaults) -> Bool {
        defaults.object(forKey: usesUsualTimesKey) as? Bool ?? true
    }
}
