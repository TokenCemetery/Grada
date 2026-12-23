import Foundation
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain

/// Sample data awake all day at a heart rate the test sets, counting heart rate reads.
private final class LiveHeartRateSource: HealthDataSource, @unchecked Sendable {
    private let base = SampleDataSource()
    private let lock = NSLock()
    private var _bpm = 72.0
    private var _reads = 0

    var bpm: Double {
        get { lock.withLock { _bpm } }
        set { lock.withLock { _bpm = newValue } }
    }
    var reads: Int { lock.withLock { _reads } }

    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        let bpm = lock.withLock { _reads += 1; return _bpm }
        return stride(from: interval.start, to: interval.end, by: 300).map { TimedValue(date: $0, value: bpm) }
    }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { [] }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { try await base.highestHeartRate(days: days) }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { try await base.daily(metric, days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func workoutDetail(_ workout: WorkoutSummary) async throws -> WorkoutDetail { try await base.workoutDetail(workout) }
    @MainActor func providesProfile() -> (age: Bool, sex: Bool) { base.providesProfile() }
}

@MainActor
struct HomeModelTests {
    private let cards = [
        CardID(kind: .steps), CardID(kind: .sleepNeed), CardID(kind: .recovery), CardID(kind: .steps, variant: .week),
    ]

    @Test func reloadBuildsASnapshotForEveryPlacedCard() async {
        let model = HomeModel(source: SampleDataSource())
        #expect(model.snapshots.isEmpty)
        await model.reload(cards, goals: GoalHistory())
        #expect(Set(model.snapshots.keys) == Set(cards))
    }

    @Test func reloadOnlyBuildsPlacedCards() async {
        let model = HomeModel(source: SampleDataSource())
        await model.reload([CardID(kind: .steps)], goals: GoalHistory())
        #expect(Set(model.snapshots.keys) == [CardID(kind: .steps)])
    }

    @Test func reloadWithoutCardsLeavesNoSnapshots() async {
        let model = HomeModel(source: SampleDataSource())
        await model.reload([], goals: GoalHistory())
        #expect(model.snapshots.isEmpty)
    }

    @Test func reloadUsesTheGoalsInEffect() async {
        let model = HomeModel(source: SampleDataSource())
        let today = Calendar.current.startOfDay(for: .now)
        let goals = GoalHistory([GoalEntry(metric: .steps, value: 9_000, effectiveFrom: today, reason: .edit)])
        await model.reload([CardID(kind: .steps)], goals: goals)
        let withGoal = model.snapshots[CardID(kind: .steps)]
        await model.reload([CardID(kind: .steps)], goals: GoalHistory())
        #expect(withGoal != nil)
        #expect(withGoal?.comparison != model.snapshots[CardID(kind: .steps)]?.comparison)
    }

    /// A reload that started first but finishes last doesn't overwrite the newer one's snapshot (#168).
    @Test func laterReloadWins() async {
        let steps = CardID(kind: .steps)
        let today = Calendar.current.startOfDay(for: .now)
        let goals = GoalHistory([GoalEntry(metric: .steps, value: 9_000, effectiveFrom: today, reason: .edit)])
        let model = HomeModel(source: SampleDataSource())
        let first = Task { await model.reload([steps], goals: goals) }
        await Task.yield()
        await model.reload([steps], goals: GoalHistory())
        await first.value

        let expected = HomeModel(source: SampleDataSource())
        await expected.reload([steps], goals: GoalHistory())
        #expect(model.snapshots[steps]?.comparison == expected.snapshots[steps]?.comparison)
    }

    /// New heart rate can arrive without a reload; a detail screen that read it brings every Home card up to date (#305).
    @Test func newerDetailReloadsHome() async throws {
        let source = LiveHeartRateSource()
        let model = HomeModel(source: source)
        let heartRate = CardID(kind: .heartRate), dayIntensity = CardID(kind: .dayIntensity, variant: .week)
        await model.reload([heartRate, dayIntensity], goals: GoalHistory())
        let old = try #require(model.snapshots[heartRate]?.value)
        let oldIntensity = try #require(model.snapshots[dayIntensity]?.value)

        source.bpm = 150
        let newer = try await SnapshotBuilder(source: source).snapshot(for: .heartRate)
        await model.reloadIfOutdated(.heartRate, shown: newer, on: .now, goals: GoalHistory())
        #expect(model.snapshots[heartRate]?.value == newer.value)
        #expect(newer.value != old)
        #expect(model.snapshots[dayIntensity]?.value != oldIntensity, "The other cards follow")

        // Day Intensity's only card is a 7-day one that shows today, so it's compared too.
        source.bpm = 72
        let newerIntensity = try await SnapshotBuilder(source: source).snapshot(for: .dayIntensity)
        await model.reloadIfOutdated(.dayIntensity, shown: newerIntensity, on: .now, goals: GoalHistory())
        #expect(model.snapshots[dayIntensity]?.value == newerIntensity.value)
        #expect(model.snapshots[heartRate]?.value == old)
    }

    /// Nothing is read again while Home agrees, for a past day, or for a card Home has only as a 7-day one (#305).
    @Test func detailLeavesHomeAloneUnlessItIsOutdated() async throws {
        let source = LiveHeartRateSource()
        let model = HomeModel(source: source)
        await model.reload([CardID(kind: .heartRate), CardID(kind: .steps, variant: .week)], goals: GoalHistory())
        let reads = source.reads

        let same = try #require(model.snapshots[CardID(kind: .heartRate)])
        await model.reloadIfOutdated(.heartRate, shown: same, on: .now, goals: GoalHistory())
        #expect(source.reads == reads, "Same value")

        let other = CardSnapshot(period: "Today", value: "1")
        await model.reloadIfOutdated(.heartRate, shown: other, on: .now.addingTimeInterval(-86_400), goals: GoalHistory())
        #expect(source.reads == reads, "Past day")
        await model.reloadIfOutdated(.steps, shown: other, on: .now, goals: GoalHistory())
        #expect(source.reads == reads, "7-day card")
        await model.reloadIfOutdated(.strain, shown: other, on: .now, goals: GoalHistory())
        #expect(source.reads == reads, "Not on Home")

        await model.reloadIfOutdated(.heartRate, shown: other, on: .now, goals: GoalHistory())
        #expect(source.reads > reads)
    }
}
