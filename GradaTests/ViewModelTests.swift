import Foundation
import os
import SwiftData
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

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

/// On past days: today's reports depend on the time the tests run.
@MainActor
struct JournalViewModelTests {
    private let source = FailingSource()
    private let journal: JournalStore
    private let model: JournalViewModel
    private let past = Calendar.current.dayStart(byAdding: -3, to: Calendar.current.startOfDay(for: .now))

    init() throws {
        let stores = try DataStores.inMemory()
        journal = stores.journalStore()
        model = JournalViewModel(source: source, goals: stores.goalStore(source: source), journal: journal,
                                 dayPlans: InMemoryDayPlans(), imports: NoHealthImports())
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

/// Imports whose outcome the test sets, counting what setup and Home ask of them.
private final class FakeImports: HealthImports {
    var access = HealthAccessCheck(canRead: true)
    var result = CalibrationImportResult(foundData: true)
    private(set) var accessChecks = 0
    /// The failed permission requests each calibration import was told about.
    private(set) var calibrationImports: [Set<String>?] = []
    private(set) var backgroundStarts = 0
    private(set) var cacheClears = 0

    let canImport = true
    var historyProgress: Double?
    var historySource: String?
    var hasHistoryTotal = false
    let importing: [HealthSourceName] = []
    let revision = 0

    func authorize() async -> Set<String> { [] }
    func checkHealthAccess() async -> HealthAccessCheck {
        accessChecks += 1
        await Task.yield()
        return access
    }
    func startBackgroundUpdates() async { backgroundStarts += 1 }
    func importHistoryIfNeeded() async {}
    func importRecent(_ reason: RecentImportReason) async {}
    func importForCalibration(afterAuthorization previousFailures: Set<String>?) async -> CalibrationImportResult {
        calibrationImports.append(previousFailures)
        return result
    }
    func importFiles(_ urls: [URL]) async throws -> FITImport { FITImport() }
    func clearReadCache() { cacheClears += 1 }
    func connectionsInUse() -> [HealthSourceConnection] { [] }
    func priorityChanged() {}
    let canReimportAppleHealth = false
    func reimportAppleHealth() async -> Bool { false }
    let garmin: (any GarminConnection)? = nil
    func syncGarmin() async {}
    func disconnectGarmin() {}
#if DEBUG && targetEnvironment(simulator)
    func reimportHistory() async {}
#endif
}

@MainActor
struct OnboardingViewModelTests {
    private let source = FailingSource()
    private let imports = FakeImports()
    private let stores: DataStores
    private let goals: GoalStore
    private let home: HomeStore

    init() throws {
        stores = try DataStores.inMemory()
        goals = stores.goalStore(source: source)
        home = stores.homeStore()
    }

    private func model(first: OnboardingViewModel.Step = .calibration, startCalibration: @escaping () -> Void = {}) -> OnboardingViewModel {
        OnboardingViewModel(first: first, source: source, goals: goals, home: home, imports: imports, startCalibration: startCalibration)
    }

    @Test func setupSavesGoalsAndCards() async throws {
        var starts = 0
        let model = model(first: .welcome) { starts += 1 }
        model.finishWelcome()
        model.finishWelcome()
        #expect(model.path == [.healthAccess], "A second tap doesn't push again")

        async let first: Void = model.checkAccess()
        async let second: Void = model.checkAccess()
        _ = await (first, second)
        #expect(imports.accessChecks == 1 && starts == 1)
        #expect(model.path == [.healthAccess, .calibration])
        #expect(model.outcome == nil && goals.history.isEmpty)

        await model.calibrate()
        #expect(imports.calibrationImports == [[]])
        #expect(model.outcome == .ready && !model.canRetryCalibration)
        #expect(Set(model.goals.keys) == Set(GoalMetric.allCases))

        model.acceptGoals(choosesCards: true)
        #expect(model.path.last == .cards && !goals.history.isEmpty && !model.saveFailed)
        for _ in 0..<100 where imports.backgroundStarts == 0 { await Task.yield() }
        #expect(imports.backgroundStarts == 1)

        await model.checkSummaryData()
        #expect(model.saveCards(.recovery) == .seeded(CardPersona.recovery.topCards(hasSummaryData: true)))
        #expect(home.cards == CardPersona.recovery.cards)
    }

    /// Without anything readable, setup waits for another try or for going on without data.
    @Test func unreadableHealthDataWaits() async {
        imports.access = HealthAccessCheck(canRead: false, failures: ["Apple Health"])
        imports.result = CalibrationImportResult(foundData: true, failedSources: ["Garmin", "Apple Health"])
        var starts = 0
        let model = model(first: .welcome) { starts += 1 }
        model.finishWelcome()
        await model.checkAccess()
        #expect(model.path == [.healthAccess] && model.accessCheck?.canRead == false && starts == 0)
        model.continueWithoutData()
        #expect(model.path.last == .calibration && starts == 1)

        await model.calibrate()
        #expect(model.outcome == .importStopped(["Apple Health", "Garmin"]) && model.canRetryCalibration)
        // A retry asks for access itself.
        imports.result = CalibrationImportResult(foundData: true)
        model.retryCalibration()
        #expect(model.outcome == nil && model.attempt == 1)
        await model.calibrate()
        #expect(imports.calibrationImports == [["Apple Health"], nil])
        #expect(model.outcome == .ready)
    }

    /// The goals that could be worked out show, and a retry reads the rest.
    @Test func failedCalibrationReadCanBeRetried() async {
        source.fail([.daily(.floors)])
        let model = model()
        await model.calibrate()
        #expect(model.calibration.isFailed && model.outcome == .goalsNotRead && model.canRetryCalibration)
        #expect(model.goals[.steps] != nil && model.goals[.floors] == nil)

        source.fail([])
        model.retryCalibration()
        await model.calibrate()
        #expect(model.outcome == .ready && model.goals[.floors] != nil)
        await model.calibrate()
        #expect(imports.calibrationImports.count == 2, "Coming back to the step doesn't import again")
    }

    /// Going back to Apple Health access and on again starts calibration over.
    @Test func reachingCalibrationAgainStartsOver() async {
        let model = model(first: .healthAccess)
        await model.checkAccess()
        await model.calibrate()
        model.path.removeLast()
        await model.checkAccess()
        #expect(model.path == [.calibration] && model.outcome == nil && model.goals.isEmpty)
        await model.calibrate()
        #expect(imports.calibrationImports.count == 2)
    }

    @Test func failedSavesStayOnTheStep() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).store")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        // Only a store that exists opens read-only.
        _ = try ModelContainer(for: ModelStores.schema, configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let container = try ModelContainer(for: ModelStores.schema, configurations: ModelConfiguration(
            url: url, allowsSave: false, cloudKitDatabase: .none))
        let readOnly = DataStores(container: container, sources: [:])
        let model = OnboardingViewModel(first: .calibration, source: source, goals: readOnly.goalStore(source: source),
                                        home: readOnly.homeStore(), imports: imports, startCalibration: {})
        await model.calibrate()
        model.acceptGoals(choosesCards: true)
        #expect(model.saveFailed && model.path.isEmpty)
        for _ in 0..<100 { await Task.yield() }
        #expect(imports.backgroundStarts == 0)

        model.saveFailed = false
        #expect(model.saveCards(.health) == nil)
        #expect(model.saveFailed)
    }

    /// Cards that iCloud brought while setup was running stay.
    @Test func savedCardsAreKept() throws {
        try home.seed(.training)
        let model = model(first: .cards)
        #expect(model.saveCards(.health) == .kept)
        #expect(home.cards == CardPersona.training.cards && !model.saveFailed)
    }

    @Test func goalsAloneFinishWithoutCards() async {
        let model = model()
        await model.calibrate()
        model.acceptGoals(choosesCards: false)
        #expect(model.path.isEmpty && !goals.history.isEmpty)
    }

    @Test func historyImportShowsOnceMeasurable() {
        let model = model()
        #expect(model.historyImport == nil)
        (imports.historyProgress, imports.historySource) = (0.4, "Garmin")
        #expect(model.historyImport == nil, "No total yet")
        imports.hasHistoryTotal = true
        #expect(model.historyImport?.progress == 0.4 && model.historyImport?.source == "Garmin")
        imports.historyProgress = 1
        #expect(model.historyImport == nil)
    }
}

@MainActor
struct HomeModelEventTests {
    private let source = FailingSource()
    private let imports = FakeImports()
    private let home: HomeStore
    private let model: HomeModel
    private let steps = CardID(kind: .steps)
    private let floors = CardID(kind: .floors)
    private let healthStatus = CardID(kind: .healthStatus)

    init() throws {
        let stores = try DataStores.inMemory()
        home = stores.homeStore()
        home.add(steps)
        let goals = stores.goalStore(source: source)
        model = HomeModel(source: source, home: home, goals: goals, imports: imports,
                          healthRefresh: HealthRefresh(importer: nil, goals: goals, source: source))
    }

    /// The cards `event` reloaded.
    private func reloaded(by event: () async -> Void) async -> Set<CardID> {
        let before = model.latestReload
        await event()
        await model.eventWork?.value
        return Set(model.latestReload.filter { before[$0.key] != $0.value }.keys)
    }

    @Test func eachEventReloadsWhatItAffects() async {
        let model = model
        let shown: Set = [healthStatus, steps]
        #expect(await reloaded { await model.appeared(topCards: .initial) } == shown)
        #expect(await reloaded { await model.appeared(topCards: .initial) }.isEmpty, "Once per launch")
        #expect(await reloaded { model.importsChanged() } == shown)
        #expect(await reloaded { model.goalsChanged() } == shown)
        #expect(await reloaded { model.enteredProfileChanged() } == shown)
        #expect(await reloaded { model.timeChanged() } == shown)
        #expect(await reloaded { model.returnedToApp() }.isEmpty, "Reloads only through a new revision or goals")
        #expect(imports.cacheClears == 0)
        #expect(await reloaded { await model.pulledToRefresh() } == shown)
        #expect(imports.cacheClears == 1 && !model.isRefreshing)
    }

    @Test func changedCardsLoadOnlyWhatIsMissing() async {
        let model = model
        await model.appeared(topCards: .initial)
        home.add(floors)
        #expect(await reloaded { model.cardsChanged(from: [steps], to: [steps, floors]) } == [floors])
        #expect(await reloaded { model.cardsChanged(from: [steps, floors], to: [floors, steps]) }.isEmpty, "Reordered")
        #expect(await reloaded { model.cardsChanged(from: [steps], to: [steps, floors]) }.isEmpty, "Loaded already")

        let all = TopCards(rawValue: "healthStatus,overallStatus")
        #expect(await reloaded { model.topCardsChanged(all) } == Set(TopCard.overallStatus.cards))
        #expect(await reloaded { model.topCardsChanged(.initial) }.isEmpty, "Hidden")
        #expect(await reloaded { model.importsChanged() } == [healthStatus, steps, floors], "Not the hidden card's")
    }

    @Test func failedCardSaysSoUntilItLoads() async {
        source.fail([.daily(.steps)])
        await model.appeared(topCards: .initial)
        #expect(model.states[steps]?.isFailed == true && model.snapshots[steps] == nil)
        #expect(model.states[healthStatus]?.value != nil, "The other cards load")

        source.fail([])
        model.importsChanged()
        #expect(model.states[steps]?.isFailed == true, "Stays until the reload ends")
        await model.eventWork?.value
        #expect(model.states[steps]?.value != nil)
    }

    @Test func failedReloadKeepsTheValue() async {
        await model.appeared(topCards: .initial)
        let value = model.snapshots[steps]?.value
        source.fail([.daily(.steps)])
        model.importsChanged()
        await model.eventWork?.value
        #expect(value != nil && model.snapshots[steps]?.value == value)
    }

    /// A cancelled read says nothing about the data.
    @Test func cancelledFirstReadStaysLoading() async {
        source.fail([.daily(.steps)], with: CancellationError())
        await model.appeared(topCards: .initial)
        #expect(model.states[steps] == nil)
    }
}
