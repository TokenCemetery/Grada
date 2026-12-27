import Foundation

/// Rules for keeping one copy when several apps or sources record the same thing: between Grada's
/// sources, and between apps writing to Apple Health. The thresholds are Grada's choice, not from a study.
public nonisolated enum SourceMerge {
    /// How far back `preferredByDay` looks to pick an app's readings over another's.
    public static let coverageDays = 30

    /// How long the preferred app must have no heart rate before another app's reading fills in. Long enough that two
    /// devices worn together don't alternate: a watch at rest reads about every 5 minutes.
    static let heartRateGap: TimeInterval = 10 * 60

    /// Workouts recorded twice (e.g. by a watch and by an app syncing from another device) collapse to the preferred
    /// one; see `isSameWorkout`. Newest first.
    public static func uniqueWorkouts(_ workouts: [WorkoutSummary],
                               preferring isPreferred: (WorkoutSummary, WorkoutSummary) -> Bool = mostDetail) -> [WorkoutSummary] {
        var kept: [WorkoutSummary] = []
        for workout in workouts.sorted(by: isPreferred) where !kept.contains(where: { isSameWorkout($0, workout) }) {
            kept.append(workout)
        }
        return kept.sorted { $0.start > $1.start }
    }

    /// Prefers the workout with heart rate, then with energy, then the longer one.
    public static func mostDetail(_ lhs: WorkoutSummary, _ rhs: WorkoutSummary) -> Bool {
        if (lhs.averageHeartRate != nil) != (rhs.averageHeartRate != nil) { return lhs.averageHeartRate != nil }
        if (lhs.energyKcal != nil) != (rhs.energyKcal != nil) { return lhs.energyKcal != nil }
        if lhs.duration != rhs.duration { return lhs.duration > rhs.duration }
        return lhs.id < rhs.id
    }

    /// Whether two recordings are of one workout: they cover about the same time, so a stretch inside a long strength
    /// workout stays separate (#339). Apps can label one workout differently, so another type only asks for a closer match.
    static func isSameWorkout(_ lhs: WorkoutSummary, _ rhs: WorkoutSummary) -> Bool {
        let overlap = min(lhs.start + lhs.duration, rhs.start + rhs.duration).timeIntervalSince(max(lhs.start, rhs.start))
        let sameType = lhs.activityType == nil || rhs.activityType == nil || lhs.activityType == rhs.activityType
        return overlap > max(lhs.duration, rhs.duration) * (sameType ? 0.5 : 0.75)
    }

    /// For each of `days`, which must be consecutive, the reading of the app with the most days of it in the
    /// `coverageDays` up to that day; other apps fill the days it missed. Using one app keeps baselines from jumping
    /// between devices that measure differently. Chosen per day, so the result doesn't depend on how many days are
    /// read at once, as long as `values` reach back `coverageDays` before the first.
    public static func preferredByDay(_ values: [String: [DayValue]], days: [Date], calendar: Calendar) -> [(value: DayValue, app: String?)] {
        guard let first = days.first else { return [] }
        let byDay = values.mapValues { days in
            Dictionary(days.compactMap { day in day.value.map { (day.day, $0) } }, uniquingKeysWith: { first, _ in first })
        }
        let window = calendar.dayStarts(coverageDays, endingOn: calendar.dayStart(byAdding: -1, to: first)) + days
        var counts: [String: Int] = [:]
        var result: [(value: DayValue, app: String?)] = []
        for (index, day) in window.enumerated() {
            for (app, readings) in byDay {
                if readings[day] != nil { counts[app, default: 0] += 1 }
                if index >= coverageDays, readings[window[index - coverageDays]] != nil { counts[app, default: 0] -= 1 }
            }
            guard index >= coverageDays else { continue }
            // Most days first, then by ID so ties are stable.
            let app = byDay.keys.filter { byDay[$0]![day] != nil }.max { (counts[$0]!, $1) < (counts[$1]!, $0) }
            result.append((DayValue(day: day, value: app.flatMap { byDay[$0]![day] }), app))
        }
        return result
    }

    /// Heart rate from several apps as one series: each day the app with the most readings, with the others filling
    /// where it has none for `heartRateGap`. Averaging apps together would blend devices. Values by app, oldest first.
    public static func heartRate(_ byApp: [String: [TimedValue]], calendar: Calendar) -> [TimedValue] {
        guard byApp.count > 1 else { return byApp.values.first ?? [] }
        var days: [Date: [String: [TimedValue]]] = [:]
        for (app, values) in byApp {
            var day = DateInterval(start: .distantPast, duration: 0)
            for value in values {
                if value.date < day.start || value.date >= day.end {
                    let start = calendar.startOfDay(for: value.date)
                    day = DateInterval(start: start, end: calendar.dayStart(byAdding: 1, to: start))
                }
                days[day.start, default: [:]][app, default: []].append(value)
            }
        }
        return days.keys.sorted().flatMap { day in
            let apps = days[day]!.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
            return apps.dropFirst().reduce(apps[0].value) { fillGaps(in: $0, with: $1.value) }
        }
    }

    /// Both lists oldest first.
    private static func fillGaps(in kept: [TimedValue], with others: [TimedValue]) -> [TimedValue] {
        var next = 0
        let filling = others.filter { value in
            while next < kept.count, kept[next].date < value.date { next += 1 }
            let before = next > 0 ? value.date.timeIntervalSince(kept[next - 1].date) : .infinity
            let after = next < kept.count ? kept[next].date.timeIntervalSince(value.date) : .infinity
            return min(before, after) >= heartRateGap
        }
        return (kept + filling).sorted { $0.date < $1.date }
    }
}
