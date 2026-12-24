import Foundation

public nonisolated struct GoalCalibrationReadError: LocalizedError, Sendable {
    public let partial: [GoalMetric: GoalCalibration]
    let underlying: any Error

    public init(partial: [GoalMetric: GoalCalibration], underlying: any Error) {
        self.partial = partial
        self.underlying = underlying
    }

    public var errorDescription: String? { underlying.localizedDescription }
}

nonisolated extension GoalMetric {
    public var minimumObservations: Int {
        switch self {
        case .steps, .activeEnergy: 7
        case .floors: 10
        case .sleep: SleepNeed.minimumFreeNights
        case .intensityMinutes: 3
        case .workouts: 4
        }
    }

    var startingValue: Double {
        GoalPreset.balanced.goals[self] ?? SleepNeed.baseline
    }

    /// Daily and sleep windows are measured in days. Weekly windows end at the current local week boundary.
    public var calibrationWindow: Int {
        switch self {
        case .steps, .activeEnergy: 14
        case .floors: 21
        case .sleep: SleepNeed.learningDays
        case .intensityMinutes: 4
        case .workouts: 6
        }
    }
}

public nonisolated struct GoalCalibration: Equatable, Sendable {
    public let metric: GoalMetric
    public let value: Double
    public let observationCount: Int

    var minimumObservations: Int { metric.minimumObservations }
    public var isLearning: Bool { observationCount < minimumObservations }

    public static func starting(_ metric: GoalMetric) -> Self {
        Self(metric: metric, value: metric.startingValue, observationCount: 0)
    }

    public static func activity(_ metric: GoalMetric, daily: [Date: Double], today: Date, calendar: Calendar) -> Self {
        let observations: [Double]
        if metric.isWeekly {
            let boundary = Goals.weekStart(on: today, calendar: calendar)
            observations = (1...metric.calibrationWindow).compactMap { week in
                let start = calendar.dayStart(byAdding: -7 * week, to: boundary)
                let end = calendar.dayStart(byAdding: 6, to: start)
                let values = calendar.dayStarts(7, endingOn: end).compactMap { daily[$0] }
                return values.count == 7 ? values.reduce(0, +) : nil
            }
        } else {
            let yesterday = calendar.dayStart(byAdding: -1, to: today)
            observations = calendar.dayStarts(metric.calibrationWindow, endingOn: yesterday).compactMap { daily[$0] }
        }
        guard observations.count >= metric.minimumObservations else {
            return Self(metric: metric, value: metric.startingValue, observationCount: observations.count)
        }
        let sorted = observations.sorted()
        let middle = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        return Self(metric: metric, value: metric.rounded(median), observationCount: observations.count)
    }

    public static func sleep(nights: [SleepNight], today: Date, age: Int?, calendar: Calendar) -> Self {
        let first = calendar.dayStart(byAdding: 1 - SleepNeed.learningDays, to: today)
        let free = Dictionary(nights.compactMap { night -> (Date, Double)? in
            guard night.wakeDay >= first, night.wakeDay <= today, calendar.isDateInWeekend(night.wakeDay),
                  night.asleep > 0 else { return nil }
            return (night.wakeDay, night.asleep)
        }, uniquingKeysWith: { first, _ in first })
        return Self(metric: .sleep, value: SleepNeed.personal(freeNights: Array(free.values), age: age),
                    observationCount: free.count)
    }
}
