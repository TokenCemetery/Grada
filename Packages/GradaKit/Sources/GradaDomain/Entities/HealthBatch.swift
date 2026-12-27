import Foundation

/// Everything one source's stored data says about a range of days: the results to save for them. A day or value it
/// leaves out has none, and is cleared from the results (#339).
public nonisolated struct HealthBatch: Sendable {
    /// Start of the first day ..< start of the day after the last, in `timeZone`.
    public var days: DateInterval
    /// The time zone that decided which day each value belongs to; nil for the saving calendar's.
    public var timeZone: TimeZone?
    /// The version of the conversion that made it, stored with each result.
    public var version = 1
    /// Which state of the source's stored data it was made from; see `ResultSource.resultsSaved(_:)`.
    public var revision = 0
    public var daily: [QuantityMetric: [DayValue]] = [:]
    public var standHours: [DayValue] = []
    public var sleepNights: [SleepNight] = []
    /// Every sleep that ended in `days`, naps included, with its timeline.
    public var sleepSessions: [SleepRecording] = []
    public var overnight: [OvernightVitals] = []
    /// How this source measures HRV, both daily and overnight.
    public var hrvMethod: HRVMethod?
    public var workouts: [WorkoutSummary] = []
    /// When `workouts` started, if it's more than `days`; nil for `days`.
    public var workoutSpan: DateInterval?
    /// Names of the apps and devices inside the source that each day's values came from.
    public var origins: [DataKind: [Date: [String]]] = [:]

    public init(days: DateInterval, daily: [QuantityMetric: [DayValue]] = [:], standHours: [DayValue] = [],
                sleepNights: [SleepNight] = [], overnight: [OvernightVitals] = [], workouts: [WorkoutSummary] = [],
                origins: [DataKind: [Date: [String]]] = [:]) {
        self.days = days
        self.daily = daily
        self.standHours = standHours
        self.sleepNights = sleepNights
        self.overnight = overnight
        self.workouts = workouts
        self.origins = origins
    }
}
