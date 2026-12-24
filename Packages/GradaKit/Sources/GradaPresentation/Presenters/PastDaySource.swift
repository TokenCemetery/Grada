import Foundation
import GradaDomain

/// A data source as it looked at the end of a past day, so `SnapshotBuilder` can build that day's cards.
/// Requests for "the last n days ending today" get the n days ending on that day instead.
nonisolated struct PastDaySource: HealthDataSource {
    let base: HealthDataSource
    /// 1 for yesterday.
    let daysAgo: Int
    /// Start of the day after the shown day.
    let dayEnd: Date

    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        try await base.heartRate(in: interval)
    }

    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] {
        try await base.sleepPeriods(in: interval)
    }

    func time(in activity: TimedActivity, on day: Date) async throws -> TimeInterval? {
        try await base.time(in: activity, on: day)
    }

    func intake(_ intake: Intake, on day: Date) async throws -> Double? {
        try await base.intake(intake, on: day)
    }

    /// Height and the like change too slowly for the shown day to matter.
    func latest(_ metric: QuantityMetric) async throws -> Double? {
        try await base.latest(metric)
    }

    func heartRateRecovery(days: Int) async throws -> [DayValue] {
        Array(try await base.heartRateRecovery(days: days + daysAgo).dropLast(daysAgo))
    }

    func menstrualFlow(days: Int) async throws -> [FlowDay] {
        try await base.menstrualFlow(days: days + daysAgo).filter { $0.day < dayEnd }
    }

    func cycleSigns(days: Int) async throws -> [CycleSign] {
        try await base.cycleSigns(days: days + daysAgo).filter { $0.day < dayEnd }
    }

    /// Keyed by workout, so later workouts' ratings don't matter: callers look up the shown days' workouts.
    func workoutEfforts(days: Int) async throws -> [String: WorkoutEffort] {
        try await base.workoutEfforts(days: days + daysAgo)
    }

    func age() async throws -> Int? {
        try await base.age()
    }

    func biologicalSex() async throws -> BiologicalSex? {
        try await base.biologicalSex()
    }

    @MainActor func providesProfile() -> (age: Bool, sex: Bool) {
        base.providesProfile()
    }

    func hourly(_ metric: QuantityMetric, on day: Date) async throws -> [TimedValue] {
        try await base.hourly(metric, on: day)
    }

    /// Up to the shown day only: a maximum set later would change the day's zones after the fact.
    func highestHeartRate(days: Int) async throws -> Double? {
        try await base.highestHeartRate(days: days, before: dayEnd)
    }

    func highestHeartRate(days: Int, before end: Date) async throws -> Double? {
        try await base.highestHeartRate(days: days, before: min(end, dayEnd))
    }

    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        Array(try await base.daily(metric, days: days + daysAgo).dropLast(daysAgo))
    }

    func standHours(days: Int) async throws -> [DayValue] {
        Array(try await base.standHours(days: days + daysAgo).dropLast(daysAgo))
    }

    func overnight(days: Int) async throws -> [OvernightVitals] {
        Array(try await base.overnight(days: days + daysAgo).dropLast(daysAgo))
    }

    func overnightHRVSources(days: Int) async throws -> [NightSource?] {
        Array(try await base.overnightHRVSources(days: days + daysAgo).dropLast(daysAgo))
    }

    func sleepNights(days: Int) async throws -> [SleepNight] {
        try await base.sleepNights(days: days + daysAgo).filter { $0.wakeDay < dayEnd }
    }

    func workouts(days: Int) async throws -> [WorkoutSummary] {
        try await base.workouts(days: days + daysAgo).filter { $0.start < dayEnd }
    }

    func workoutDetail(_ workout: WorkoutSummary) async throws -> WorkoutDetail {
        try await base.workoutDetail(workout)
    }
}

nonisolated extension PastDaySource {
    /// `base` as it looked at the end of `day`; `base` itself for today.
    static func asOf(_ day: Date, base: HealthDataSource, calendar: Calendar) -> HealthDataSource {
        let start = calendar.startOfDay(for: day)
        let daysAgo = calendar.days(from: start, to: .now)
        guard daysAgo > 0 else { return base }
        return PastDaySource(base: base, daysAgo: daysAgo, dayEnd: calendar.dayStart(byAdding: 1, to: start))
    }
}

nonisolated extension SnapshotBuilder {
    /// Builds cards for `day` as they looked at the end of that day, or live for today.
    static func forDay(_ day: Date, source: HealthDataSource, calendar: Calendar) -> SnapshotBuilder {
        var builder = SnapshotBuilder(source: PastDaySource.asOf(day, base: source, calendar: calendar))
        builder.calendar = calendar
        if !calendar.isDateInToday(day) {
            let dayEnd = calendar.dayStart(byAdding: 1, to: day)
            builder.now = dayEnd.addingTimeInterval(-1)
        }
        return builder
    }
}
