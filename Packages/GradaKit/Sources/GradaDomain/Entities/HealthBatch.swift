import Foundation

/// Raw data from one source for a range of days, ready to save.
public nonisolated struct HealthBatch: Sendable {
    /// Start of the first day ..< start of the day after the last.
    public var days: DateInterval
    public var daily: [QuantityMetric: [DayValue]] = [:]
    public var standHours: [DayValue] = []
    public var sleepNights: [SleepNight] = []
    public var overnight: [OvernightVitals] = []
    public var workouts: [WorkoutSummary] = []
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

    public var hasMeasurements: Bool {
        daily.values.contains { $0.contains { $0.value != nil } }
            || standHours.contains { $0.value != nil } || !sleepNights.isEmpty || !overnight.isEmpty || !workouts.isEmpty
    }
}
