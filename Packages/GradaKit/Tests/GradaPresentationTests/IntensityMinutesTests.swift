import Foundation
import Testing
@testable import GradaDomain
@testable import GradaPresentation

struct IntensityMinutesTests {
    private func values(_ heartRates: [Double]) -> [TimedValue] {
        heartRates.enumerated().map { TimedValue(date: Date(timeIntervalSince1970: Double($0.offset) * 300), value: $0.element) }
    }

    /// Resting 60 and max 180: moderate from 108 bpm, vigorous from 132.
    @Test func vigorousCountsDoubleAndLightIsIgnored() {
        let total = IntensityMinutes.total(heartRate: values([100, 107, 108, 131, 132, 170]), restingHeartRate: 60, maxHeartRate: 180)
        #expect(total == 2 * 5 + 2 * 10)
    }

    @Test func noReserveCountsNothing() {
        #expect(IntensityMinutes.total(heartRate: values([150]), restingHeartRate: 180, maxHeartRate: 180) == 0)
    }

    @Test func cardShowsTheLast7DaysAgainstTheTarget() async throws {
        var builder = SnapshotBuilder(source: SampleDataSource())
        let day = builder.calendar.startOfDay(for: builder.now)
        builder.goals = GoalHistory([GoalEntry(metric: .intensityMinutes, value: 60, effectiveFrom: day, reason: .edit)])
        let snapshot = try await builder.snapshot(for: .intensityMinutes)
        #expect(snapshot.period == "Last 7 days")
        let total = try await builder.intensityDays(7).compactMap(\.value).reduce(0, +)
        #expect(snapshot.value == total.formatted(.number.precision(.fractionLength(0))))
        let comparison = try #require(snapshot.comparison)
        #expect(comparison.contains("of 60"))
        #expect(SnapshotBuilder.intensityGoalComparison(60, goal: 60, isLearning: false) == "60 of 60 · Goal reached")

        builder.goals = GoalHistory()
        let unset = try await builder.snapshot(for: .intensityMinutes)
        #expect(unset.value == snapshot.value)
        #expect(unset.comparison == nil && unset.recommendation == nil)
    }

    /// Below the goal the card says what is left, never a negative count; at or above it, that it's reached (#288).
    @Test func goalShortfallReadsAsStepsToGo() {
        #expect(SnapshotBuilder.goalComparison(8_000, goal: 10_000, decimals: 0) == "2,000 to go · goal 10,000")
        #expect(SnapshotBuilder.goalComparison(9_999, goal: 10_000, decimals: 0) == "1 to go · goal 10,000")
        #expect(SnapshotBuilder.goalComparison(9_999.6, goal: 10_000, decimals: 0) == "1 to go · goal 10,000")
        #expect(SnapshotBuilder.goalComparison(9.7, goal: 10, decimals: 1) == "0.3 to go · goal 10.0")
        #expect(SnapshotBuilder.goalComparison(10_000, goal: 10_000, decimals: 0) == "Goal reached")
        #expect(SnapshotBuilder.goalComparison(12_500, goal: 10_000, decimals: 0) == "Goal reached")
        #expect(SnapshotBuilder.learningProgress("8,000", of: "10,000") == "8,000 of 10,000 · Learning")
    }

    /// The card, the walking advice, the check-in and the follow-up give the same steps left for the same total and
    /// goal: the shown goal less the shown total, on either side of a rounding tie (#292).
    @Test(arguments: [(6_250.7, "1,749"), (6_250.4, "1,750"), (6_250.5, "1,750"), (6_251.5, "1,748"), (7_999.6, "1")])
    func stepsLeftAgreeEverywhere(total: Double, left: String) {
        #expect(SnapshotBuilder.goalComparison(total, goal: 8_000, decimals: 0) == "\(left) to go · goal 8,000")
        #expect(Recommendations.steps(today: total, goal: 8_000).reason.hasPrefix("\(left) steps to today's goal"))
        let remaining = GoalProgress.remaining(total, goal: 8_000)
        #expect(remaining.map { $0.formatted(.number.precision(.fractionLength(0))) } == left)
        // The follow-up picks its wording by day; the one with the steps left comes up within a week.
        let missed = (0..<7).map { offset in
            ReportText.steps(goal: 8_000, steps: total, .missed, .yesterday,
                             day: Calendar.current.date(byAdding: .day, value: offset, to: .now)!, calendar: .current)
        }
        #expect(missed.contains { $0.hasPrefix("\(left) steps short") }, "\(missed)")
    }

    /// At or past the goal by the raw total it's reached, and the excess counts from the shown amounts.
    @Test func stepsGoalReachedOnlyAtTheGoal() {
        #expect(SnapshotBuilder.goalComparison(8_000, goal: 8_000, decimals: 0) == "Goal reached")
        #expect(Recommendations.steps(today: 8_000.4, goal: 8_000).reason == "8,000 steps today, right on your goal.")
        #expect(Recommendations.steps(today: 8_250.7, goal: 8_000).reason == "8,251 steps today, 251 over your goal of 8,000.")
        #expect(Recommendations.steps(today: 7_999.6, goal: 8_000).text == "Walk about 1 more minute")
        #expect(GoalProgress.remaining(9.96, goal: 10, decimals: 1) == 0.1, "Shows 10.0, still a tenth to go")
        #expect(SnapshotBuilder.goalComparison(149.7, goal: 150, decimals: 0) == "1 to go · goal 150")
        #expect(ReportText.tomorrow(workouts: 0, workoutsGoal: nil, intensityMinutes: 149.7, intensityGoal: 150)
                == "Tomorrow: your week still needs 1 intensity minutes. A good night tonight sets them up.")
    }

    /// A highest recorded heart rate barely above resting isn't used as max; Apple's exercise minutes are (#172).
    @Test func tooLowMaxHeartRateFallsBackToExerciseMinutes() async throws {
        let source = LowMaxSource()
        let minutes = try await SnapshotBuilder(source: source).intensityDays(7).map(\.value)
        #expect(minutes == (try await source.daily(.exerciseMinutes, days: 7)).map(\.value))
    }
}

/// Sample data (resting about 54) with no age and a highest heart rate of 70, too close to resting to set zones.
private struct LowMaxSource: HealthDataSource {
    let base = SampleDataSource()
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { try await base.daily(metric, days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { nil }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { 70 }
}
