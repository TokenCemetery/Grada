import Foundation

/// The rules behind the calendar colours. All thresholds are starting points to tune with real data.
public nonisolated enum DayRatings {
    /// Used only without a goal for the day. Sleep otherwise follows each night's Sleep need.
    static let stepsGoal = 10_000.0
    static let sleepGoal = SleepNeed.baseline

    /// Goal metrics: green from 100% of the goal, yellow from 70%, red below.
    static func goal(_ value: Double, goal: Double) -> DayRating {
        let share = value / goal
        if share >= 1 { return .good }
        return share >= 0.7 ? .fair : .poor
    }

    public static func goalProgress(_ value: Double, goal target: Double, isLearning: Bool) -> DayRating? {
        let rating = goal(value, goal: target)
        return isLearning && rating != .good ? nil : rating
    }

    /// Activity days: the better of steps and active energy, each against its goal in effect that day, so a ride
    /// counts though it adds few steps (#306). Steps count against `stepsGoal` without a goal; energy without one
    /// doesn't count. Days without steps get no rating, and neither does `today` until a goal is reached, so a day
    /// under way doesn't read as poor. A miss while the Steps goal is learning isn't rated by energy either.
    public static func rateActivity(steps: [DayValue], activeEnergy: [DayValue], goals: GoalHistory, today: Date) -> [Date: DayRating] {
        let energyByDay = Dictionary(activeEnergy.map { ($0.day, $0.value) }, uniquingKeysWith: { first, _ in first })
        var ratings: [Date: DayRating] = [:]
        for entry in steps {
            guard let steps = entry.value else { continue }
            let day = entry.day
            let bySteps = goalProgress(steps, goal: goals.value(.steps, on: day) ?? stepsGoal,
                                       isLearning: goals.isLearning(.steps, on: day))
            var byEnergy: DayRating?
            if let energy = energyByDay[day] ?? nil, let goal = goals.value(.activeEnergy, on: day) {
                byEnergy = goalProgress(energy, goal: goal, isLearning: goals.isLearning(.activeEnergy, on: day))
            }
            let rating: DayRating? = if bySteps == .good || byEnergy == .good { .good }
                else if bySteps == .poor, byEnergy == .fair { .fair }
                else { bySteps }
            if let rating, day < today || rating == .good { ratings[day] = rating }
        }
        return ratings
    }

    /// Range metrics: green inside the normal range or past it on the healthy side. Yellow when off by
    /// less than half the range's half-width ("slightly"), red beyond that ("well").
    public static func range(_ value: Double, normal: ClosedRange<Double>, higherIsBetter: Bool) -> DayRating {
        let miss = higherIsBetter ? normal.lowerBound - value : value - normal.upperBound
        if miss <= 0 { return .good }
        return miss < slightMiss(normal) ? .fair : .poor
    }

    /// Health status vitals, where either direction counts: green inside the normal range, yellow when
    /// slightly outside it, red when well outside.
    public static func vital(_ value: Double, normal: ClosedRange<Double>) -> DayRating {
        let miss = max(normal.lowerBound - value, value - normal.upperBound)
        if miss <= 0 { return .good }
        return miss < slightMiss(normal) ? .fair : .poor
    }

    /// How far past the normal range still counts as "slightly" off: half the range's half-width.
    public static func slightMiss(_ normal: ClosedRange<Double>) -> Double {
        (normal.upperBound - normal.lowerBound) / 4
    }

    /// Green with every measured vital in range, yellow with one out, red with two or more.
    public static func healthStatus(outOfRange: Int) -> DayRating {
        switch outOfRange {
        case 0: .good
        case 1: .fair
        default: .poor
        }
    }

    /// Rates each day of `series` (oldest first) against the `baselineDays` before it, like the cards do.
    /// Days without a value, or still calibrating, get no rating.
    static func rateVital(_ series: [DayValue], metric: QuantityMetric, higherIsBetter: Bool,
                          baselineDays: Int) -> [Date: DayRating] {
        var ratings: [Date: DayRating] = [:]
        for (index, entry) in series.enumerated() {
            guard let value = entry.value, let normal = normalRange(series, before: index, metric, baselineDays) else { continue }
            ratings[entry.day] = range(value, normal: normal, higherIsBetter: higherIsBetter)
        }
        return ratings
    }

    /// `series` holds one aligned series per vital (same days, oldest first). A day needs at least one
    /// vital measured against a finished baseline; vitals still calibrating don't count.
    public static func rateHealthStatus(_ series: [QuantityMetric: [DayValue]], baselineDays: Int) -> [Date: DayRating] {
        guard let days = series.values.first?.map(\.day) else { return [:] }
        var ratings: [Date: DayRating] = [:]
        for index in days.indices {
            var measured = 0, outOfRange = 0
            for (metric, values) in series {
                guard let value = values[index].value,
                      let normal = normalRange(values, before: index, metric, baselineDays) else { continue }
                measured += 1
                if !normal.contains(value) { outOfRange += 1 }
            }
            if measured > 0 { ratings[days[index]] = healthStatus(outOfRange: outOfRange) }
        }
        return ratings
    }

    private static func normalRange(_ series: [DayValue], before index: Int, _ metric: QuantityMetric,
                                    _ baselineDays: Int) -> ClosedRange<Double>? {
        let history = series[max(0, index - baselineDays)..<index].compactMap(\.value)
        return Baseline.normalRange(history: history, minimumHalfWidth: metric.minimumHalfWidth)
    }
}
