import Foundation
import GradaDomain

nonisolated extension SnapshotBuilder {
    // MARK: - Activity

    func cumulative(_ metric: QuantityMetric, goal: GoalMetric? = nil, _ variant: CardVariant) async throws -> CardSnapshot {
        var series = try await source.daily(metric, days: 8)
        if metric == .distance, !usesMetric {
            series = series.map { DayValue(day: $0.day, value: $0.value.map { Units.distance($0, usesMetric: false) }) }
        }
        let day = calendar.startOfDay(for: now)
        let goalValue = goal.flatMap { goals.value($0, on: day) }
        let isLearning = goal.map { goals.isLearning($0, on: day) } ?? false
        var snapshot = totals(series, decimals: metric.decimals, unit: metric == .distance && !usesMetric ? Units.miles : metric.unit,
                              goal: goalValue, isLearning: isLearning, variant: variant)
        if metric == .steps, isToday, let goalValue, let steps = series.last?.value, !isLearning || steps >= goalValue {
            snapshot.recommendation = Recommendations.steps(today: steps, goal: goalValue)
        }
        return snapshot
    }

    /// The last 7 days' total against the personal weekly goal.
    func intensityMinutes() async throws -> CardSnapshot {
        let period = String(localized: "Last 7 days", bundle: .module)
        let days = try await intensityDays(7)
        guard days.contains(where: { $0.value != nil }) else { return .noData(period: period) }

        let total = days.compactMap(\.value).reduce(0, +)
        var snapshot = CardSnapshot(period: period, value: format(total, 0), unit: String(localized: "min", bundle: .module, comment: "Unit: minutes"))
        let day = calendar.startOfDay(for: now)
        guard let target = goals.value(.intensityMinutes, on: day) else { return snapshot }
        let isLearning = goals.isLearning(.intensityMinutes, on: day)
        snapshot.isGoalLearning = isLearning
        snapshot.comparison = Self.intensityGoalComparison(total, goal: target, isLearning: isLearning)
        snapshot.tone = total >= target ? .good : .neutral
        snapshot.chart = .progress(value: total, goal: target)
        if isToday, !isLearning || total >= target {
            snapshot.recommendation = Recommendations.intensityMinutes(total: total, target: target)
        }
        return snapshot
    }

    public static func intensityGoalComparison(_ value: Double, goal: Double, isLearning: Bool) -> String {
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))
        if isLearning { return learningProgress(value.formatted(style), of: goal.formatted(style)) }
        if value >= goal { return String(localized: "\(value.formatted(style)) of \(goal.formatted(style)) · Goal reached", bundle: .module) }
        return goalComparison(value, goal: goal, decimals: 0)
    }

    /// Today's waking time at light effort or harder, with the last 7 days split by ACSM band.
    func dayIntensity() async throws -> CardSnapshot {
        guard let days = try await dayIntensityDays(7) else {
            return CardSnapshot(period: todayLabel, value: String(localized: "Calibrating", bundle: .module),
                                comparison: String(localized: "Needs resting and max heart rate", bundle: .module))
        }
        guard let today = days.last?.seconds else { return .noData(period: todayLabel) }
        let active = today.filter { $0.key != .veryLight }.values.reduce(0, +)
        return CardSnapshot(
            period: todayLabel,
            value: DurationText.hoursMinutes(active),
            comparison: String(localized: "\(DurationText.hoursMinutes(today[.veryLight] ?? 0)) very light", bundle: .module),
            chart: .intensity(days.map(\.seconds))
        )
    }

    /// Seconds per ACSM band for each of the last `count` days, oldest first; nil on days without heart rate.
    /// Nil altogether until resting and max heart rate are known.
    func dayIntensityDays(_ count: Int) async throws -> [(day: Date, seconds: [DayIntensity.Band: TimeInterval]?)]? {
        let days = lastDays(count)
        let restingHeartRate = Baseline.average(try await source.daily(.restingHeartRate, days: baselineDays).compactMap(\.value))
        let maxHeartRate = Resources.maxHeartRate(age: try await source.age(),
                                                  highestRecorded: try await source.highestHeartRate(days: 365))
        guard let restingHeartRate, let maxHeartRate, maxHeartRate > restingHeartRate + 20 else { return nil }

        let interval = DateInterval(start: days[0], end: max(now, days[count - 1]))
        let byDay = Dictionary(grouping: try await source.heartRate(in: interval)) { calendar.startOfDay(for: $0.date) }
        let sleep = try await source.sleepPeriods(in: interval)
        let workouts = try await source.workouts(days: count).map { DateInterval(start: $0.start, duration: $0.duration) }
        return days.map { day in
            (day, byDay[day].map { DayIntensity.time(heartRate: $0, sleep: sleep, workouts: workouts,
                                                      restingHeartRate: restingHeartRate, maxHeartRate: maxHeartRate) })
        }
    }

    /// See `IntensityMinutes.byDay`.
    func intensityDays(_ count: Int) async throws -> [DayValue] {
        try await IntensityMinutes.byDay(count, source: source, calendar: calendar, now: now, baselineDays: baselineDays)
    }

    /// Today's total against the goal, or without a goal, compared with the 7 days before it.
    /// Current shows a progress bar toward the goal or that average; 7 days shows bars filling toward the goal.
    // No arrow against the average: today's total is still building while the average covers full days (#39).
    func totals(_ series: [DayValue], decimals: Int, unit: String, goal: Double? = nil,
                isLearning: Bool = false, variant: CardVariant) -> CardSnapshot {
        guard series.contains(where: { $0.value != nil }) else { return .noData(period: todayLabel) }
        if isLearning, series.last?.value == nil { return .noData(period: todayLabel) }
        let today = series.last?.value ?? 0
        let average = Baseline.average(series.dropLast().compactMap(\.value))
        var snapshot = CardSnapshot(period: todayLabel, value: format(today, decimals), unit: unit, isGoalLearning: isLearning)
        if let goal {
            snapshot.comparison = isLearning
                ? Self.learningProgress(format(today, decimals), of: format(goal, decimals))
                : Self.goalComparison(today, goal: goal, decimals: decimals)
            snapshot.tone = today >= goal ? .good : .neutral
        } else {
            snapshot.comparison = average.map { String(localized: "7-day avg \(format($0, decimals))", bundle: .module) }
        }
        switch variant {
        case .current:
            if let goal {
                snapshot.chart = .progress(value: today, goal: goal)
            } else if let average {
                snapshot.chart = .progress(value: today, goal: average, isAverage: true)
            }
        // Daily totals don't offer 28 days.
        case .week, .fourWeeks:
            snapshot.chart = .bars(series.suffix(7).map(\.value), target: isLearning ? nil : goal)
        }
        return snapshot
    }
}
