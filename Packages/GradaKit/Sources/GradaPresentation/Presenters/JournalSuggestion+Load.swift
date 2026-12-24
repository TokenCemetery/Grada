import Foundation
import GradaDomain

nonisolated extension JournalSuggestion {
    /// The suggestions for `day`. `alcoholDayBefore` is whether Alcohol is logged on the day before, whose night
    /// ended this morning.
    static func load(day: Date, alcoholDayBefore: Bool, source: HealthDataSource,
                     calendar: Calendar) async throws -> [JournalSuggestion] {
        let day = calendar.startOfDay(for: day)
        let asOf = PastDaySource.asOf(day, base: source, calendar: calendar)
        // Health Status's 30 nights of baseline, plus the night itself.
        let days = 31
        var vitals: [Vital] = []
        for (kind, metric) in [(Vital.Kind.hrv, QuantityMetric.hrv), (.restingHeartRate, .restingHeartRate),
                               (.breathing, .respiratoryRate), (.temperature, .wristTemperature)] {
            let series = try await SnapshotBuilder.vitalSeries(metric, days: days, source: asOf)
            // The series ends on `day`; the night that ended that morning is its last value.
            vitals.append(Vital(kind: kind, value: series.last?.value, history: series.dropLast().compactMap(\.value)))
        }
        let periods = try await source.sleepPeriods(in: DateInterval(start: day.addingTimeInterval(-12 * 3600),
                                                                     end: calendar.dayStart(byAdding: 2, to: day)))
        let suggestions = [
            illness(vitals, alcoholDayBefore: alcoholDayBefore),
            nap(periods, day: day, calendar: calendar),
            meditation(try await source.time(in: .mindfulness, on: day)),
            outdoorTime(try await source.time(in: .daylight, on: day)),
            alcohol(try await source.intake(.alcoholicDrinks, on: day)),
            caffeine(try await source.intake(.caffeine, on: day)),
        ]
        return suggestions.compactMap { $0 }
    }
}
