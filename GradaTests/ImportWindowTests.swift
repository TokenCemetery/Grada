import Foundation
import SwiftData
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

private extension Trait where Self == TimeLimitTrait {
    /// Only turns a hang into a failure. Keep it long: tests that pass can take minutes on CI, where the whole suite
    /// shares a slow machine.
    static var failsWhenStuck: Self { .timeLimit(.minutes(15)) }
}

@MainActor
struct ImportWindowTests {
    private let calendar = Calendar.current
    private let container: ModelContainer
    private let source = ImportSource()
    private let importer: HealthImporter

    init() throws {
        container = try ModelStores.makeInMemoryContainer()
        importer = HealthImporter(sources: [source], fitFiles: try .inMemory(), container: container)
    }

    private var today: Date { calendar.startOfDay(for: .now) }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
    private func month(_ offset: Int) -> Date {
        calendar.date(byAdding: .month, value: offset, to: calendar.dateInterval(of: .month, for: .now)!.start)!
    }

    private var weekStart: Date { Goals.weekStart(on: .now, calendar: calendar) }
    private func time(_ hour: Int, _ minute: Int, on day: Date) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    /// Last week's steps: four days at a 10,000 goal, two below it, and `lastDay`, which decides a strong week.
    private func lastWeek(lastDay: Double) -> [DayValue] {
        zip(calendar.dayStarts(7, endingOn: calendar.dayStart(byAdding: -1, to: weekStart)),
            [11_000, 11_000, 11_000, 11_000, 9_000, 9_000, lastDay]).map { DayValue(day: $0, value: $1) }
    }

    /// A 10,000 steps goal with one strong week counted and last week's review due.
    private func insertDueGoal() throws -> GoalEntry {
        let entry = GoalEntry(metric: .steps, value: 10_000, effectiveFrom: calendar.dayStart(byAdding: -14, to: weekStart),
                              reason: .edit, review: GoalReview(boundary: calendar.dayStart(byAdding: -7, to: weekStart), strongWeeks: 1))
        container.mainContext.insert(GoalChange(entry))
        try container.mainContext.save()
        return entry
    }

    /// Makes the next import reach all of last week, whatever day the test runs on.
    private func reachLastWeek() {
        source.progress.recentThrough = calendar.dayStart(byAdding: -7, to: weekStart)
    }

    /// A steps goal still learning, and steps for the 14 days it calibrates from.
    private func insertLearningGoal() throws {
        container.mainContext.insert(GoalChange(GoalEntry(metric: .steps, value: 7_500, effectiveFrom: day(-20), reason: .learning)))
        try container.mainContext.save()
        source.pastSteps = (-14 ... -1).map { DayValue(day: day($0), value: $0 < -7 ? 6_000 : 12_000) }
    }

    /// The days the steps goal was calibrated from, nil while it's learning.
    private func calibratedDays(_ reviews: Reviews) -> Int? {
        reviews.entries.first { $0.reason == .calibrated }?.observationCount
    }

    /// Marks the history import done, so none is on its way.
    private func finishHistory() { source.progress.historyDone = true }

    /// Leaves last week's days before `end` to the history import, and the ones from `end` to the recent import.
    /// Recent imports reach further back when the test runs early in the week.
    private func splitLastWeek(at end: Date) {
        source.earliest = calendar.dayStart(byAdding: -7, to: weekStart)
        source.progress.importedFrom = end
        source.progress.recentThrough = end
    }

    private var lastDayOfLastWeek: Date { calendar.dayStart(byAdding: -1, to: weekStart) }

    /// Last week is stored one day short of a strong week, and nothing but its data holds the review any more.
    private func reviewsWithAnUncertainWeek() async throws -> Reviews {
        let reviews = Reviews(container: container, importer: importer, now: time(11, 59, on: weekStart))
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 8_000)
        await importer.importRecent()
        reviews.now = time(9, 0, on: calendar.dayStart(byAdding: 1, to: weekStart))
        return reviews
    }

    /// What one review of last week leaves when it was strong: `due` as it was, streak included, and the raise. A
    /// review that ran too early would have ended the streak and moved the boundary on.
    private func raised(from due: GoalEntry) -> [GoalEntry] {
        [due, GoalEntry(metric: .steps, value: 10_500, effectiveFrom: weekStart, reason: .automatic)]
    }

    /// Returns once the call is waiting: everything here runs on the main actor, which the new task keeps from
    /// resuming the test until `publish()` suspends.
    private func startPublish(_ refresh: HealthRefresh, onReturn: @escaping () -> Void = {}) async -> Task<Void, Never> {
        var call: Task<Void, Never>?
        await withCheckedContinuation { called in
            call = Task {
                called.resume()
                await refresh.publish()
                onReturn()
            }
        }
        return call!
    }

    @Test func calibrationWaitsForTheOldestHistoryAndRecentRefreshAcrossSources() async throws {
        source.earliest = day(-800)
        let other = ImportSource(id: "secondSource")
        other.earliest = day(-400)
        let importer = HealthImporter(sources: [source, other], fitFiles: try .inMemory(), container: container)
        let recent = ImportGate()
        let history = ImportGate()
        source.beforeBatch = { days in
            if days.end == day(1) { await recent.wait() }
        }
        other.beforeBatch = { days in
            if days.start == day(-400) { await history.wait() }
        }
        var finished = false
        let attempt = Task {
            let result = await importer.importForCalibration()
            finished = true
            return result
        }

        await recent.waitForEntry()
        await history.waitForEntry()
        #expect(!finished)
        #expect(importer.hasHistoryTotal)
        #expect(importer.historyProgress.map { $0 > 0 && $0 < 1 } == true)
        #expect(source.progress.historyDone)
        #expect(!other.progress.historyDone)

        let overlap = Task { await importer.importHistoryIfNeeded() }
        history.release()
        await overlap.value
        #expect(!finished)
        recent.release()
        let result = await attempt.value
        #expect(result.foundData)
        #expect(result.failedSources.isEmpty)
        #expect(other.batches.filter { $0.start == day(-400) }.count == 1)
        #expect(other.batches.contains { $0.end == day(1) })
        #expect(importer.historyProgress == nil)
        #expect(!importer.hasImportsLeft)
    }

    @Test func calibrationFailureResumesAtItsCheckpointOnRelaunch() async throws {
        source.earliest = day(-800)
        let recentStart = day(-(HealthImporter.recentDays - 1))
        let checkpoint = try #require(calendar.date(byAdding: .year, value: -1, to: recentStart))
        source.beforeBatch = { days in
            if days.end == checkpoint { throw ImportFailure.expected }
        }

        let stopped = await importer.importForCalibration()
        #expect(stopped.failedSources == [source.name])
        #expect(!importer.hasImportsLeft)
        #expect(source.progress.importedFrom == checkpoint)

        source.beforeBatch = nil
        let relaunched = HealthImporter(sources: [source], fitFiles: try .inMemory(), container: container)
        let resumed = await relaunched.importForCalibration()
        #expect(resumed.failedSources.isEmpty)
        #expect(source.progress.historyDone)
        #expect(source.batches.filter { $0.end == recentStart }.count == 1)
    }

    @Test func emptyCalibrationEndsAndCanFindLateData() async {
        let empty = await importer.importForCalibration()
        #expect(!empty.foundData)
        #expect(empty.failedSources.isEmpty)
        #expect(!source.progress.historyDone)

        source.earliest = day(-10)
        let late = await importer.importForCalibration()
        #expect(late.foundData)
        #expect(late.failedSources.isEmpty)
        #expect(source.progress.historyDone)
    }

    /// Setup's access step: an empty read isn't an error, and a retry finds data allowed since.
    @Test func healthAccessCheckFindsDataOnceReadable() async throws {
        let health = ImportSource(id: HealthSourceID.appleHealth)
        // Another source's data says nothing about Apple Health.
        source.earliest = day(-10)
        let importer = HealthImporter(sources: [health, source], fitFiles: try .inMemory(), container: container)
        let empty = await importer.checkHealthAccess()
        #expect(!empty.canRead)
        #expect(empty.failures.isEmpty)

        health.earliest = day(-10)
        let allowed = await importer.checkHealthAccess()
        #expect(allowed.canRead)
        #expect(health.authorizations == 1)
        #expect(health.batches.isEmpty)
    }

    @Test func healthAccessCheckAsksAgainAfterAFailedRequest() async throws {
        let health = ImportSource(id: HealthSourceID.appleHealth)
        health.earliest = day(-10)
        health.failsAuthorization = true
        let importer = HealthImporter(sources: [health], fitFiles: try .inMemory(), container: container)
        let failed = await importer.checkHealthAccess()
        #expect(!failed.canRead)
        #expect(failed.failures == [health.name])

        health.failsAuthorization = false
        let retried = await importer.checkHealthAccess()
        #expect(retried.canRead)
        #expect(retried.failures.isEmpty)
        #expect(health.authorizations == 2)
    }

    @Test func aFailedRecentRefreshIsReportedEvenWhenHistoryCompletes() async {
        source.earliest = day(-10)
        source.beforeBatch = { days in
            if days.end == day(1) { throw ImportFailure.expected }
        }

        let stopped = await importer.importForCalibration()
        #expect(stopped.failedSources == [source.name])
        #expect(!importer.hasImportsLeft)
        #expect(source.progress.historyDone)

        source.beforeBatch = nil
        let retried = await importer.importForCalibration()
        #expect(retried.failedSources.isEmpty)
        #expect(source.batches.filter { $0.start == day(-10) }.count == 1)
    }

    /// Apple Health reads nothing while access is denied, so history must import once access is allowed (#141).
    @Test func historyImportsOnceDataBecomesReadable() async {
        await importer.importHistoryIfNeeded()
        #expect(source.batches.isEmpty)

        source.earliest = day(-10)
        await importer.importHistoryIfNeeded()
        #expect(source.batches.first?.start == day(-10))
        // Recent days belong to the refresh, so a slow history read can't overwrite newer data for them (#143).
        #expect(source.batches.first?.end == day(-(HealthImporter.recentDays - 1)))
    }

    /// Days between the last refresh and the recent window are re-imported too, as they may have synced late (#142).
    @Test func refreshReachesBackToTheLastImportedDay() async {
        await importer.importRecent()
        #expect(source.batches.last?.start == day(-(HealthImporter.recentDays - 1)))

        source.progress.recentThrough = day(-10)
        await importer.importRecent()
        #expect(source.batches.last?.start == day(-10))
        #expect(source.progress.recentThrough == today)
    }

    /// Past months that fill in after the history import, e.g. from a slow iCloud sync, are imported again once a
    /// day's check sees their totals change; unchanged months and the current month aren't (#191).
    @Test func monthsThatFillInLaterAreImportedAgain() async throws {
        source.earliest = month(-3)
        source.totals = [month(-3): ["steps": 100], month(-2): ["steps": 200]]
        await importer.importHistoryIfNeeded()
        let afterHistory = source.batches.count
        await importer.importRecent()
        // The history import saved each month's totals, so the first check only imports the recent days.
        #expect(source.batches.count == afterHistory + 1)

        source.totals[month(-2)] = ["steps": 5_000]
        source.totals[month(-1)] = ["steps": 300]
        source.totals[month(0)] = ["steps": 9]
        await importer.importRecent()
        // Checked once a day.
        #expect(source.batches.count == afterHistory + 2)

        try await importer.reimportChangedMonths(of: source)
        #expect(source.batches.last == DateInterval(start: month(-2), end: month(0)))
        let afterCheck = source.batches.count
        try await importer.reimportChangedMonths(of: source)
        #expect(source.batches.count == afterCheck)
    }

    /// Installs whose history imported before the check have no saved totals, so their past months import once more,
    /// a year at most per read (#191).
    @Test func monthsWithoutSavedTotalsImportOnce() async throws {
        source.progress.historyDone = true
        source.totals = Dictionary(uniqueKeysWithValues: (1...13).map { (month(-$0), ["steps": Double($0)]) })
        try await importer.reimportChangedMonths(of: source)
        #expect(source.batches == [DateInterval(start: month(-12), end: month(0)), DateInterval(start: month(-13), end: month(-12))])

        try await importer.reimportChangedMonths(of: source)
        #expect(source.batches.count == 2)
    }

    /// Settings › Data Sources › Apple Health imports the whole history again after it was marked done, then the recent
    /// days; with nothing readable it reports failure and stays pending for the next launch (#259).
    @Test func historyImportsAgainOnRequest() async {
        source.earliest = day(-10)
        await importer.importHistoryIfNeeded()
        await importer.importHistoryIfNeeded()
        #expect(source.batches.count == 1)

        #expect(await importer.reimportHistory(of: source))
        #expect(source.batches.suffix(2) == [DateInterval(start: day(-10), end: day(-(HealthImporter.recentDays - 1))),
                                             DateInterval(start: day(-(HealthImporter.recentDays - 1)), end: day(1))])

        source.earliest = nil
        #expect(await importer.reimportHistory(of: source) == false)
        #expect(!importer.hasImportsLeft)
        #expect(source.progress.historyDone == false)
    }

    /// Home names the source while its recent days import, and stops once they're in (#260).
    @Test func recentImportReportsItsSource() async {
        var seen: [HealthSourceName] = []
        source.onBatch = { [importer] in seen = importer.importing }
        await importer.importRecent()
        #expect(seen == [.named(source.name)])
        #expect(importer.importing.isEmpty)
    }

    /// Back in the app soon after an import there's nothing new to find: sources report changes as they come (#268).
    @Test func returningSoonAfterAnImportSkipsIt() async {
        await importer.importRecent(.appReturned)
        #expect(source.batches.count == 1)
        await importer.importRecent(.appReturned)
        #expect(source.batches.count == 1)
        // A source reporting new data and pull to refresh aren't held back.
        await importer.importRecent(.newData)
        #expect(source.batches.count == 2)
        await importer.importRecent(.userRefresh)
        #expect(source.batches.count == 3)

        importer.returnInterval = 0
        await importer.importRecent(.appReturned)
        #expect(source.batches.count == 4)
    }

    /// An import with no screen behind it still closes due weekly reviews, and does so before the report and the
    /// widgets read the goals (#311), mornings included after the week's first day. Sample steps are about 9,000 a day,
    /// so a 30,000 goal is lowered.
    @Test func importsReviewGoalsBeforePublishing() async throws {
        let sample = SampleDataSource()
        let goals = GoalStore(container: container, source: sample)
        let weeksAgo = calendar.dayStart(byAdding: -14, to: Goals.weekStart(on: .now, calendar: calendar))
        container.mainContext.insert(GoalChange(GoalEntry(metric: .steps, value: 30_000, effectiveFrom: weeksAgo, reason: .edit)))
        try container.mainContext.save()
        finishHistory()
        var published: [Double] = []
        let morning = time(0, 30, on: calendar.dayStart(byAdding: 1, to: weekStart))
        let refresh = HealthRefresh(importer: importer, goals: goals, source: sample, onPublish: {
            published.append(goals.history.value(.steps, on: .now) ?? 0)
        }, now: { morning })
        var imports = 0
        refresh.onImport = { imports += 1 }
        source.steps = 4000
        await importer.importRecent()
        #expect(imports == 1)
        let goal = try #require(published.first)
        #expect(published.count == 1)
        #expect(goal > 0 && goal < 30_000)
        // The importer's hook holds it weakly.
        withExtendedLifetime(refresh) {}
    }

    /// A review is final, so on the week's first morning an import leaves it for later: the last day can still grow.
    /// Its 8,000 steps would have ended the streak and kept the goal at 10,000 (#327). From noon the next import
    /// reviews, also when it finds nothing new (#330).
    @Test func importsWaitUntilNoonForTheLastDayOfTheWeek() async throws {
        let due = try insertDueGoal()
        finishHistory()
        let reviews = Reviews(container: container, importer: importer, now: time(11, 59, on: weekStart))
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 8_000)
        await importer.importRecent()
        #expect(reviews.published == [10_000])
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 11_000)
        await importer.importRecent()
        #expect(reviews.published == [10_000, 10_000])
        #expect(reviews.entries == [due], "No review saved")

        reviews.now = time(12, 0, on: weekStart)
        let revision = importer.revision
        await importer.importRecent()
        #expect(importer.revision == revision, "Nothing new")
        #expect(reviews.published == [10_000, 10_000, 10_500])
        #expect(reviews.entries == raised(from: due))
        await importer.importRecent()
        #expect(reviews.published.count == 3)
        #expect(!importer.hasImportsLeft)
    }

    /// An import that changed nothing reviews only if it read its sources: a failed one may have missed data, and a
    /// return soon after an import reads nothing (#330).
    @Test func unchangedImportsReviewOnlyWhenEverySourceWasRead() async throws {
        let due = try insertDueGoal()
        finishHistory()
        let other = ImportSource(id: "secondSource")
        other.progress.historyDone = true
        let importer = HealthImporter(sources: [source, other], fitFiles: try .inMemory(), container: container)
        let reviews = Reviews(container: container, importer: importer, now: time(11, 59, on: weekStart))
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 11_000)
        await importer.importRecent()

        reviews.now = time(12, 0, on: weekStart)
        await importer.importRecent(.appReturned)
        #expect(source.batches.count == 1)
        // From the second day on, nothing else holds the review.
        reviews.now = time(9, 0, on: calendar.dayStart(byAdding: 1, to: weekStart))
        other.beforeBatch = { _ in throw ImportFailure.expected }
        await importer.importRecent()
        #expect(source.batches.count == 2)
        #expect(reviews.entries == [due])
        #expect(reviews.published == [10_000])

        other.beforeBatch = nil
        await importer.importRecent()
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published == [10_000, 10_500])
        #expect(!importer.hasImportsLeft)
    }

    /// The recent days alone don't make a strong week, so they wait for the history that's missing (#329).
    @Test func recentDaysWaitForMissingHistoryBeforeAReview() async throws {
        let due = try insertDueGoal()
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: weekStart))
        splitLastWeek(at: lastDayOfLastWeek)
        source.pastSteps = lastWeek(lastDay: 11_000)
        await importer.importRecent()
        #expect(reviews.entries == [due])
        #expect(reviews.published == [10_000], "New data shows without waiting for the history")
        await reviews.refresh.reviewGoals()
        #expect(reviews.entries == [due], "Midnight waits too")

        await importer.importHistoryIfNeeded()
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published == [10_000, 10_500])
        #expect(!importer.hasImportsLeft)
    }

    /// Connecting a source imports its history, then recent days, which can correct the week's last day (#329).
    @Test func historyWaitsForTheRecentDaysThatFollowBeforeAReview() async throws {
        let due = try insertDueGoal()
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: weekStart))
        splitLastWeek(at: weekStart)
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 8_000)
        source.beforeBatch = { [source] days in
            if days.end == day(1) { source.pastSteps = lastWeek(lastDay: 11_000) }
        }
        await importer.sourceConnected(source)
        #expect(source.batches.count == 2)
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published == [10_000, 10_500])
        #expect(!importer.hasImportsLeft)
    }

    /// The history a connected source imports first leaves out the last 3 days, which the recent import adds (#337).
    @Test func aLearningGoalWaitsForTheRecentDaysThatFollowHistory() async throws {
        try insertLearningGoal()
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: today))
        source.earliest = day(-14)
        var beforeRecentDays: Int?
        source.beforeBatch = { days in
            if days.end == day(1) { beforeRecentDays = calibratedDays(reviews) }
        }
        await importer.sourceConnected(source)
        #expect(source.batches.map(\.end) == [day(-2), day(1)])
        #expect(beforeRecentDays == nil)
        #expect(calibratedDays(reviews) == 14)
    }

    /// A history import that brings data while a calibration reads, and may still run when it's done (#337).
    @Test(.failsWhenStuck, arguments: [false, true])
    func aCalibrationWhoseDataChangedRunsAgain(importEnds: Bool) async throws {
        try insertLearningGoal()
        finishHistory()
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: today))
        // Enough finished days to calibrate from, but not all of them.
        source.progress.recentThrough = day(-8)
        let gate = ImportGate()
        var late: Task<Void, Never>?
        reviews.data.afterNextRead = { [self] in
            source.progress.historyDone = false
            source.progress.importedFrom = day(-8)
            source.earliest = day(-14)
            if !importEnds { source.beforeBatch = { _ in await gate.wait() } }
            late = Task { await importer.importHistoryIfNeeded() }
            if importEnds { await late?.value } else { await gate.waitForEntry() }
        }
        await importer.importRecent()
        if !importEnds {
            #expect(calibratedDays(reviews) == nil)
            gate.release()
            await late?.value
        }
        #expect(calibratedDays(reviews) == 14)
        #expect(!importer.hasImportsLeft)
    }

    /// A history import that fails is tried once, so it doesn't keep a goal learning (#337).
    @Test func aFailedHistoryImportDoesntHoldACalibration() async throws {
        try insertLearningGoal()
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: today))
        source.progress.recentThrough = day(-14)
        source.earliest = day(-400)
        source.beforeBatch = { days in
            if days.end != day(1) { throw ImportFailure.expected }
        }
        await importer.importRecent()
        #expect(calibratedDays(reviews) == nil)
        await importer.importHistoryIfNeeded()
        #expect(calibratedDays(reviews) == 14)
    }

    /// Setup imports before it saves goals, and saves one it couldn't read as learning. Home's first refresh calibrates
    /// it, though it finds no new data.
    @Test func anImportBeforeSetupSavesGoalsDoesntUseUpTheDaysCalibration() async throws {
        finishHistory()
        source.progress.recentThrough = day(-14)
        source.pastSteps = (-14 ... -1).map { DayValue(day: day($0), value: 6_000) }
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: today))
        await importer.importRecent()
        #expect(reviews.entries.isEmpty)
        container.mainContext.insert(GoalChange(GoalEntry(metric: .steps, value: 7_500, effectiveFrom: today, reason: .learning)))
        try container.mainContext.save()
        let revision = importer.revision
        await reviews.refresh.refresh(.newData)
        #expect(importer.revision == revision, "The refresh found nothing new")
        #expect(calibratedDays(reviews) == 14)
    }

    /// History can stay missing for good, such as with Health access denied, so one try is enough to stop waiting
    /// for it (#329).
    @Test(arguments: [false, true], [false, true]) func missingHistoryDoesntBlockReviews(fails: Bool, triedFirst: Bool) async throws {
        let due = try insertDueGoal()
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: weekStart))
        if fails {
            source.earliest = day(-400)
            source.beforeBatch = { days in
                if days.end != day(1) { throw ImportFailure.expected }
            }
        }
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 11_000)
        if triedFirst { await importer.importHistoryIfNeeded() }
        await importer.importRecent()
        if !triedFirst {
            #expect(reviews.entries == [due])
            await importer.importHistoryIfNeeded()
        }
        #expect(!source.progress.historyDone)
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published == (triedFirst ? [10_500] : [10_000, 10_500]))
        #expect(!importer.hasImportsLeft)
    }

    /// At launch history resumes while Home still loads its cards, and can end before Home asks for recent days. The
    /// review waits for those too, but one try is enough here as well (#329).
    @Test(arguments: [false, true]) func historyThatEndsFirstAtLaunchWaitsForRecentDays(recentFails: Bool) async throws {
        let due = try insertDueGoal()
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: weekStart))
        splitLastWeek(at: lastDayOfLastWeek)
        source.pastSteps = lastWeek(lastDay: 11_000)
        source.beforeBatch = { days in
            if recentFails, days.end == day(1) { throw ImportFailure.expected }
        }
        await importer.importHistoryIfNeeded()
        #expect(reviews.entries == [due])
        #expect(reviews.published == [10_000])

        await reviews.refresh.refresh(.newData)
        #expect(!importer.hasImportsLeft)
        if recentFails {
            #expect(reviews.entries != [due], "Reviewed with what there is")
        } else {
            #expect(reviews.entries == raised(from: due))
            #expect(reviews.published == [10_000, 10_500])
        }
    }

    /// Calls that arrive before the first one's import starts share it, and leave nothing counted as running, which
    /// would hold up reviews until the next launch (#329). One that resumes from authorization after that gets its own
    /// import, so how often they publish varies.
    @Test(arguments: [2, 3], [false, true]) func importsAskedForAtOnceAllEnd(calls: Int, authorized: Bool) async throws {
        let due = try insertDueGoal()
        finishHistory()
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: weekStart))
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 11_000)
        let gate = ImportGate()
        if authorized {
            await importer.authorize()
        } else {
            source.beforeAuthorization = { await gate.wait() }
        }
        let imports = (0..<calls).map { _ in Task { await importer.importRecent() } }
        if !authorized {
            await gate.waitForEntry()
            #expect(source.batches.isEmpty)
            gate.release()
        }
        for call in imports { await call.value }
        #expect(!importer.hasImportsLeft)
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published.last == 10_500)

        let published = reviews.published.count
        source.steps = 4_000
        await reviews.refresh.refresh(.userRefresh)
        #expect(!importer.hasImportsLeft)
        #expect(reviews.published.count == published + 1)
        #expect(reviews.published.last == 10_500)
        #expect(reviews.entries == raised(from: due))
    }

    /// A pull to refresh isn't lost to a return to the app that asked just before it, which reads nothing so soon
    /// after an import (#329).
    @Test func importsAskedForAtOnceRunTheMostInsistentOne() async {
        await importer.importRecent()
        #expect(source.batches.count == 1)
        let reasons: [RecentImportReason] = [.appReturned, .userRefresh, .appReturned]
        let imports = reasons.map { reason in Task { await importer.importRecent(reason) } }
        for call in imports { await call.value }
        #expect(source.batches.count == 2)
    }

    /// A call that arrives while an import reports gets a pass of its own, which the report must know about (#329).
    @Test(.failsWhenStuck) func anImportAskedForDuringAReportIsLeft() async {
        finishHistory()
        var left: [Bool] = []
        var late: Task<Void, Never>?
        importer.onImportFinished = { [importer] _ in
            left.append(importer.hasImportsLeft)
            guard late == nil else { return }
            late = Task { await importer.importRecent() }
            while !importer.hasImportsLeft { await Task.yield() }
            // Past authorization, to where the call waits for its pass.
            for _ in 0..<20 { await Task.yield() }
            left.append(importer.hasImportsLeft)
        }
        await importer.importRecent()
        await late?.value
        #expect(left == [false, true, false])
        #expect(source.batches.count == 2)
        #expect(!importer.hasImportsLeft)
    }

    /// Setup imports history and recent days at once; whichever ends last reviews (#329).
    @Test(.failsWhenStuck) func calibrationReviewsAfterBothImports() async throws {
        let due = try insertDueGoal()
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: weekStart))
        splitLastWeek(at: lastDayOfLastWeek)
        source.pastSteps = lastWeek(lastDay: 11_000)
        let gate = ImportGate()
        source.beforeBatch = { days in
            if days.end == day(1) { await gate.wait() }
        }
        let calibration = Task { await importer.importForCalibration() }
        await gate.waitForEntry()
        await importer.importHistoryIfNeeded()
        #expect(source.progress.historyDone)
        #expect(reviews.entries == [due])
        #expect(importer.hasImportsLeft)

        gate.release()
        _ = await calibration.value
        #expect(reviews.entries == raised(from: due))
        #expect(!importer.hasImportsLeft)
    }

    /// A source connected while another's history imports gets its own history in the same run, then its recent days.
    /// A history that fails is tried once in that run, and doesn't hold up the review (#332).
    @Test(.failsWhenStuck, arguments: [false, true])
    func aSourceConnectedDuringAHistoryImportGetsItsOwn(fails: Bool) async throws {
        let due = try insertDueGoal()
        let first = ImportSource(id: "firstSource")
        first.earliest = day(-10)
        source.isAvailable = false
        source.refreshInterval = 15 * 60
        let importer = HealthImporter(sources: [first, source], fitFiles: try .inMemory(), container: container)
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: weekStart))
        splitLastWeek(at: lastDayOfLastWeek)
        source.pastSteps = lastWeek(lastDay: 11_000)
        if fails {
            reachLastWeek()
            source.beforeBatch = { days in
                if days.end != day(1) { throw ImportFailure.expected }
            }
        }
        let gate = ImportGate()
        first.beforeBatch = { days in
            if days.end != day(1) { await gate.wait() }
        }
        let history = Task { await importer.importHistoryIfNeeded() }
        await gate.waitForEntry()
        source.isAvailable = true
        let connection = Task { await importer.sourceConnected(source) }
        // Past authorization, to where the call waits for the history import.
        for _ in 0..<20 { await Task.yield() }
        #expect(source.batches.isEmpty)

        gate.release()
        await history.value
        await connection.value
        #expect(source.batches.map(\.end) == [lastDayOfLastWeek, day(1)])
        #expect(first.batches.count == 2, "Its history, once, and its recent days")
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published == (fails ? [10_500] : [10_000, 10_500]))
        #expect(importer.historyProgress == nil)
        #expect(!importer.hasImportsLeft)
    }

    /// Garmin is skipped for 15 minutes after an import, so an import at noon may leave out what it has for last
    /// week. The review waits until each source was read since noon, whether the import changed anything or not (#334).
    @Test(arguments: [false, true]) func reviewsWaitForASkippedSourceOnTheFirstDay(changed: Bool) async throws {
        let due = try insertDueGoal()
        finishHistory()
        source.refreshInterval = 15 * 60
        let health = ImportSource(id: "health")
        health.progress.historyDone = true
        let importer = HealthImporter(sources: [health, source], fitFiles: try .inMemory(), container: container)
        let reviews = Reviews(container: container, importer: importer, now: time(11, 59, on: weekStart))
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 8_000)
        await importer.importRecent()

        reviews.now = time(12, 0, on: weekStart)
        if changed { health.steps = 4_000 }
        await importer.importRecent()
        #expect(health.batches.count == 2)
        #expect(source.batches.count == 1, "Skipped")
        #expect(reviews.entries == [due])
        #expect(reviews.published == (changed ? [10_000, 10_000] : [10_000]))

        reviews.now = time(12, 15, on: weekStart)
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 11_000)
        await importer.importRecent()
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published.last == 10_500)
    }

    /// Data can reach a source while it's read, too late for that read, so the time it started counts (#334).
    @Test func aReadThatStartedBeforeNoonDoesntCountAsSinceNoon() async throws {
        let due = try insertDueGoal()
        finishHistory()
        let reviews = Reviews(container: container, importer: importer, now: time(11, 59, on: weekStart))
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 11_000)
        source.beforeBatch = { _ in reviews.now = time(12, 1, on: weekStart) }
        await importer.importRecent()
        #expect(reviews.entries == [due])
        await importer.importRecent()
        #expect(reviews.entries == raised(from: due))
    }

    /// A source that keeps failing, such as Garmin with an expired key, holds reviews for the first day only, and not
    /// the ones the user asks for (#334).
    @Test(arguments: [false, true]) func aFailingSourceHoldsReviewsForTheFirstDayOnly(userRefreshes: Bool) async throws {
        let due = try insertDueGoal()
        finishHistory()
        let failing = ImportSource(id: "failingSource")
        failing.progress.historyDone = true
        failing.beforeBatch = { _ in throw ImportFailure.expected }
        let importer = HealthImporter(sources: [source, failing], fitFiles: try .inMemory(), container: container)
        let reviews = Reviews(container: container, importer: importer, now: time(18, 0, on: weekStart))
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 11_000)
        await importer.importRecent()
        await reviews.refresh.reviewGoals()
        #expect(reviews.entries == [due])

        if userRefreshes {
            await reviews.refresh.refresh(.userRefresh)
        } else {
            // Midnight, with nothing imported since.
            reviews.now = calendar.dayStart(byAdding: 1, to: weekStart)
            await reviews.refresh.reviewGoals()
        }
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published == [10_000, 10_500])
    }

    /// A review that still reads when an import starts saves nothing, and runs again when that import ends (#333).
    @Test(.failsWhenStuck) func anImportThatStartsDuringAReviewHoldsItsSave() async throws {
        let due = try insertDueGoal()
        finishHistory()
        let reviews = try await reviewsWithAnUncertainWeek()
        let gate = ImportGate()
        source.beforeBatch = { _ in await gate.wait() }
        var late: Task<Void, Never>?
        reviews.data.afterNextRead = { [self] in
            reachLastWeek()
            source.pastSteps = lastWeek(lastDay: 11_000)
            late = Task { await importer.importRecent() }
            await gate.waitForEntry()
        }
        await reviews.refresh.reviewGoals()
        #expect(importer.hasImportsLeft)
        #expect(reviews.entries == [due])

        gate.release()
        await late?.value
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published == [10_000, 10_500])
    }

    /// No import may come after one that started and ended while a review read, so that review runs again at once. The
    /// import's own review, still reading here, then finds nothing due (#333).
    @Test(.failsWhenStuck) func aReviewWhoseDataChangedRunsAgain() async throws {
        let due = try insertDueGoal()
        finishHistory()
        let reviews = try await reviewsWithAnUncertainWeek()
        let gate = ImportGate()
        var late: Task<Void, Never>?
        reviews.data.afterNextRead = { [self] in
            reachLastWeek()
            source.pastSteps = lastWeek(lastDay: 11_000)
            reviews.data.afterNextRead = { await gate.wait() }
            late = Task { await importer.importRecent() }
            await gate.waitForEntry()
        }
        await reviews.refresh.reviewGoals()
        #expect(!importer.hasImportsLeft)
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published == [10_000, 10_500])

        gate.release()
        await late?.value
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published == [10_000, 10_500, 10_500], "The import changed data")
    }

    /// A refresh before noon whose review met newer data still reviews before noon, at once if the import that brought
    /// it has ended, or when it does (#333).
    @Test(.failsWhenStuck, arguments: [false, true])
    func aRefreshWhoseDataChangedStillReviewsBeforeNoon(importEnds: Bool) async throws {
        let due = try insertDueGoal()
        finishHistory()
        let reviews = Reviews(container: container, importer: importer, now: time(8, 0, on: weekStart))
        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 8_000)
        let gate = ImportGate()
        var late: Task<Void, Never>?
        reviews.data.afterNextRead = { [self] in
            // A history import of last week, whose last day was corrected.
            source.progress.historyDone = false
            splitLastWeek(at: weekStart)
            source.pastSteps = lastWeek(lastDay: 11_000)
            if !importEnds { source.beforeBatch = { _ in await gate.wait() } }
            late = Task { await importer.importHistoryIfNeeded() }
            if importEnds { await late?.value } else { await gate.waitForEntry() }
        }
        await reviews.refresh.refresh(.userRefresh)
        if !importEnds {
            #expect(reviews.entries == [due])
            gate.release()
            await late?.value
        }
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published.last == 10_500)
        #expect(!importer.hasImportsLeft)
    }

    /// Without access nothing can be read, and that counts as tried (#329).
    @Test func failedAuthorizationLeavesNoImports() async {
        source.failsAuthorization = true
        #expect(importer.hasImportsLeft, "Nothing tried yet")
        let result = await importer.importForCalibration()
        #expect(result.failedSources == [source.name])
        #expect(source.batches.isEmpty)
        #expect(!importer.hasImportsLeft)
    }

    /// A FIT import that can't save its files ends like any other (#329).
    @Test func aFailedFileImportLeavesNoImports() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).fit")
        defer { try? FileManager.default.removeItem(at: file) }
        var writer = FITWriter()
        writer.fileID()
        for (time, level) in [(day(-1), 2), (day(-1).addingTimeInterval(3600), 1)] as [(Date, Int64)] {
            writer.message(275, [(253, 4, FITWriter.time(time)), (0, 1, level)])
        }
        try writer.bytes.write(to: file)
        finishHistory()
        // A store that can't be written to.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).store")
        let schema = Schema(FITStore.models)
        _ = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let fitFiles = FITFileSource(container: try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, allowsSave: false)),
                                     deviceLabel: FITImport.deviceLabel)
        let importer = HealthImporter(sources: [source], fitFiles: fitFiles, container: container)
        await importer.importRecent()
        var reports = 0
        importer.onImportFinished = { _ in reports += 1 }
        await #expect(throws: (any Error).self) { try await importer.importFiles([file]) }
        #expect(reports == 1)
        #expect(!importer.hasImportsLeft)
        #expect(importer.importing.isEmpty)
    }

    /// Home shows a spinner until its refresh returns, so that doesn't wait for a long history import. The review it
    /// asked for runs when the history ends, before noon too (#329).
    @Test(.failsWhenStuck) func refreshingDuringAHistoryImportLeavesTheReviewToIt() async throws {
        let due = try insertDueGoal()
        let reviews = Reviews(container: container, importer: importer, now: time(8, 0, on: weekStart))
        splitLastWeek(at: lastDayOfLastWeek)
        source.pastSteps = lastWeek(lastDay: 11_000)
        let gate = ImportGate()
        source.beforeBatch = { days in
            if days.end != day(1) { await gate.wait() }
        }
        let history = Task { await importer.importHistoryIfNeeded() }
        await gate.waitForEntry()
        await reviews.refresh.refresh(.userRefresh)
        #expect(importer.historyProgress != nil, "Still importing")
        #expect(reviews.entries == [due])

        gate.release()
        await history.value
        #expect(reviews.entries == raised(from: due))
        #expect(reviews.published == [10_000, 10_500])
        #expect(!importer.hasImportsLeft)
    }

    /// iOS may suspend the app once told an update was handled, so that comes after the recent days are published and
    /// before a history import, which can take minutes (#329).
    @Test(arguments: [false, true]) func backgroundUpdatesCompleteBeforeMissingHistory(historyDone: Bool) async throws {
        let due = try insertDueGoal()
        let reviews = Reviews(container: container, importer: importer, now: time(12, 0, on: weekStart))
        splitLastWeek(at: lastDayOfLastWeek)
        if historyDone {
            finishHistory()
            reachLastWeek()
        }
        source.pastSteps = lastWeek(lastDay: 11_000)
        var publishedAtCompletion: [Double]?
        await importer.sourceChanged {
            publishedAtCompletion = reviews.published
            #expect(source.batches.count == 1)
        }
        #expect(publishedAtCompletion == [historyDone ? 10_500 : 10_000])
        #expect(reviews.published == (historyDone ? [10_500] : [10_000, 10_500]))
        #expect(reviews.entries == raised(from: due))
        #expect(!importer.hasImportsLeft)
    }

    /// Midnight brings no data, so it waits too. The user refreshing imports first and reviews at once (#327).
    @Test func onlyTheUserRefreshingReviewsBeforeNoon() async throws {
        let stored = StoredHealthData(container: container)
        let due = try insertDueGoal()
        let goals = GoalStore(container: container, source: stored)
        let midnight = weekStart
        finishHistory()
        let refresh = HealthRefresh(importer: importer, goals: goals, source: stored, now: { midnight })
        await importer.importRecent()
        #expect(!importer.hasImportsLeft, "Only the hour holds the review")
        await refresh.reviewGoals()
        #expect(goals.history.latestChange(.steps)?.entry == due)

        reachLastWeek()
        source.pastSteps = lastWeek(lastDay: 11_000)
        await refresh.refresh(.userRefresh)
        #expect(goals.history.value(.steps, on: .now) == 10_500)
    }

    /// The review rates readiness against the same sleep goal as the Training Readiness card (#326). Eight hours of
    /// sleep meet the learned need but not an edited 10-hour goal, which with unbalanced HRV makes readiness poor.
    @Test(arguments: [false, true]) func reviewsUseTheEditedSleepGoal(edited: Bool) async throws {
        let source = UnbalancedHRVSource()
        _ = try insertDueGoal()
        let goals = GoalStore(container: container, source: source)
        // Made today, so it still holds whatever day the test runs on.
        if edited { try goals.edit(.sleep, to: 10 * 3600) }
        let scores = DailyScores(source: source, now: .now, goals: goals.history)
        #expect(try await scores.bodyWarning() == nil, "Only readiness can hold the goal")
        #expect(try await scores.strainDays(1)?.last?.ratio == nil, "Only readiness can hold the goal")
        let card = try await SnapshotBuilder(source: source, goals: goals.history).snapshot(for: .trainingReadiness)
        #expect(card.rating == (edited ? .poor : .fair))

        await HealthRefresh(importer: nil, goals: goals, source: source).refresh(.userRefresh)
        #expect(goals.history.value(.steps, on: .now) == (edited ? 10_000 : 10_500))
        #expect(goals.history.latestStrongWeek(.steps) == nil, "Reviewed")
    }

    /// Two passes at once could send the morning report twice, so calls during a pass share one more, which sees the
    /// latest goals (#322).
    @Test func callsDuringAPassShareOneMoreAfterIt() async throws {
        let sample = SampleDataSource()
        let goals = GoalStore(container: container, source: sample)
        try goals.edit(.steps, to: 8_000)
        let gate = ImportGate()
        var published: [Double] = []
        var running = 0
        var mostRunning = 0
        let refresh = HealthRefresh(importer: nil, goals: goals, source: sample) {
            running += 1
            mostRunning = max(mostRunning, running)
            published.append(goals.history.value(.steps, on: .now) ?? 0)
            if published.count == 1 { await gate.wait() }
            running -= 1
        }
        let first = await startPublish(refresh)
        await gate.waitForEntry()
        let second = await startPublish(refresh)
        try goals.edit(.steps, to: 9_000)
        let third = await startPublish(refresh)
        #expect(published == [8_000])

        gate.release()
        for call in [first, second, third] { await call.value }
        #expect(mostRunning == 1)
        #expect(published == [8_000, 9_000])
    }

    /// The importer reports background delivery as complete after its call, so that can't return with an earlier
    /// pass. A cancelled caller doesn't take the pass from the others (#322).
    @Test func aCallWaitsForAPassStartedAfterIt() async throws {
        let sample = SampleDataSource()
        let goals = GoalStore(container: container, source: sample)
        try goals.edit(.steps, to: 8_000)
        let gates = [ImportGate(), ImportGate(), ImportGate()]
        var started = 0
        var cancelledPasses = 0
        let refresh = HealthRefresh(importer: nil, goals: goals, source: sample) {
            let pass = started
            started += 1
            if pass < gates.count { await gates[pass].wait() }
            if Task.isCancelled { cancelledPasses += 1 }
        }
        var returned: [String] = []
        let first = await startPublish(refresh) { returned.append("first") }
        await gates[0].waitForEntry()
        let cancelled = await startPublish(refresh)
        let second = await startPublish(refresh) { returned.append("second") }
        cancelled.cancel()
        // Overlapping passes would take the later gates, and the test would hang.
        try #require(started == 1)

        gates[0].release()
        await first.value
        await gates[1].waitForEntry()
        #expect(returned == ["first"])
        // The second pass has started, so this call needs a third.
        let third = await startPublish(refresh) { returned.append("third") }

        gates[1].release()
        await second.value
        await cancelled.value
        await gates[2].waitForEntry()
        #expect(returned == ["first", "second"])

        gates[2].release()
        await third.value
        #expect(returned == ["first", "second", "third"])
        #expect(started == 3)
        #expect(cancelledPasses == 0)
    }

    /// Screens, widgets and notifications rebuild only when an import changed something (#268).
    @Test func importsThatChangeNothingDontRebuild() async {
        var hooks = 0
        importer.onImportFinished = { if $0.storedDataChanged || $0.shownDataChanged { hooks += 1 } }
        let revision = importer.revision
        await importer.importRecent()
        #expect(source.batches.count == 1)
        #expect(hooks == 0)
        #expect(importer.revision == revision)

        source.steps = 4000
        await importer.importRecent()
        #expect(hooks == 1)
        #expect(importer.revision == revision + 1)
    }

    /// Heart rate is read live, not imported, so a return checks it: Stress and Resources follow it while nothing
    /// imported changes, e.g. sitting still (#268).
    @Test func returningAfterNewHeartRateRebuilds() async {
        var hooks = 0
        importer.onImportFinished = { if $0.storedDataChanged || $0.shownDataChanged { hooks += 1 } }
        importer.returnInterval = 0
        source.heartRate = [TimedValue(date: today, value: 60)]
        // The first check only notes what the cards were built from.
        await importer.importRecent(.appReturned)
        #expect(hooks == 0)
        await importer.importRecent(.appReturned)
        #expect(hooks == 0)

        let revision = importer.revision
        source.heartRate.append(TimedValue(date: today.addingTimeInterval(60), value: 70))
        await importer.importRecent(.appReturned)
        #expect(hooks == 1)
        #expect(importer.revision == revision + 1)

        // Other imports don't read it: their sources report changes themselves.
        source.heartRate.append(TimedValue(date: today.addingTimeInterval(120), value: 80))
        await importer.importRecent(.newData)
        #expect(hooks == 1)
    }

    @Test func totalsDifferingOnlyByRoundingAreTheSame() {
        #expect(HealthImporter.sameTotals(["steps": 1_000_000], ["steps": 1_000_000.000_001]))
        #expect(!HealthImporter.sameTotals(["steps": 1_000], ["steps": 1_001]))
        #expect(!HealthImporter.sameTotals(["steps": 1_000], ["steps": 1_000, "hrv": 40]))
    }

    /// A long rebuild mustn't keep a background launch from hearing of new data (#339).
    @Test(.failsWhenStuck) func launchObservesChangesBeforeItRebuilds() async throws {
        source.progress.historyDone = true
        let gate = ImportGate()
        source.beforePending = { await gate.wait() }
        var reports = 0
        importer.onImportFinished = { _ in reports += 1 }
        let start = Task { await importer.start() }
        await gate.waitForEntry()
        #expect(source.observing)
        #expect(source.preparedBeforeObserving == true)
        #expect(importer.hasImportsLeft)
        #expect(reports == 0)
        source.beforePending = nil
        gate.release()
        await start.value
        #expect(reports == 1, "Also without a change, for goal reviews that waited")
    }

    /// At launch there's no window for a permission sheet, so background updates wait until the app asked on
    /// screen (#177).
    @Test func backgroundUpdatesWaitForThePermissionSheet() async {
        source.needsSheet = true
        await importer.startBackgroundUpdates()
        #expect(source.authorizations == 0)
        #expect(!source.observing)

        source.needsSheet = false
        await importer.startBackgroundUpdates()
        #expect(source.authorizations == 1)
        #expect(source.observing)
    }
}

/// Goals that follow an importer's reports, with a clock tests set and the steps goal of each publish.
@MainActor
private final class Reviews {
    var now: Date
    private(set) var published: [Double] = []
    private(set) var refresh: HealthRefresh!
    let data: PausableHealthData
    private let goals: GoalStore
    var entries: [GoalEntry] { goals.history.entries }

    init(container: ModelContainer, importer: HealthImporter, now: Date) {
        self.now = now
        data = PausableHealthData(stored: StoredHealthData(container: container))
        goals = GoalStore(container: container, source: data)
        refresh = HealthRefresh(importer: importer, goals: goals, source: data, onPublish: { [unowned self] in
            published.append(goals.history.value(.steps, on: .now) ?? 0)
        }, now: { [weak self] in self?.now ?? now })
    }
}

/// Stored data whose reads tests can hold up.
@MainActor
private final class PausableHealthData: HealthDataSource {
    /// Runs once, after the next read of daily values and before it returns them.
    var afterNextRead: (() async -> Void)?
    private let stored: StoredHealthData
    init(stored: StoredHealthData) { self.stored = stored }

    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        let values = try await stored.daily(metric, days: days)
        await pause()
        return values
    }
    @MainActor private func pause() async {
        let pause = afterNextRead
        afterNextRead = nil
        await pause?()
    }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await stored.overnight(days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await stored.sleepNights(days: days) }
    func age() async throws -> Int? { try await stored.age() }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await stored.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await stored.sleepPeriods(in: interval) }
    func biologicalSex() async throws -> BiologicalSex? { try await stored.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { try await stored.highestHeartRate(days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await stored.standHours(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await stored.workouts(days: days) }
}

/// 11,000 steps and 8 hours of sleep every day, with the last week's HRV above its baseline: unbalanced, which lowers
/// readiness without a body warning. No heart rate, so no load ratio.
private struct UnbalancedHRVSource: HealthDataSource {
    private func days(_ count: Int) -> [Date] { Calendar.current.dayStarts(count, endingOn: .now) }

    func daily(_ metric: QuantityMetric, days count: Int) async throws -> [DayValue] {
        days(count).map { DayValue(day: $0, value: metric == .steps ? 11_000 : nil) }
    }
    func overnight(days count: Int) async throws -> [OvernightVitals] {
        days(count).enumerated().map { OvernightVitals(wakeDay: $1, hrv: $0 >= count - 7 ? 80 : 60) }
    }
    func sleepNights(days count: Int) async throws -> [SleepNight] {
        days(count).map { SleepNight(wakeDay: $0, stages: [:], unspecified: 8 * 3600) }
    }
    func age() async throws -> Int? { 30 }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { [] }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { [] }
    func biologicalSex() async throws -> BiologicalSex? { nil }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
    func standHours(days: Int) async throws -> [DayValue] { [] }
    func workouts(days: Int) async throws -> [WorkoutSummary] { [] }
}

private final class ImportSource: HealthSource {
    let id: String
    var earliest: Date?
    var totals: [Date: [String: Double]] = [:]
    var needsSheet = false
    var failsAuthorization = false
    var beforeAuthorization: (() async -> Void)?
    var onBatch: (() -> Void)?
    var beforeBatch: ((DateInterval) async throws -> Void)?
    /// Today's steps in each batch, nil for none.
    var steps: Double?
    /// Earlier days' steps, in the batches that cover them.
    var pastSteps: [DayValue] = []
    var heartRate: [TimedValue] = []
    private(set) var batches: [DateInterval] = []
    private(set) var authorizations = 0
    private(set) var observing = false
    var name: String { id }
    var isAvailable = true
    var refreshInterval: TimeInterval = 0
    init(id: String = "importTest") { self.id = id }
    func requestAuthorization() async throws {
        authorizations += 1
        await beforeAuthorization?()
        if failsAuthorization { throw ImportFailure.expected }
    }
    func needsAuthorizationSheet() async -> Bool { needsSheet }
    func observeChanges(_ onChange: @escaping @Sendable (_ completion: @escaping @Sendable () -> Void) -> Void) async throws {
        observing = true
    }
    func earliestSampleDate() async throws -> Date? { earliest }
    func monthlyTotals(before end: Date) async throws -> [Date: [String: Double]] { totals.filter { $0.key < end } }
    var progress = ImportProgress()
    private(set) var scopes: [ReadScope] = []
    /// What was fetched and not saved as results yet.
    private var fetched: [HealthBatch] = []
    func fetch(_ days: DateInterval, scope: ReadScope) async throws {
        batches.append(days)
        scopes.append(scope)
        onBatch?()
        try await beforeBatch?(days)
        var batch = HealthBatch(days: days)
        let daily = pastSteps.filter { days.contains($0.day) }
            + (steps.map { [DayValue(day: Calendar.current.startOfDay(for: .now), value: $0)] } ?? [])
        if !daily.isEmpty { batch.daily[.steps] = daily }
        fetched.append(batch)
    }
    private(set) var preparedBeforeObserving: Bool?
    var beforePending: (() async -> Void)?
    func prepareResults(missing: Bool) async throws { preparedBeforeObserving = !observing }
    func pendingResults(in days: DateInterval?) async throws -> [ResultDays] {
        await beforePending?()
        return fetched.map { ResultDays(days: $0.days, timeZone: .current) }
    }
    func results(for days: ResultDays) async throws -> HealthBatch { fetched.first { $0.days == days.days } ?? HealthBatch(days: days.days) }
    func resultsSaved(_ batch: HealthBatch) async throws { fetched.removeAll { $0.days == batch.days } }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { heartRate }
}

private enum ImportFailure: Error { case expected }

@MainActor
private final class ImportGate {
    private var reader: CheckedContinuation<Void, Never>?
    private var test: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation {
            reader = $0
            test?.resume()
            test = nil
        }
    }

    func waitForEntry() async {
        if reader == nil { await withCheckedContinuation { test = $0 } }
    }

    func release() {
        reader?.resume()
        reader = nil
    }
}
