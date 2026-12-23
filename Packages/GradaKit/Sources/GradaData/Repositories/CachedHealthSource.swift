import Foundation
import GradaDomain

/// Reads shared by every screen, so one asked again with the same arguments is answered once (#258). A morning
/// report alone asked for the same sleep, workouts and heart rate over a hundred times.
///
/// What's kept, and for how long:
/// - Stored days (daily values, nights, overnight vitals, workouts) until new data is saved or a new day begins:
///   "the last n days" are other days after midnight.
/// - Live reads that reach into the present (heart rate, sleep periods, highest heart rate) for `liveLifetime`
///   only, since samples keep arriving without a save.
/// - A workout's detail once it ended more than `liveLifetime` ago, and only the latest `detailLimit`: routes are big.
/// - Never a failure, so the next ask retries; never the profile, which Settings › Profile changes without a save.
public nonisolated final class ReadCache: @unchecked Sendable {
    static let liveLifetime: TimeInterval = 60
    static let detailLimit = 24

    private struct Entry {
        let task: Task<Box, Error>
        /// Nil to keep it until `clear()`.
        let expires: Date?
        let isDetail: Bool
    }

    /// Results are the sources' own value types; the box only gets them through `Task`.
    private struct Box: @unchecked Sendable { let value: Any }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    /// Workout detail keys, oldest first.
    private var details: [String] = []
    private var day: Date?
    private let calendar: Calendar
    private let now: @Sendable () -> Date
    private var reads = 0
    /// Reads actually made, not answered from here, for tests.
    var readCount: Int { lock.withLock { reads } }

    public init(calendar: Calendar = .autoupdatingCurrent, now: @escaping @Sendable () -> Date = { .now }) {
        self.calendar = calendar
        self.now = now
    }

    /// Drops everything: new data was saved, or the user asked to refresh.
    func clear() {
        lock.withLock {
            entries = [:]
            details = []
        }
    }

    /// `read`'s result, from an earlier ask when there is one. The read runs on its own task, so a caller that
    /// stops waiting doesn't cancel it for others waiting on it.
    public func value<T>(_ key: String, lifetime: TimeInterval? = nil, isDetail: Bool = false,
                  _ read: @escaping () async throws -> T) async throws -> T {
        let task: Task<Box, Error> = lock.withLock {
            let now = now()
            let today = calendar.startOfDay(for: now)
            if day != today { (entries, details, day) = ([:], [], today) }
            if let entry = entries[key], entry.expires.map({ $0 > now }) ?? true { return entry.task }
            reads += 1
            let task = Task<Box, Error> { Box(value: try await read()) }
            entries[key] = Entry(task: task, expires: lifetime.map { now.addingTimeInterval($0) }, isDetail: isDetail)
            if isDetail {
                details.append(key)
                if details.count > Self.detailLimit { entries[details.removeFirst()] = nil }
            }
            return task
        }
        do {
            return try await task.value.value as! T
        } catch {
            // Only this read's own entry: a newer one may have replaced it since.
            lock.withLock {
                if let entry = entries[key], entry.task == task { entries[key] = nil }
            }
            throw error
        }
    }
}

/// `base` behind a `ReadCache`.
public nonisolated struct CachedHealthSource: HealthDataSource {
    let base: HealthDataSource
    let cache: ReadCache

    public init(base: HealthDataSource, cache: ReadCache) {
        self.base = base
        self.cache = cache
    }

    private static func key(_ interval: DateInterval) -> String {
        "\(interval.start.timeIntervalSinceReferenceDate)-\(interval.end.timeIntervalSinceReferenceDate)"
    }

    // MARK: Stored days, kept until the next save or day

    public func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        try await cache.value("daily|\(metric)|\(days)") { try await base.daily(metric, days: days) }
    }

    public func standHours(days: Int) async throws -> [DayValue] {
        try await cache.value("standHours|\(days)") { try await base.standHours(days: days) }
    }

    public func overnight(days: Int) async throws -> [OvernightVitals] {
        try await cache.value("overnight|\(days)") { try await base.overnight(days: days) }
    }

    public func sleepNights(days: Int) async throws -> [SleepNight] {
        try await cache.value("sleepNights|\(days)") { try await base.sleepNights(days: days) }
    }

    public func workouts(days: Int) async throws -> [WorkoutSummary] {
        try await cache.value("workouts|\(days)") { try await base.workouts(days: days) }
    }

    // MARK: Live, kept for a minute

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

    /// The base with rows read once, behind the same cache: its answers are the same, only faster to give.
    @concurrent public func withDaysLoaded(_ days: Int) async throws -> HealthDataSource {
        CachedHealthSource(base: try await base.withDaysLoaded(days), cache: cache)
    }
}
