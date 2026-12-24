import Foundation
import GradaDomain

nonisolated extension HealthProfile {
    public static func load(from source: HealthDataSource) async throws -> HealthProfile {
        let age = try await source.age()
        let highest = try await source.highestHeartRate(days: 365)
        let maxHeartRate = Resources.maxHeartRate(age: age, highestRecorded: highest)
        // With an age, the recorded value is the source only when it raised the formula's value (#241).
        let fromFormula = Resources.maxHeartRate(age: age, highestRecorded: nil)
        return HealthProfile(
            age: age,
            sex: try await source.biologicalSex(),
            maxHeartRate: maxHeartRate,
            maxHeartRateSource: maxHeartRate == nil ? nil : (maxHeartRate == fromFormula ? .age : .highestRecorded),
            restingHeartRate: Baseline.average(try await source.daily(.restingHeartRate, days: 8).compactMap(\.value)),
            sleepNeed: try await DailyScores(source: source, now: .now, goals: GoalHistory()).personalSleepNeed()
        )
    }
}
