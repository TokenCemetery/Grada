import Foundation
import GradaDomain

public enum Breakdown {
    case hourly([TimedValue], unit: String, decimals: Int)
    case heartRate([TimedValue])
    /// `title` names the night as the card does: last night, the night before on a past day, or yesterday's (#206).
    case sleep(SleepNight, title: String, bedtime: Date?, wakeTime: Date?, debt: TimeInterval)
    case workouts([WorkoutSummary])
    /// Each Recovery input against its threshold.
    case recovery([Recovery.Check])
    /// Resources at midnight and now (the end of a past day, labelled by `nowLabel`), and what moved it in between.
    case resources(midnight: Double, now: Double, amounts: [Resources.Cause: Double], nowLabel: String)
    /// The period's daily cuff readings, newest first, each in its ACC/AHA category's color (#135).
    case bloodPressure([(day: Date, systolic: Double, diastolic: Double)])

    var title: String {
        switch self {
        case .hourly: String(localized: "By hour", bundle: .module)
        case .heartRate: String(localized: "Through the day", bundle: .module)
        case .sleep(_, let title, _, _, _): title
        case .workouts: String(localized: "Workouts", bundle: .module)
        case .recovery: String(localized: "Inputs", bundle: .module)
        case .resources: String(localized: "Since midnight", bundle: .module)
        case .bloodPressure: String(localized: "Readings", bundle: .module)
        }
    }

    /// The title `kind`'s breakdown would have had, when it couldn't be read.
    static func failedTitle(for kind: CardKind, day: Date, source: HealthDataSource, calendar: Calendar) -> String {
        switch kind.family {
        case .total: Breakdown.hourly([], unit: "", decimals: 0).title
        case .vital: kind == .bloodPressure ? Breakdown.bloodPressure([]).title : Breakdown.heartRate([]).title
        case .sleep: SnapshotBuilder.forDay(day, source: source, calendar: calendar).lastNightLabel
        case .training: Breakdown.workouts([]).title
        case .score:
            kind == .resources ? Breakdown.resources(midnight: 0, now: 0, amounts: [:], nowLabel: "").title
                : Breakdown.recovery([]).title
        }
    }

    /// Nil when the card has no breakdown, or nothing to show for the day.
    static func load(for kind: CardKind, day: Date, period: TrendPeriod, source: HealthDataSource,
                     calendar: Calendar, goals: GoalHistory = GoalHistory()) async throws -> Breakdown? {
        switch kind.family {
        case .total:
            guard let metric = kind.quantityMetric else { return nil }
            var hours = try await source.hourly(metric, on: day)
            var unit = metric.unit
            if metric == .distance, !Units.usesMetric {
                hours = hours.map { TimedValue(date: $0.date, value: Units.distance($0.value, usesMetric: false)) }
                unit = Units.miles
            }
            return hours.isEmpty ? nil : .hourly(hours, unit: unit, decimals: metric.decimals)
        case .vital where kind == .bloodPressure:
            let readings = BloodPressure.readings(systolic: try await source.daily(.bloodPressureSystolic, days: period.days),
                                                  diastolic: try await source.daily(.bloodPressureDiastolic, days: period.days))
            return readings.isEmpty ? nil : .bloodPressure(readings.reversed())
        case .vital:
            guard kind == .heartRate else { return nil }
            let interval = DateInterval(start: day, end: min(.now, calendar.dayStart(byAdding: 1, to: day)))
            let values = try await source.heartRate(in: interval)
            return values.isEmpty ? nil : .heartRate(values)
        case .sleep:
            var builder = SnapshotBuilder.forDay(day, source: source, calendar: calendar)
            builder.goals = goals
            // The card's night: the shown day's, or yesterday's until it arrives.
            let nights = try await source.sleepNights(days: 2)
            let yesterday = calendar.dayStart(byAdding: -1, to: day)
            let shown: (night: SleepNight, title: String, index: Int)
            if let night = nights.last(where: { $0.wakeDay == day && $0.asleep > 0 }) {
                shown = (night, builder.lastNightLabel, 1)
            } else if let night = nights.last(where: { $0.wakeDay == yesterday && $0.asleep > 0 }) {
                shown = (night, builder.yesterdayLabel, 0)
            } else {
                return nil
            }
            let debts = try await builder.sleepDebt(2)
            let debt = debts.flatMap { $0.indices.contains(shown.index) ? $0[shown.index].debt : nil } ?? 0
            let vitals = try await source.overnight(days: 2).last { $0.wakeDay == shown.night.wakeDay }
            return .sleep(shown.night, title: shown.title, bedtime: vitals?.bedtime, wakeTime: vitals?.wakeTime, debt: debt)
        case .training:
            guard [.lastWorkout, .weeklyTraining, .sports].contains(kind) else { return nil }
            let workouts = try await source.workouts(days: period.days)
            return workouts.isEmpty ? nil : .workouts(workouts)
        case .score:
            let builder = SnapshotBuilder.forDay(day, source: source, calendar: calendar)
            switch kind {
            case .recovery:
                // The same night the card shows: today's, or yesterday's until today's arrives.
                let days = try await builder.scores.recoveryDays(2)
                let checks = (days.last?.hasData == true ? days.last : days.first)?.checks ?? []
                return checks.isEmpty ? nil : .recovery(checks)
            case .resources:
                return try await builder.resourcesContributions().map {
                    .resources(midnight: $0.midnight, now: $0.now, amounts: $0.amounts, nowLabel: builder.nowLabel)
                }
            default:
                return nil
            }
        }
    }
}
