import Foundation

/// Raw data from one source for a range of days, ready to save.
nonisolated struct HealthBatch {
    /// Start of the first day ..< start of the day after the last.
    var days: DateInterval
    var daily: [QuantityMetric: [DayValue]] = [:]
    var standHours: [DayValue] = []
    var sleepNights: [SleepNight] = []
    var overnight: [OvernightVitals] = []
    var workouts: [WorkoutSummary] = []
    /// Names of the apps and devices inside the source that each day's values came from.
    var origins: [DataKind: [Date: [String]]] = [:]

    var hasMeasurements: Bool {
        daily.values.contains { $0.contains { $0.value != nil } }
            || standHours.contains { $0.value != nil } || !sleepNights.isEmpty || !overnight.isEmpty || !workouts.isEmpty
    }
}
