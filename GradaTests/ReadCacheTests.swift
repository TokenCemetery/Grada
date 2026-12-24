import Foundation
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// Counts the reads that reach a source, by method.
nonisolated final class ReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func hit(_ name: String) { lock.withLock { counts[name, default: 0] += 1 } }
    subscript(_ name: String) -> Int { lock.withLock { counts[name, default: 0] } }
    var total: Int { lock.withLock { counts.values.reduce(0, +) } }
}

/// `base`, counting what's read from it.
nonisolated struct CountingSource: HealthDataSource {
    let base: HealthDataSource
    let counter: ReadCounter
    /// Runs while `withDaysLoaded(_:)` is still loading.
    var whileLoading: @Sendable () async throws -> Void = {}

    @concurrent func withDaysLoaded(_ days: Int) async throws -> HealthDataSource { try await whileLoading(); return self }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { counter.hit("heartRate"); return try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { counter.hit("sleepPeriods"); return try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { counter.hit("age"); return try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { counter.hit("biologicalSex"); return try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { counter.hit("highestHeartRate"); return try await base.highestHeartRate(days: days) }
    func highestHeartRate(days: Int, before end: Date) async throws -> Double? { counter.hit("highestHeartRate"); return try await base.highestHeartRate(days: days, before: end) }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { counter.hit("daily"); return try await base.daily(metric, days: days) }
    func standHours(days: Int) async throws -> [DayValue] { counter.hit("standHours"); return try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { counter.hit("overnight"); return try await base.overnight(days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { counter.hit("sleepNights"); return try await base.sleepNights(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { counter.hit("workouts"); return try await base.workouts(days: days) }
    func hourly(_ metric: QuantityMetric, on day: Date) async throws -> [TimedValue] { counter.hit("hourly"); return try await base.hourly(metric, on: day) }
    func workoutDetail(_ workout: WorkoutSummary) async throws -> WorkoutDetail { counter.hit("workoutDetail"); return try await base.workoutDetail(workout) }
    @MainActor func providesProfile() -> (age: Bool, sex: Bool) { base.providesProfile() }
    func time(in activity: TimedActivity, on day: Date) async throws -> TimeInterval? { counter.hit("time"); return try await base.time(in: activity, on: day) }
    func intake(_ intake: Intake, on day: Date) async throws -> Double? { counter.hit("intake"); return try await base.intake(intake, on: day) }
    func heartRateRecovery(days: Int) async throws -> [DayValue] { counter.hit("heartRateRecovery"); return try await base.heartRateRecovery(days: days) }
    func workoutEfforts(days: Int) async throws -> [String: WorkoutEffort] { counter.hit("workoutEfforts"); return try await base.workoutEfforts(days: days) }
    func menstrualFlow(days: Int) async throws -> [FlowDay] { counter.hit("menstrualFlow"); return try await base.menstrualFlow(days: days) }
    func cycleSigns(days: Int) async throws -> [CycleSign] { counter.hit("cycleSigns"); return try await base.cycleSigns(days: days) }
    func latest(_ metric: QuantityMetric) async throws -> Double? { counter.hit("latest"); return try await base.latest(metric) }
}

/// A clock tests move by hand.
nonisolated final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date) { current = start }
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
}

private struct ReadFailed: Error {}

struct ReadCacheTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Noon, so moving by minutes stays on the same day.
    private let noon = Date(timeIntervalSince1970: 1_794_787_200 + 12 * 3600)

    private func cache(_ clock: TestClock) -> ReadCache {
        ReadCache(calendar: calendar, now: { clock.now })
    }

    @Test func repeatedReadIsMadeOnce() async throws {
        let cache = cache(TestClock(noon))
        let first = try await cache.value("a") { 1 }
        let second = try await cache.value("a") { 2 }
        #expect(first == 1 && second == 1)
        #expect(try await cache.value("b") { 3 } == 3, "Other arguments are another read")
        #expect(cache.readCount == 2)
        cache.clear()
        #expect(try await cache.value("a") { 4 } == 4, "A save drops it")
    }

    @Test func failureIsRetried() async throws {
        let cache = cache(TestClock(noon))
        await #expect(throws: ReadFailed.self) { try await cache.value("a") { () async throws -> Int in throw ReadFailed() } }
        #expect(try await cache.value("a") { 1 } == 1, "The next ask reads again")
    }

    @Test func newDayReadsAgain() async throws {
        let clock = TestClock(noon)
        let cache = cache(clock)
        _ = try await cache.value("a") { 1 }
        clock.advance(11 * 3600)
        #expect(try await cache.value("a") { 2 } == 1, "Same day")
        clock.advance(2 * 3600)
        #expect(try await cache.value("a") { 3 } == 3, "After midnight, the last n days are other days")
    }

    @Test func liveReadIsKeptAMinute() async throws {
        let clock = TestClock(noon)
        let cache = cache(clock)
        _ = try await cache.value("a", lifetime: ReadCache.liveLifetime) { 1 }
        clock.advance(ReadCache.liveLifetime - 1)
        #expect(try await cache.value("a", lifetime: ReadCache.liveLifetime) { 2 } == 1)
        clock.advance(2)
        #expect(try await cache.value("a", lifetime: ReadCache.liveLifetime) { 3 } == 3, "New samples show")
    }

    /// One caller giving up doesn't fail another waiting on the same read.
    @Test func cancelledCallerDoesNotFailAnother() async throws {
        let cache = cache(TestClock(noon))
        let (started, startedGo) = AsyncStream.makeStream(of: Void.self)
        let (release, releaseGo) = AsyncStream.makeStream(of: Void.self)
        let first = Task {
            try await cache.value("a") { () async -> Int in
                startedGo.yield()
                for await _ in release { break }
                return 1
            }
        }
        for await _ in started { break }
        let second = Task { try await cache.value("a") { 2 } }
        first.cancel()
        releaseGo.yield()
        #expect(try await second.value == 1)
        #expect(cache.readCount == 1)
    }

    @Test func workoutDetailsAreLimited() async throws {
        let cache = cache(TestClock(noon))
        for index in 0...ReadCache.detailLimit { _ = try await cache.value("d\(index)", isDetail: true) { index } }
        #expect(try await cache.value("d\(ReadCache.detailLimit)", isDetail: true) { -1 } == ReadCache.detailLimit, "The latest stay")
        #expect(try await cache.value("d0", isDetail: true) { -1 } == -1, "The oldest went")
    }

    @Test func profileIsNeverKept() async throws {
        let counter = ReadCounter()
        let source = CachedHealthSource(base: CountingSource(base: SampleDataSource(), counter: counter),
                                        cache: cache(TestClock(noon)))
        _ = try await source.age()
        _ = try await source.age()
        _ = try await source.workoutEfforts(days: 7)
        _ = try await source.workoutEfforts(days: 7)
        #expect(counter["age"] == 2, "Settings › Profile changes it without a save")
        #expect(counter["workoutEfforts"] == 2)
        _ = try await source.sleepNights(days: 7)
        _ = try await source.sleepNights(days: 7)
        #expect(counter["sleepNights"] == 1)
    }

    /// It read the same data over a hundred times (#258).
    @MainActor
    @Test func morningReportReadsEachThingOnce() async throws {
        let suite = "ReadCacheTests.morning"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let counter = ReadCounter()
        let source = CachedHealthSource(base: CountingSource(base: SampleDataSource(), counter: counter), cache: ReadCache())
        let report = try await DailyReport.load(.morning, SnapshotBuilder(source: source),
                                                dayPlans: InMemoryDayPlans(), defaults: defaults)
        #expect(report.hasData && report.focus != nil)
        // Age is read live each time, by design; from 144 reads in all, 30 of them workout details.
        let reads = counter.total - counter["age"]
        #expect(reads <= 40, "Read \(reads) times")
        #expect(counter["workoutDetail"] <= 12, "Each workout once")
    }

    // MARK: Preloaded rows (#336)

    /// Stored steps for `noon`'s day behind a cache, as the app reads them.
    @MainActor
    private struct StoredSteps {
        let stored: StoredHealthData
        let cache: ReadCache
        let writer: HealthStoreWriter
        let day: Date
        var shared: CachedHealthSource { CachedHealthSource(base: stored, cache: cache) }

        init(clock: TestClock, cache: ReadCache, calendar: Calendar) throws {
            let container = try ModelStores.makeInMemoryContainer()
            stored = StoredHealthData(container: container, calendar: calendar, now: { clock.now })
            self.cache = cache
            writer = HealthStoreWriter(modelContainer: container)
            day = calendar.startOfDay(for: clock.now)
        }

        /// Saves and clears the cache, as an import does.
        func importSteps(_ steps: Double) async throws {
            var batch = HealthBatch(days: DateInterval(start: day, end: stored.calendar.dayStart(byAdding: 1, to: day)))
            batch.daily = [.steps: [DayValue(day: day, value: steps)]]
            try await writer.save(batch, from: HealthSourceID.appleHealth, merging: false, calendar: stored.calendar)
            cache.clear()
        }
    }

    @MainActor
    private func storedSteps(_ steps: Double) async throws -> StoredSteps {
        let clock = TestClock(noon)
        let data = try StoredSteps(clock: clock, cache: cache(clock), calendar: calendar)
        try await data.importSteps(steps)
        return data
    }

    private func steps(_ source: HealthDataSource) async throws -> Double? {
        try await source.daily(.steps, days: 8).last?.value
    }

    @MainActor
    @Test func preloadedRowsStayOutOfTheCacheAfterASave() async throws {
        let data = try await storedSteps(8000)
        let preloaded = try await data.shared.withDaysLoaded(8)
        try await data.importSteps(11_000)
        #expect(try await steps(preloaded) == 8000, "Its own rows")
        #expect(try await steps(data.shared) == 11_000, "Not the preloaded rows")
        #expect(try await steps(preloaded) == 8000, "Still its own rows, not the shared value")
    }

    @MainActor
    @Test func preloadedReadsAreSharedUntilASave() async throws {
        let data = try await storedSteps(8000)
        let preloaded = try await data.shared.withDaysLoaded(8)
        #expect(try await steps(preloaded) == 8000)
        #expect(try await steps(data.shared) == 8000)
        #expect(data.cache.readCount == 1, "Shared from the preloaded source")
        _ = try await data.shared.standHours(days: 8)
        _ = try await preloaded.standHours(days: 8)
        #expect(data.cache.readCount == 2, "Shared with the preloaded source")
    }

    /// Live reads don't use the rows, so a report that keeps preloaded ones still shares them after a refresh.
    @MainActor
    @Test func preloadedSourcesShareLiveReadsAfterASave() async throws {
        let counter = ReadCounter()
        let cache = cache(TestClock(noon))
        let shared = CachedHealthSource(base: CountingSource(base: SampleDataSource(), counter: counter), cache: cache)
        let preloaded = try await shared.withDaysLoaded(8)
        cache.clear()
        let interval = DateInterval(start: noon.addingTimeInterval(-3600), end: noon)
        for source in [preloaded, shared] {
            _ = try await source.heartRate(in: interval)
            _ = try await source.sleepPeriods(in: interval)
        }
        #expect(counter["heartRate"] == 1)
        #expect(counter["sleepPeriods"] == 1)
    }

    /// The rows may have been read before the save, so the cache as it was when loading began counts.
    @MainActor
    @Test func saveWhileRowsLoadKeepsThemOutOfTheCache() async throws {
        let data = try await storedSteps(8000)
        let base = CountingSource(base: try await data.stored.withDaysLoaded(8), counter: ReadCounter(),
                                  whileLoading: { try await data.importSteps(11_000) })
        let preloaded = try await CachedHealthSource(base: base, cache: data.cache).withDaysLoaded(8)
        #expect(try await steps(preloaded) == 8000)
        #expect(try await steps(data.shared) == 11_000)
    }

    /// A source may answer a second load from the rows it has, as this one does.
    @MainActor
    @Test func loadingPreloadedRowsAgainKeepsTheirAge() async throws {
        let data = try await storedSteps(8000)
        let base = CountingSource(base: try await data.stored.withDaysLoaded(8), counter: ReadCounter())
        let preloaded = try await CachedHealthSource(base: base, cache: data.cache).withDaysLoaded(8)
        try await data.importSteps(11_000)
        #expect(try await steps(try await preloaded.withDaysLoaded(8)) == 8000)
        #expect(try await steps(data.shared) == 11_000)
    }
}
