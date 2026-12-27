import Foundation
import SwiftData
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// Records whether each read reached it on the main thread, then forwards to `base` (#117).
private final class ThreadProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [Bool] = []
    func record() { lock.withLock { calls.append(Thread.isMainThread) } }
    var mainThreadCalls: Int { lock.withLock { calls.filter { $0 }.count } }
    var count: Int { lock.withLock { calls.count } }
}

private struct ProbedSource: HealthDataSource {
    let base: HealthDataSource
    let probe: ThreadProbe

    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { probe.record(); return try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { probe.record(); return try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { probe.record(); return try await base.highestHeartRate(days: days) }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { probe.record(); return try await base.daily(metric, days: days) }
    func standHours(days: Int) async throws -> [DayValue] { probe.record(); return try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { probe.record(); return try await base.overnight(days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { probe.record(); return try await base.sleepNights(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { probe.record(); return try await base.workouts(days: days) }
    func workoutDetail(_ workout: WorkoutSummary) async throws -> WorkoutDetail { try await base.workoutDetail(workout) }
    @MainActor func providesProfile() -> (age: Bool, sex: Bool) { base.providesProfile() }
}

extension HealthStoreWriter {
    func runsOnMainThread() -> Bool { Thread.isMainThread }
}

@MainActor
struct BackgroundStoreTests {
    private let container: ModelContainer
    private let importer: HealthImporter
    private let calendar = Calendar.current

    init() throws {
        container = try ModelStores.makeInMemoryContainer()
        importer = HealthImporter(sources: [], fitFiles: try .inMemory(), container: container)
    }

    private func steps(_ value: Double) -> HealthBatch {
        let today = calendar.startOfDay(for: .now)
        var batch = HealthBatch(days: DateInterval(start: today, end: calendar.date(byAdding: .day, value: 1, to: today)!))
        batch.daily[.steps] = [DayValue(day: today, value: value)]
        return batch
    }

    /// The main context isn't told to refresh: a row saved on the writer's context must show up in it by itself,
    /// which is what lets the stores follow changes made elsewhere.
    @Test func mainContextSeesBackgroundSaves() async throws {
        let main = container.mainContext
        #expect(try main.fetchCount(FetchDescriptor<DaySummary>()) == 0)
        let revision = importer.revision
        try await importer.save(steps(4000), from: "appleHealth")
        #expect(importer.revision == revision + 1)
        #expect(try main.fetch(FetchDescriptor<DaySummary>()).map(\.steps) == [4000])
        try await importer.save(steps(5000), from: "appleHealth")
        #expect(try main.fetch(FetchDescriptor<DaySummary>()).map(\.steps) == [5000])
    }

    /// A workout corrected at its source is updated in full and stays one, also when its start moves to another day (#339).
    @Test func aCorrectedWorkoutIsUpdatedInFull() async throws {
        let today = calendar.startOfDay(for: .now), yesterday = calendar.dayStart(byAdding: -1, to: today)
        func batch(_ day: Date, _ workouts: [WorkoutSummary]) -> HealthBatch {
            HealthBatch(days: DateInterval(start: day, end: calendar.dayStart(byAdding: 1, to: day)), workouts: workouts)
        }
        try await importer.save(batch(today, [WorkoutSummary(id: "w1", start: today + 3600, duration: 1800, symbol: "figure.walk", energyKcal: 100,
                                                             averageHeartRate: 90, origin: "Watch", activityType: 52)]), from: "appleHealth")
        let corrected = WorkoutSummary(id: "w1", start: yesterday + 7200, duration: 2400, symbol: "figure.run", energyKcal: 300,
                                       averageHeartRate: nil, origin: "Phone", activityType: 37)
        // Whichever of the two days is saved first.
        try await importer.save(batch(yesterday, [corrected]), from: "appleHealth")
        #expect(try container.mainContext.fetch(FetchDescriptor<WorkoutRecord>()).map(\.summary) == [corrected])
        try await importer.save(batch(today, []), from: "appleHealth")
        #expect(try container.mainContext.fetch(FetchDescriptor<WorkoutRecord>()).map(\.summary) == [corrected])
    }

    /// A metric missing from all of a batch is cleared too (#339).
    @Test func aMetricTheSourceNoLongerHasIsCleared() async throws {
        var both = steps(4000)
        both.daily[.oxygenSaturation] = [DayValue(day: both.days.start, value: 96)]
        try await importer.save(both, from: "garminConnect")
        try await importer.save(steps(4000), from: "garminConnect")
        #expect(try container.mainContext.fetch(FetchDescriptor<DaySummary>()).map(\.oxygenSaturation) == [nil])
    }

    /// Most refreshes read back what's stored; those mustn't make every screen, widget and notification rebuild (#268).
    @Test func savingWhatsStoredChangesNothing() async throws {
        #expect(try await importer.save(steps(4000), from: "appleHealth"))
        let revision = importer.revision
        #expect(try await importer.save(steps(4000), from: "appleHealth") == false)
        // Apple Health may add the same samples up in another order.
        #expect(try await importer.save(steps(4000.000_000_001), from: "appleHealth") == false)
        #expect(try await importer.save(HealthBatch(days: steps(0).days), from: "other") == false)
        #expect(importer.revision == revision)

        #expect(try await importer.save(steps(4001), from: "appleHealth"))
        #expect(importer.revision == revision + 1)
    }

    /// A new workout and one deleted from the source each change the store, as does a duplicate row removed.
    @Test func insertsAndDeletesAreChanges() async throws {
        let today = calendar.startOfDay(for: .now)
        var batch = HealthBatch(days: steps(0).days)
        batch.workouts = [WorkoutSummary(id: "w1", start: today.addingTimeInterval(3600), duration: 1800, storedName: "Walk",
                                         symbol: "figure.walk", energyKcal: nil, averageHeartRate: nil, activityType: 52)]
        #expect(try await importer.save(batch, from: "appleHealth"))
        #expect(try await importer.save(batch, from: "appleHealth") == false)
        #expect(try await importer.save(HealthBatch(days: batch.days), from: "appleHealth"))

        #expect(try await importer.save(steps(4000), from: "appleHealth"))
        let main = container.mainContext
        main.insert(DaySummary(day: today, dayKey: DayKey.make(today, calendar: calendar), source: "appleHealth"))
        try main.save()
        #expect(try await importer.save(steps(4000), from: "appleHealth"))
        #expect(try main.fetchCount(FetchDescriptor<DaySummary>()) == 1)
    }

    @Test func importSavesRunOffTheMainThread() async throws {
        #expect(await importer.withWriter { await $0.runsOnMainThread() } == false)
    }

    @Test func homeCardsReadAndScoreOffTheMainThread() async throws {
        try await importer.save(steps(4000), from: "appleHealth")
        let probe = ThreadProbe()
        let source = ProbedSource(base: StoredHealthData(container: container), probe: probe)
        let model = HomeModel(source: source)
        await model.reload([CardID(kind: .steps), CardID(kind: .recovery), CardID(kind: .sleepScore)], goals: GoalHistory())
        #expect(probe.count > 0)
        #expect(probe.mainThreadCalls == 0)
        #expect(model.snapshots[CardID(kind: .steps)] != nil)
    }

    @Test func calendarReadsAndRatesOffTheMainThread() async throws {
        try await importer.save(steps(4000), from: "appleHealth")
        let probe = ThreadProbe()
        let model = CalendarModel(source: ProbedSource(base: StoredHealthData(container: container), probe: probe))
        await model.load(.recovery, goals: GoalHistory())
        #expect(probe.count > 0)
        #expect(probe.mainThreadCalls == 0, "load")
        let day = await model.snapshots(for: .now.addingTimeInterval(-86_400), cards: [CardID(kind: .steps)], goals: GoalHistory())
        #expect(probe.count > 0)
        #expect(probe.mainThreadCalls == 0)
        #expect(day[.steps] != nil)
    }
}
