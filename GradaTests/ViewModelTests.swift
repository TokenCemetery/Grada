import Foundation
import os
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain

private struct ReadFailed: Error {}

/// Sample data for a woman with a cycle started six days ago, whose reads fail when the test says so.
private final class FailingSource: HealthDataSource, @unchecked Sendable {
    enum Read: Hashable {
        case daily(QuantityMetric), hourly, origins, hrvSources, overnight, menstrualFlow, intake
    }
    private struct State {
        var failing: Set<Read> = []
        var error: any Error = ReadFailed()
        var bpm: Double?
    }

    private let base = SampleDataSource()
    private let state = OSAllocatedUnfairLock(initialState: State())

    func fail(_ reads: Set<Read>, with error: any Error = ReadFailed()) {
        state.withLock { ($0.failing, $0.error) = (reads, error) }
    }
    func setHeartRate(_ bpm: Double) { state.withLock { $0.bpm = bpm } }

    private func check(_ read: Read) throws {
        try state.withLock { if $0.failing.contains(read) { throw $0.error } }
    }

    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        try check(.daily(metric))
        return try await base.daily(metric, days: days)
    }
    func hourly(_ metric: QuantityMetric, on day: Date) async throws -> [TimedValue] {
        try check(.hourly)
        return try await base.hourly(metric, on: day)
    }
    func origins() async throws -> [DataKind: [DataOrigin]] {
        try check(.origins)
        return try await base.origins()
    }
    func overnightHRVSources(days: Int) async throws -> [NightSource?] {
        try check(.hrvSources)
        return Array(repeating: NightSource(connection: "watch", origins: ["Watch"]), count: days)
    }
    func overnight(days: Int) async throws -> [OvernightVitals] {
        try check(.overnight)
        return try await base.overnight(days: days)
    }
    func menstrualFlow(days: Int) async throws -> [FlowDay] {
        try check(.menstrualFlow)
        let calendar = Calendar.current
        let start = calendar.dayStart(byAdding: -6, to: calendar.startOfDay(for: .now))
        return [FlowDay(day: start, flow: .medium, isCycleStart: true, origin: nil)]
    }
    func intake(_ intake: Intake, on day: Date) async throws -> Double? {
        try check(.intake)
        return try await base.intake(intake, on: day)
    }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        guard let bpm = state.withLock({ $0.bpm }) else { return try await base.heartRate(in: interval) }
        return stride(from: interval.start, to: interval.end, by: 300).map { TimedValue(date: $0, value: bpm) }
    }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { .female }
    func highestHeartRate(days: Int) async throws -> Double? { try await base.highestHeartRate(days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func workoutDetail(_ workout: WorkoutSummary) async throws -> WorkoutDetail { try await base.workoutDetail(workout) }
}

@MainActor
struct MetricDetailViewModelTests {
    private let source = FailingSource()
    private let stores: DataStores
    private let home: HomeModel

    init() throws {
        stores = try DataStores.inMemory()
        home = HomeModel(source: source)
    }

    private func model(_ kind: CardKind) -> MetricDetailViewModel {
        MetricDetailViewModel(route: MetricRoute(kind: kind, day: nil), source: source, goals: stores.goalStore(source: source),
                              homeModel: home)
    }

    @Test func loadsEverySection() async {
        let model = model(.recovery)
        #expect(model.snapshot.value == nil && !model.snapshot.isFailed, "Loading at first")
        await model.load()
        await model.loadPeriod()
        #expect(model.snapshot.value?.value != nil)
        #expect(model.trend.value??.points.count == TrendPeriod.month.days)
        #expect(model.breakdown.value??.title == model.breakdownTitle)
        #expect(model.origins.value??.isEmpty == false)
        #expect(model.hrvSources.value??.baselineNights == SnapshotBuilder.baselineNights)
    }

    /// Each section fails on its own, and the next load recovers it.
    @Test func failedReadsLeaveTheOtherSections() async {
        let model = model(.steps)
        source.fail([.daily(.steps)])
        await model.load()
        await model.loadPeriod()
        #expect(model.snapshot.isFailed && model.trend.isFailed)
        #expect(model.origins.value??.isEmpty == false)
        #expect(model.breakdown.value ?? nil != nil)

        source.fail([.origins, .hourly])
        await model.load()
        await model.loadPeriod()
        #expect(model.snapshot.value != nil && (model.trend.value ?? nil) != nil)
        #expect(model.origins.isFailed && model.breakdown.isFailed)
        #expect(model.breakdownTitle == Breakdown.hourly([], unit: "", decimals: 0).title)
    }

    @Test func failedExtraTrendsAndHRVSources() async {
        let bloodPressure = model(.bloodPressure)
        source.fail([.daily(.bloodPressureDiastolic), .hrvSources])
        await bloodPressure.loadPeriod()
        #expect(bloodPressure.trend.value != nil)
        #expect(bloodPressure.extraTrends.isFailed && bloodPressure.breakdown.isFailed)

        let recovery = model(.recovery)
        await recovery.load()
        #expect(recovery.snapshot.value != nil && recovery.hrvSources.isFailed)
    }

    /// A cancelled read says nothing about the data, so what shows stays.
    @Test func cancelledReadsKeepWhatShows() async {
        let model = model(.steps)
        await model.load()
        await model.loadPeriod()
        source.fail([.daily(.steps), .origins, .hourly], with: CancellationError())
        await model.load()
        await model.loadPeriod()
        #expect(model.snapshot.value != nil && (model.trend.value ?? nil) != nil)
        #expect(model.origins.value != nil && model.breakdown.value != nil)
    }

    @Test func periodReloadsTheTrendAndTheLatestWins() async {
        let model = model(.steps)
        let first = Task { await model.loadPeriod() }
        await Task.yield()
        model.period = .week
        await model.loadPeriod()
        await first.value
        #expect(model.trend.value??.points.count == TrendPeriod.week.days)
    }

    /// Heart rate newer than Home's cards reloads them (#268).
    @Test func newerDataReloadsHome() async throws {
        let card = CardID(kind: .heartRate)
        source.setHeartRate(72)
        await home.reload([card], goals: GoalHistory())
        let old = try #require(home.snapshots[card]?.value)
        source.setHeartRate(150)
        let model = model(.heartRate)
        await model.load()
        for _ in 0..<500 where home.snapshots[card]?.value == old { try await Task.sleep(for: .milliseconds(10)) }
        #expect(home.snapshots[card]?.value == model.snapshot.value?.value)
        #expect(home.snapshots[card]?.value != old)
    }
}

/// On past days only: loading today's reports saves the day's plan in the app's own settings.
@MainActor
struct JournalViewModelTests {
    private let source = FailingSource()
    private let journal: JournalStore
    private let model: JournalViewModel
    private let past = Calendar.current.dayStart(byAdding: -3, to: Calendar.current.startOfDay(for: .now))

    init() throws {
        let stores = try DataStores.inMemory()
        journal = stores.journalStore()
        model = JournalViewModel(source: source, goals: stores.goalStore(source: source), journal: journal, imports: NoHealthImports())
        model.day = past
    }

    private func finishLoads() async {
        for load in model.loads.values { await load.value }
    }

    /// The sections `event` started a load for.
    private func reloaded(by event: () -> Void) -> Set<JournalViewModel.Section> {
        let before = model.loads
        event()
        return Set(JournalViewModel.Section.allCases.filter { model.loads[$0] != before[$0] })
    }

    @Test func loadsTheShownDay() async {
        #expect(model.loads.isEmpty, "Nothing before the screen appears")
        model.appeared()
        await finishLoads()
        #expect(model.morning.value?.hasData == true && model.evening.value?.hasData == true)
        #expect(model.hasShownDaysReports && !model.morningIsStale && !model.eveningIsStale)
        #expect(model.nights.value?.isEmpty == false)
        #expect(model.cycleDay.value == .some(4))
        #expect(model.suggestions.value != nil)
    }

    @Test func failedReadsLeaveTheOtherSections() async {
        source.fail([.daily(.activeEnergy), .menstrualFlow, .intake])
        model.appeared()
        await finishLoads()
        #expect(model.evening.isFailed && model.morning.value?.hasData == true)
        #expect(model.cycleDay.isFailed && model.suggestions.isFailed)
        #expect(model.nights.value != nil)

        source.fail([.overnight])
        model.importsChanged()
        await finishLoads()
        #expect(model.evening.value?.hasData == true, "A failed report isn't kept")
        #expect(model.cycleDay.value != nil)
        #expect(model.nights.isFailed && model.effectCaptions.isEmpty)

        source.fail([])
        model.importsChanged()
        await finishLoads()
        #expect(model.nights.value != nil && model.suggestions.value != nil && model.morning.value?.hasData == true)
    }

    @Test func eachEventReloadsWhatItAffects() async {
        let all = Set(JournalViewModel.Section.allCases)
        #expect(reloaded { model.importsChanged() }.isEmpty, "Hidden")
        #expect(reloaded { model.appeared() } == all)
        #expect(reloaded { model.importsChanged() } == all)
        #expect(reloaded { model.goalsChanged() } == [.reports])
        #expect(reloaded { model.day = Calendar.current.dayStart(byAdding: -1, to: past) } == [.reports, .cycleDay, .suggestions])
        #expect(reloaded { model.day = model.day }.isEmpty, "Same day")

        let dayBefore = Calendar.current.dayStart(byAdding: -1, to: model.day)
        #expect(reloaded { journal.toggle(.illness, on: dayBefore); model.journalChanged() }.isEmpty)
        #expect(reloaded { journal.toggle(.alcohol, on: dayBefore); model.journalChanged() } == [.suggestions])

        model.disappeared()
        let allCancelled = model.loads.values.allSatisfy(\.isCancelled)
        #expect(allCancelled)
        #expect(reloaded { model.goalsChanged() }.isEmpty, "Hidden")
        await finishLoads()
    }

    /// The day before's reports stay while the new day's load; its cycle day and suggestions don't (#257).
    @Test func reloadingKeepsTheReportsShown() async {
        model.appeared()
        await finishLoads()
        model.day = Calendar.current.dayStart(byAdding: -1, to: past)
        #expect(model.morning.value != nil && model.morningIsStale && model.eveningIsStale && !model.hasShownDaysReports)
        #expect(model.cycleDay.value == nil && model.suggestions.value == nil)
        await finishLoads()
        #expect(!model.morningIsStale && model.hasShownDaysReports && model.cycleDay.value == .some(3))
        model.importsChanged()
        #expect(model.cycleDay.value == .some(3) && model.nights.value != nil && !model.morningIsStale)
        await finishLoads()
    }

    /// Yesterday moves on to the new day at midnight; a day someone went back to stays (#160).
    @Test func midnightMovesOnFromYesterday() {
        model.calendarDayChanged()
        #expect(model.day == past)
        model.day = Calendar.current.dayStart(byAdding: -1, to: model.today)
        model.calendarDayChanged()
        #expect(model.day == model.today)
        model.day = past
        model.showToday()
        #expect(model.day == model.today)
    }
}
