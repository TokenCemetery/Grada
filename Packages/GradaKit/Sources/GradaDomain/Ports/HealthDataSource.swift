import Foundation

/// Where cards get their data: the imported store in the app, sample data in previews and demo mode.
/// Nonisolated so stores and builders can read and score off the main actor; each reader runs on its caller's executor.
public nonisolated protocol HealthDataSource: Sendable {
    /// Average heart rate per 5 minutes in `interval`, oldest first; intervals without data are left out.
    func heartRate(in interval: DateInterval) async throws -> [TimedValue]
    /// Sleep stages that overlap `interval`, oldest first, from one source per night.
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod]
    /// The user's age from Apple Health, if they entered a birth date.
    func age() async throws -> Int?
    /// The user's biological sex from Apple Health, if they entered it as female or male.
    func biologicalSex() async throws -> BiologicalSex?
    /// Highest heart rate recorded in the last `days` days; from Apple Health, the highest reached on at least
    /// 3 days, so one artefact reading doesn't count (#241).
    func highestHeartRate(days: Int) async throws -> Double?
    /// Highest heart rate recorded in the `days` days before `end`, read the same way.
    func highestHeartRate(days: Int, before end: Date) async throws -> Double?
    /// One value per day for the `days` days ending today, oldest first.
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue]
    func standHours(days: Int) async throws -> [DayValue]
    /// One entry per day for the `days` days ending today, oldest first; values are nil without overnight data.
    func overnight(days: Int) async throws -> [OvernightVitals]
    /// Nights whose wake-up day falls in the last `days` days, oldest first.
    func sleepNights(days: Int) async throws -> [SleepNight]
    /// Workouts that started in the last `days` days, newest first.
    func workouts(days: Int) async throws -> [WorkoutSummary]
    /// The oldest day with data, where the calendar starts. Nil if unknown.
    func earliestDay() async throws -> Date?
    /// Whether any stored day holds a usable reading: a row whose values were all cleared doesn't count (#280).
    func hasReadings() async throws -> Bool
    /// Hourly totals of a cumulative metric on `day`, oldest first; hours without data are left out.
    func hourly(_ metric: QuantityMetric, on day: Date) async throws -> [TimedValue]
    /// Heart rate, distance and route of one workout.
    func workoutDetail(_ workout: WorkoutSummary) async throws -> WorkoutDetail
    /// The apps and devices whose data Grada used, per kind of data, most recently used first.
    func origins() async throws -> [DataKind: [DataOrigin]]
    /// One entry per night for the `days` days ending today, oldest first: where the overnight HRV `overnight(days:)`
    /// uses came from, nil for a night without one. Empty when the source can't tell.
    func overnightHRVSources(days: Int) async throws -> [NightSource?]
    /// Whether a source provides the user's age and sex, so what's entered in Settings › Profile isn't used (#121).
    @MainActor func providesProfile() -> (age: Bool, sex: Bool)
    /// A copy that reads the last `days` days once, for callers that ask for long ranges many times in a row.
    @concurrent func withDaysLoaded(_ days: Int) async throws -> HealthDataSource
    /// Seconds of `activity` on `day`; nil without any record of it.
    func time(in activity: TimedActivity, on day: Date) async throws -> TimeInterval?
    /// The day's total of `intake`: drinks, or milligrams of caffeine; nil without any record of it.
    func intake(_ intake: Intake, on day: Date) async throws -> Double?
    /// Heart rate recovery after each of the last `days` days' last workout with one, oldest first (#131).
    func heartRateRecovery(days: Int) async throws -> [DayValue]
    /// Effort ratings by workout ID, for the last `days` days' workouts that have one (#134).
    func workoutEfforts(days: Int) async throws -> [String: WorkoutEffort]
    /// Days with menstrual flow logged in the last `days` days, oldest first (#137).
    func menstrualFlow(days: Int) async throws -> [FlowDay]
    /// Basal body temperatures, ovulation tests and cervical mucus logged in the last `days` days, oldest first (#138).
    func cycleSigns(days: Int) async throws -> [CycleSign]
    /// The most recent value of `metric` ever stored, e.g. height, which is rarely measured.
    func latest(_ metric: QuantityMetric) async throws -> Double?
}

nonisolated extension HealthDataSource {
    public func earliestDay() async throws -> Date? { nil }
    public func hasReadings() async throws -> Bool { try await earliestDay() != nil }
    /// Sources whose data ends today can't tell later readings apart, so they answer for the last `days` days.
    public func highestHeartRate(days: Int, before end: Date) async throws -> Double? { try await highestHeartRate(days: days) }
    public func hourly(_ metric: QuantityMetric, on day: Date) async throws -> [TimedValue] { [] }
    public func origins() async throws -> [DataKind: [DataOrigin]] { [:] }
    public func overnightHRVSources(days: Int) async throws -> [NightSource?] { [] }
    @concurrent public func withDaysLoaded(_ days: Int) async throws -> HealthDataSource { self }
    @MainActor public func providesProfile() -> (age: Bool, sex: Bool) { (false, false) }
    public func time(in activity: TimedActivity, on day: Date) async throws -> TimeInterval? { nil }
    public func intake(_ intake: Intake, on day: Date) async throws -> Double? { nil }
    public func heartRateRecovery(days: Int) async throws -> [DayValue] { [] }
    public func workoutEfforts(days: Int) async throws -> [String: WorkoutEffort] { [:] }
    public func menstrualFlow(days: Int) async throws -> [FlowDay] { [] }
    public func cycleSigns(days: Int) async throws -> [CycleSign] { [] }
    public func latest(_ metric: QuantityMetric) async throws -> Double? {
        try await daily(metric, days: 3650).last { $0.value != nil }?.value
    }

    /// Without workout samples, the 5-minute heart rate during the workout.
    public func workoutDetail(_ workout: WorkoutSummary) async throws -> WorkoutDetail {
        let heartRate = try await heartRate(in: DateInterval(start: workout.start, duration: workout.duration))
        return WorkoutDetail(heartRate: heartRate, maxHeartRate: heartRate.map(\.value).max())
    }
}
