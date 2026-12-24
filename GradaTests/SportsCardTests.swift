import Foundation
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// The Sports card: workout time per sport (#309).
@MainActor
struct SportsCardTests {
    private func workout(_ name: String, _ minutes: Double, type: Int? = nil, symbol: String = "figure.run") -> WorkoutSummary {
        WorkoutSummary(id: UUID().uuidString, start: .now, duration: minutes * 60, storedName: name, symbol: symbol,
                       energyKcal: nil, averageHeartRate: nil, activityType: type)
    }

    private func totals(_ workouts: [WorkoutSummary]) -> [String] {
        WorkoutDay.sportTotals(workouts, limit: 4).map { "\($0.name) \(Int($0.minutes))" }
    }

    @Test func longestFirstThenByName() {
        #expect(totals([workout("Walk", 30), workout("Run", 20), workout("Ride", 30), workout("Run", 25)]) == ["Run 45", "Ride 30", "Walk 30"])
    }

    @Test func fourSportsKeepTheirRowsAndAFifthMakesOther() {
        let four = [workout("Run", 50), workout("Ride", 40), workout("Walk", 30), workout("Yoga", 20)]
        #expect(totals(four) == ["Run 50", "Ride 40", "Walk 30", "Yoga 20"])
        #expect(totals(four + [workout("Swim", 10)]) == ["Run 50", "Ride 40", "Walk 30", "Other 30"])
    }

    /// Other stays last even when it's the longest row.
    @Test func otherStaysLast() {
        let sports = ["A", "B", "C", "D", "E", "F"].map { workout($0, 10) }
        #expect(totals(sports) == ["A 10", "B 10", "C 10", "Other 30"])
    }

    /// Stored workouts are named from their type, so names imported in two languages are one sport (#196).
    @Test func oneSportUnderTwoSavedNamesIsOneRow() {
        let stored = [workout("Run", 20, type: 37), workout("Бег", 30, type: 37)].map { WorkoutRecord($0).summary }
        #expect(totals(stored) == ["Run 50"])
    }

    @Test func bothPeriods() async throws {
        #expect(CardKind.sports.variants == [.week, .fourWeeks])
        let builder = SnapshotBuilder(source: SampleDataSource())
        for (variant, days) in [(CardVariant.week, 7), (.fourWeeks, 28)] {
            let snapshot = try await builder.snapshot(for: .sports, variant: variant)
            let seconds = try await SampleDataSource().workouts(days: days).reduce(0) { $0 + $1.duration }
            #expect(snapshot.period == "Last \(days) days · \(DurationText.hoursMinutes(seconds))")
            guard case .sports(let sports) = snapshot.detail else { Issue.record("\(snapshot.detail)"); continue }
            #expect(abs(sports.reduce(0) { $0 + $1.minutes } * 60 - seconds) < 1)
        }
    }

    @Test func noWorkoutsIsNoData() async throws {
        let snapshot = try await SnapshotBuilder(source: NoWorkoutsSource()).snapshot(for: .sports, variant: .fourWeeks)
        #expect(snapshot.value == nil)
        #expect(snapshot.period == "Last 28 days")
    }
}

private struct NoWorkoutsSource: HealthDataSource {
    func workouts(days: Int) async throws -> [WorkoutSummary] { [] }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { [] }
    func standHours(days: Int) async throws -> [DayValue] { [] }
    func overnight(days: Int) async throws -> [OvernightVitals] { [] }
    func sleepNights(days: Int) async throws -> [SleepNight] { [] }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { [] }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { [] }
    func age() async throws -> Int? { nil }
    func biologicalSex() async throws -> BiologicalSex? { nil }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
}
