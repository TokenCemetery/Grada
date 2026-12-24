import Foundation
import GradaDomain

/// `base` behind a `ReadCache`.
public nonisolated struct CachedHealthSource: HealthDataSource {
    let base: HealthDataSource
    let cache: ReadCache
    /// The cache's generation when `base`'s rows began loading, set by `withDaysLoaded(_:)`; nil when `base` reads
    /// what's stored now.
    var generation: Int?

    public init(base: HealthDataSource, cache: ReadCache) {
        self.base = base
        self.cache = cache
    }

    private static func key(_ interval: DateInterval) -> String {
        "\(interval.start.timeIntervalSinceReferenceDate)-\(interval.end.timeIntervalSinceReferenceDate)"
    }

    // MARK: Stored days, kept until the next save or day

    public func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        try await cache.value("daily|\(metric)|\(days)", generation: generation) { try await base.daily(metric, days: days) }
    }

    public func standHours(days: Int) async throws -> [DayValue] {
        try await cache.value("standHours|\(days)", generation: generation) { try await base.standHours(days: days) }
    }

    public func overnight(days: Int) async throws -> [OvernightVitals] {
        try await cache.value("overnight|\(days)", generation: generation) { try await base.overnight(days: days) }
    }

    public func sleepNights(days: Int) async throws -> [SleepNight] {
        try await cache.value("sleepNights|\(days)", generation: generation) { try await base.sleepNights(days: days) }
    }

    public func workouts(days: Int) async throws -> [WorkoutSummary] {
        try await cache.value("workouts|\(days)", generation: generation) { try await base.workouts(days: days) }
    }

    // MARK: Live, kept for a minute. Never from loaded rows, so `generation` doesn't matter.

    public func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        try await cache.value("heartRate|\(Self.key(interval))", lifetime: ReadCache.liveLifetime) {
            try await base.heartRate(in: interval)
        }
    }

    public func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] {
        try await cache.value("sleepPeriods|\(Self.key(interval))", lifetime: ReadCache.liveLifetime) {
            try await base.sleepPeriods(in: interval)
        }
    }

    public func highestHeartRate(days: Int) async throws -> Double? {
        try await cache.value("highestHeartRate|\(days)", lifetime: ReadCache.liveLifetime) {
            try await base.highestHeartRate(days: days)
        }
    }

    public func highestHeartRate(days: Int, before end: Date) async throws -> Double? {
        try await cache.value("highestHeartRate|\(days)|\(end.timeIntervalSinceReferenceDate)", lifetime: ReadCache.liveLifetime) {
            try await base.highestHeartRate(days: days, before: end)
        }
    }

    /// A workout that ended a while ago doesn't change; a recent one may still get its route or heart rate.
    public func workoutDetail(_ workout: WorkoutSummary) async throws -> WorkoutDetail {
        let ended = workout.start.addingTimeInterval(workout.duration)
        let isSettled = ended < Date.now.addingTimeInterval(-ReadCache.liveLifetime)
        return try await cache.value("workoutDetail|\(workout.id)", lifetime: isSettled ? nil : ReadCache.liveLifetime,
                                     isDetail: true) { try await base.workoutDetail(workout) }
    }

    // MARK: Not kept

    public func age() async throws -> Int? { try await base.age() }
    public func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    @MainActor public func providesProfile() -> (age: Bool, sex: Bool) { base.providesProfile() }
    public func earliestDay() async throws -> Date? { try await base.earliestDay() }
    public func hasReadings() async throws -> Bool { try await base.hasReadings() }
    public func hourly(_ metric: QuantityMetric, on day: Date) async throws -> [TimedValue] { try await base.hourly(metric, on: day) }
    public func origins() async throws -> [DataKind: [DataOrigin]] { try await base.origins() }
    public func overnightHRVSources(days: Int) async throws -> [NightSource?] { try await base.overnightHRVSources(days: days) }
    public func time(in activity: TimedActivity, on day: Date) async throws -> TimeInterval? { try await base.time(in: activity, on: day) }
    public func intake(_ intake: Intake, on day: Date) async throws -> Double? { try await base.intake(intake, on: day) }
    public func heartRateRecovery(days: Int) async throws -> [DayValue] { try await base.heartRateRecovery(days: days) }
    /// Rated in Apple Health after the workout, without a save here to drop it, so never kept.
    public func workoutEfforts(days: Int) async throws -> [String: WorkoutEffort] { try await base.workoutEfforts(days: days) }
    public func menstrualFlow(days: Int) async throws -> [FlowDay] { try await base.menstrualFlow(days: days) }
    public func cycleSigns(days: Int) async throws -> [CycleSign] { try await base.cycleSigns(days: days) }
    public func latest(_ metric: QuantityMetric) async throws -> Double? { try await base.latest(metric) }

    /// The base with rows read once, behind the same cache: its answers are the same, only faster to give. Once the
    /// cache is cleared, the rows may be old, so reads of stored days leave it alone (#336). Rows loaded from preloaded
    /// ones can be as old as those.
    @concurrent public func withDaysLoaded(_ days: Int) async throws -> HealthDataSource {
        let generation = generation ?? cache.generation
        var loaded = CachedHealthSource(base: try await base.withDaysLoaded(days), cache: cache)
        loaded.generation = generation
        return loaded
    }
}
