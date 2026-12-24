import Foundation
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// Workouts at noon, each given as days before today and minutes.
private struct FixedWorkoutsSource: HealthDataSource {
    let entries: [(daysAgo: Int, minutes: Double)]

    func workouts(days: Int) async throws -> [WorkoutSummary] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        return entries.filter { $0.daysAgo < days }.enumerated().map { index, entry in
            let day = calendar.dayStart(byAdding: -entry.daysAgo, to: today)
            return WorkoutSummary(id: "\(index)", start: calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)!,
                                  duration: entry.minutes * 60, storedName: "Run", symbol: "figure.run",
                                  energyKcal: nil, averageHeartRate: nil)
        }
    }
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

/// Training Volume's 28-day variant (#308).
@MainActor
struct TrainingVolumeTests {
    private func snapshot(_ entries: [(daysAgo: Int, minutes: Double)]) async throws -> CardSnapshot {
        try await SnapshotBuilder(source: FixedWorkoutsSource(entries: entries)).snapshot(for: .weeklyTraining, variant: .fourWeeks)
    }

    @Test func savedCardsKeepShowingSevenDays() {
        for raw in ["", "current"] {
            let card = HomeCard(kindRawValue: "weeklyTraining", position: 0, variantRawValue: raw)
            #expect(card.cardID == CardID(kind: .weeklyTraining, variant: .week))
        }
        let month = HomeCard(CardID(kind: .weeklyTraining, variant: .fourWeeks), position: 0)
        #expect(month.cardID?.variant == .fourWeeks)
    }

    /// 27 days ago is the first of the last 28 days, 28 the last of the days before, 55 their first and 56 outside.
    @Test func periodsMeetWithoutOverlapping() async throws {
        let snapshot = try await snapshot([(0, 30), (27, 60), (28, 20), (55, 40), (56, 500)])
        #expect(snapshot.period == "Last 28 days")
        #expect(snapshot.value == "1h 30m")
        #expect(snapshot.comparison == "30m more than the 28 days before")
        #expect(snapshot.rating == nil)
        guard case .cumulative(let current, let previous?) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
        #expect(current == [Double](repeating: 60, count: 27) + [90])
        #expect(previous == [Double](repeating: 40, count: 27) + [60])
    }

    @Test func lessAndTheSame() async throws {
        #expect(try await snapshot([(3, 60), (30, 162)]).comparison == "1h 42m less than the 28 days before")
        #expect(try await snapshot([(3, 60.2), (30, 60)]).comparison == "Same as the 28 days before")
    }

    @Test func noEarlierWorkoutsLeavesOutTheComparison() async throws {
        let snapshot = try await snapshot([(3, 60)])
        #expect(snapshot.comparison == nil)
        guard case .cumulative(_, nil) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
    }

    @Test func onlyEarlierWorkoutsStillCompares() async throws {
        let snapshot = try await snapshot([(40, 60)])
        #expect(snapshot.value == "0m")
        #expect(snapshot.comparison == "1h 00m less than the 28 days before")
    }

    @Test func noWorkoutsIsNoData() async throws {
        #expect(try await snapshot([]).value == nil)
        #expect(try await snapshot([(56, 60)]).value == nil)
    }
}
