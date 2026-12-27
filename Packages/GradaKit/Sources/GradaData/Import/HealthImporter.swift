import Foundation
import GradaDomain
import Observation
import os
import SwiftData

private extension CalibrationImportResult {
    mutating func merge(_ other: Self) {
        foundData = foundData || other.foundData
        failedSources.formUnion(other.failedSources)
    }
}

/// What a finished import did. Whoever listens decides what follows (#329).
public struct ImportReport {
    /// Saved data changed.
    public internal(set) var storedDataChanged = false
    /// Nothing was saved, but screens show something else: newer live heart rate, or sources in another order.
    public internal(set) var shownDataChanged = false
    /// A recent import read at least one source, and none failed.
    public internal(set) var readRecentDays = false
}

/// Has each source read its data into its own store, the whole history on first launch, then the last few days on every
/// refresh, and once a day any past month whose data changed since. Then makes results from what changed, which is what
/// screens read (#339). A day stays pending in the source's store until its results are saved, so nothing is lost if iOS
/// stops the app in between.
@Observable
public final class HealthImporter: HealthImports {
    public var canImport: Bool { true }
    /// 0...1 while the first-launch history import runs, nil otherwise.
    public private(set) var historyProgress: Double?
    /// The `HealthSource.name` whose history is importing now, while `historyProgress` is set.
    public private(set) var historySource: String?
    /// The progress becomes determinate once the source has reported its oldest sample.
    public private(set) var hasHistoryTotal = false
    /// Names of the sources whose other imports run now (recent days, changed months, FIT files), oldest first.
    /// A list, not one name, because a FIT import can overlap a refresh.
    public private(set) var importing: [HealthSourceName] = []
    /// Changes whenever new data is saved or live heart rate moved on, so screens know to reload. Bump it only through
    /// `dataChanged()` or `liveDataChanged()`.
    public private(set) var revision = 0
    /// Reads every screen shares, dropped on each save before screens hear of it (#258).
    @ObservationIgnored public let readCache = ReadCache()

    /// In order of preference, which is also the order cards merge them in.
    @ObservationIgnored let sources: [any HealthSource]
    @ObservationIgnored private let fitFiles: FITFileSource
    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private let writer: HealthStoreWriter
    @ObservationIgnored private let calendar = Calendar.autoupdatingCurrent
    /// The last `buildResults` asked for, by source, which the next one waits for.
    @ObservationIgnored private var builds: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var authorization: Task<Set<String>, Never>?
    @ObservationIgnored private var recentImport: Task<CalibrationImportResult, Never>?
    @ObservationIgnored private var historyImport: Task<CalibrationImportResult, Never>?
    @ObservationIgnored private var calibrationImport: Task<CalibrationImportResult, Never>?
    /// Set until `calibrationImport` has started both of its imports.
    @ObservationIgnored private var isStartingCalibration = false
    /// The pass asked for and not started; overlapping asks share it, and the most insistent one decides what it skips.
    @ObservationIgnored private var pendingRecentImport: RecentImportReason?
    /// Whether a recent pass reads or saves now. `recentImport` is set for longer, while the pass reports.
    @ObservationIgnored private var isReadingRecentDays = false
    @ObservationIgnored private var didStartBackgroundUpdates = false
    /// Runs when a recent, history or file import ends, changed or not, and when the source order changes. It mustn't
    /// wait for an import: the one that reports ends only once this returns.
    @ObservationIgnored public var onImportFinished: ((ImportReport) async -> Void)?
    /// Calls of `beforeImportEnds` under way. Recent and history imports count through their own state instead.
    @ObservationIgnored private var importsAhead = 0
    /// IDs of the sources whose history import was tried since launch, or since it was forgotten. One that failed or
    /// found nothing readable stays missing, and mustn't hold up goal reviews for good (#329).
    @ObservationIgnored private var triedHistory: Set<String> = []
    /// The same for recent days, which history imports leave out.
    @ObservationIgnored private var triedRecentDays: Set<String> = []
    /// When the last successful import of each source's recent days started, for `HealthSource.refreshInterval` and
    /// `hasReadEverySource(since:)`. Data that arrived during the read may be missing from it.
    @ObservationIgnored private var lastRecentImport: [String: Date] = [:]
    /// Today's heart rate as last checked on a return to the app; it's read live, not imported or observed (#268).
    @ObservationIgnored private var checkedHeartRate: (day: Date, values: [[TimedValue]])?
    /// The time imports of recent days start. `HealthRefresh` sets its own clock, which tests replace.
    @ObservationIgnored public var now: () -> Date = { .now }
    private let logger = Logger(subsystem: "Grada", category: "HealthImporter")

    /// Shortest time between imports of a source's recent days when the app comes back on screen. Sources report
    /// their changes as they come, so returning a minute later has nothing new to find (#268).
    @ObservationIgnored var returnInterval: TimeInterval = 15 * 60
    /// Re-imported on every refresh: today, plus nights and late-syncing watches from the days before.
    static let recentDays = 3
    /// How far back a refresh after a long absence reaches, matching one history chunk.
    static let maximumCatchUpDays = 366
    /// Most months re-imported in one read, matching one history chunk.
    private static let monthsPerReimport = 12

    /// What cards read live, in merge order: the importing `sources`, then FIT files.
    public var liveSources: [any LiveHealthSource] { sources + [fitFiles] }

    init(sources: [any HealthSource], fitFiles: FITFileSource, container: ModelContainer) {
        self.sources = sources
        self.fitFiles = fitFiles
        self.container = container
        writer = HealthStoreWriter(modelContainer: container)
    }

    private var availableSources: [any HealthSource] { sources.filter(\.isAvailable) }

    private func missesHistory(_ source: any HealthSource) -> Bool { !source.progress.historyDone }

    /// Whether more data is on its way: an import runs or is certain to follow, or a source has recent days or missing
    /// history that hasn't been tried yet. An import that reports no longer counts.
    public var hasImportsLeft: Bool {
        importsAhead > 0 || isStartingCalibration || historyImport != nil || pendingRecentImport != nil || isReadingRecentDays
            || availableSources.contains {
                !triedRecentDays.contains($0.id) || (missesHistory($0) && !triedHistory.contains($0.id))
            }
    }

    /// Whether every available source's recent days were read by an import that started at `date` or later.
    public func hasReadEverySource(since date: Date) -> Bool {
        availableSources.allSatisfy { source in lastRecentImport[source.id].map { $0 >= date } ?? false }
    }

    /// Runs `work` as part of an import that hasn't ended: either it's the import, or one starts right after it.
    private func beforeImportEnds<T>(_ work: () async throws -> T) async rethrows -> T {
        importsAhead += 1
        defer { importsAhead -= 1 }
        return try await work()
    }

    @discardableResult
    public func authorize() async -> Set<String> {
        if authorization == nil {
            authorization = Task {
                var failures = Set<String>()
                for source in availableSources {
                    do { try await source.requestAuthorization() }
                    catch {
                        failures.insert(source.name)
                        logger.error("Authorization for \(source.id) failed: \(error.localizedDescription)")
                    }
                }
                // Lets the next call ask again: the Apple Health sheet times out if left unanswered (#128).
                if !failures.isEmpty { authorization = nil }
                return failures
            }
        }
        return await authorization?.value ?? []
    }

    /// Asks for access if it's still due, then looks for any Apple Health data Grada can read.
    public func checkHealthAccess() async -> HealthAccessCheck {
        let failures = await authorize()
        guard let source = availableSources.first(where: { $0.id == HealthSourceID.appleHealth }),
              !failures.contains(source.name) else { return HealthAccessCheck(canRead: false, failures: failures) }
        do {
            return HealthAccessCheck(canRead: try await source.earliestSampleDate() != nil, failures: failures)
        } catch {
            logger.error("Checking access to \(source.id) failed: \(error.localizedDescription)")
            return HealthAccessCheck(canRead: false, failures: failures)
        }
    }

    /// Both paths must finish before calibration can be accepted. A stopped attempt can be retried using the
    /// history checkpoints or accepted with the data committed so far.
    public func importForCalibration(afterAuthorization previousFailures: Set<String>? = nil) async -> CalibrationImportResult {
        if let calibrationImport { return await calibrationImport.value }
        isStartingCalibration = true
        let task = Task {
            let failures: Set<String>
            if let previousFailures { failures = previousFailures } else { failures = await authorize() }
            // Both start before either can end.
            let recent = startRecentImport(.userRefresh, authorizationFailures: failures)
            let history = startHistoryImport(authorizationFailures: failures)
            isStartingCalibration = false
            var result = await history.value
            result.merge(await recent.value)
            calibrationImport = nil
            return result
        }
        calibrationImport = task
        return await task.value
    }

    /// Imports everything each source has, a year at a time, newest first so recent cards fill in quickly.
    public func importHistoryIfNeeded() async {
        let failures = await beforeImportEnds { await authorize() }
        _ = await startHistoryImport(authorizationFailures: failures).value
    }

    /// Joins the history import that runs, if any. It also imports sources that connect before it ends (#332).
    private func startHistoryImport(authorizationFailures: Set<String>) -> Task<CalibrationImportResult, Never> {
        if let historyImport { return historyImport }
        let task = Task {
            var result = CalibrationImportResult(failedSources: authorizationFailures)
            var changed = false
            result.foundData = availableSources.contains { !authorizationFailures.contains($0.name) && !missesHistory($0) }
            var missing = availableSources.filter(missesHistory)
            while !missing.isEmpty {
                triedHistory.formUnion(missing.map(\.id))
                let pending = missing.filter { !authorizationFailures.contains($0.name) }
                for (index, source) in pending.enumerated() {
                    historySource = source.name
                    historyProgress = Double(index) / Double(pending.count)
                    hasHistoryTotal = false
                    await importHistory(of: source, result: &result, changed: &changed) { progress in
                        self.hasHistoryTotal = true
                        self.historyProgress = (Double(index) + progress) / Double(pending.count)
                    }
                }
                // Only untried ones from here on, so a source that failed or has nothing readable isn't tried again.
                missing = availableSources.filter { missesHistory($0) && !triedHistory.contains($0.id) }
            }
            // Nothing may suspend from the last look for sources until `historyImport` is cleared: one that connects
            // after it needs an import of its own.
            historyProgress = nil
            historySource = nil
            hasHistoryTotal = false
            // Before the report, which no longer counts as importing and can take a while.
            historyImport = nil
            await onImportFinished?(ImportReport(storedDataChanged: changed))
            return result
        }
        historyImport = task
        return task
    }

    private func importHistory(of source: any HealthSource, result: inout CalibrationImportResult, changed: inout Bool,
                               progress: (Double) -> Void) async {
        do {
            let today = calendar.startOfDay(for: .now)
            // The recent days are left to `importRecent`: a year-long read can take minutes, and saving it would
            // overwrite anything newer a refresh saved for those days meanwhile.
            let recentStart = calendar.dayStart(byAdding: -(Self.recentDays - 1), to: today)
            // Nothing readable also means access was denied or not yet granted, so it's asked again next launch rather
            // than marked done; otherwise allowing access later in Settings would never bring in the history.
            guard let earliestSample = try await source.earliestSampleDate() else { return }
            result.foundData = true
            let earliest = calendar.startOfDay(for: earliestSample)
            var end = source.progress.importedFrom ?? recentStart
            let total = max(recentStart.timeIntervalSince(earliest), 1)
            progress(min(max(recentStart.timeIntervalSince(end) / total, 0), 1))
            // Read before the data, so anything that arrives while the history imports shows up as a change later.
            let totals = try await source.monthlyTotals(before: currentMonthStart)

            let scope: ReadScope = source.progress.rereadsHistory ? .everything : .changes
            while end > earliest {
                let start = max(earliest, calendar.date(byAdding: .year, value: -1, to: end)!)
                if try await importDays(DateInterval(start: start, end: end), from: source, scope: scope) { changed = true }
                source.progress.importedFrom = start
                progress(min(recentStart.timeIntervalSince(start) / total, 1))
                end = start
            }
            source.progress.monthTotals = monthKeyed(totals)
            source.progress.rereadsHistory = false
            source.progress.historyDone = true
            // Whatever changed outside the days read, such as a sample older than the history looked for.
            if try await buildResults(of: source) { changed = true }
            logger.info("History import from \(source.id) finished from \(earliest)")
        } catch {
            result.failedSources.insert(source.name)
            // Resumes from the last saved year on the next launch.
            logger.error("History import from \(source.id) stopped: \(String(describing: error))")
        }
    }

    /// Re-imports the last few days whenever a source gets new data, including in the background.
    public func startBackgroundUpdates() async {
        guard !availableSources.isEmpty, !didStartBackgroundUpdates else { return }
        // Called at launch, before any window exists, and iOS may launch the app in the background. A permission sheet
        // asked for then can't show: it times out, and the retry's sheet can't present over the stuck one (#177).
        // `RootView` asks once the app is on screen, then calls this again.
        for source in availableSources where await source.needsAuthorizationSheet() { return }
        guard !didStartBackgroundUpdates else { return }
        didStartBackgroundUpdates = true
        await authorize()
        for source in availableSources {
            do {
                try await source.observeChanges { [weak self] completion in
                    Task { @MainActor in
                        guard let self else { return completion() }
                        await self.sourceChanged(completion: completion)
                    }
                }
            } catch {
                logger.error("Background updates from \(source.id) unavailable: \(error.localizedDescription)")
            }
        }
    }

    /// Imports recent days, tells iOS the update was handled, then tries history that's still missing.
    func sourceChanged(completion: () -> Void) async {
        if availableSources.contains(where: missesHistory) {
            await beforeImportEnds { await importRecent() }
        } else {
            await importRecent()
        }
        completion()
        await importHistoryIfNeeded()
    }

    /// Several data types often change together (a workout brings energy, distance and heart rate),
    /// so overlapping calls share one import, plus one more pass if data changed while it ran.
    public func importRecent(_ reason: RecentImportReason = .newData) async {
        let failures = await beforeImportEnds { await authorize() }
        _ = await startRecentImport(reason, authorizationFailures: failures).value
    }

    /// Joins the recent import that runs, if any. One pass serves every call that arrives before it starts.
    private func startRecentImport(_ reason: RecentImportReason, authorizationFailures: Set<String>)
        -> Task<CalibrationImportResult, Never> {
        pendingRecentImport = max(pendingRecentImport ?? reason, reason)
        if let recentImport { return recentImport }
        let task = Task {
            var result = CalibrationImportResult(failedSources: authorizationFailures)
            // The report runs inside the loop, so a call that arrives while it runs still gets its pass.
            while let reason = pendingRecentImport {
                pendingRecentImport = nil
                isReadingRecentDays = true
                let pass = await importRecentDays(reason, excluding: authorizationFailures)
                isReadingRecentDays = false
                result.merge(pass.result)
                await onImportFinished?(pass.report)
            }
            recentImport = nil
            return result
        }
        recentImport = task
        return task
    }

    private func importRecentDays(_ reason: RecentImportReason, excluding failures: Set<String>) async
        -> (result: CalibrationImportResult, report: ImportReport) {
        let today = calendar.startOfDay(for: .now)
        let recentStart = calendar.dayStart(byAdding: -(Self.recentDays - 1), to: today)
        let earliestCatchUp = calendar.dayStart(byAdding: -(Self.maximumCatchUpDays - 1), to: today)
        let end = calendar.dayStart(byAdding: 1, to: today)
        var changed = false
        var imported = false
        var liveChanged = false
        var result = CalibrationImportResult()
        triedRecentDays.formUnion(availableSources.map(\.id))
        for source in availableSources where !failures.contains(source.name) {
            let started = now()
            let elapsed = lastRecentImport[source.id].map { started.timeIntervalSince($0) } ?? .infinity
            if elapsed < source.refreshInterval || (reason == .appReturned && elapsed < returnInterval) { continue }
            imported = true
            startImporting(.named(source.name))
            defer { stopImporting(.named(source.name)) }
            let lastDay = source.progress.recentThrough.map { calendar.startOfDay(for: $0) }
            let start = max(earliestCatchUp, min(recentStart, lastDay ?? recentStart))
            do {
                let days = DateInterval(start: start, end: end)
                if try await importDays(days, from: source) { changed = true }
                let (id, calendar) = (source.id, calendar)
                if try await withWriter({ try await $0.hasReadings(of: id, in: days, calendar: calendar) }) { result.foundData = true }
                lastRecentImport[source.id] = started
                source.progress.recentThrough = today
            } catch {
                result.failedSources.insert(source.name)
                logger.error("Recent import from \(source.id) failed: \(String(describing: error))")
            }
            guard source.progress.monthsChecked != today else { continue }
            do {
                if try await reimportChangedMonths(of: source) { changed = true }
                source.progress.monthsChecked = today
            } catch {
                result.failedSources.insert(source.name)
                logger.error("Checking past months of \(source.id) failed: \(String(describing: error))")
            }
        }
        // Heart rate keeps arriving while nothing that's imported changes, e.g. sitting still, and Stress, Resources,
        // Strain and Training Readiness read it live. A return past the window checks it instead.
        // Checked even when stored data changed, so the next return compares with what these cards were built from.
        if reason == .appReturned, imported, await heartRateChanged(), !changed {
            liveDataChanged()
            liveChanged = true
        }
        let readAll = imported && failures.isEmpty && result.failedSources.isEmpty
        return (result, ImportReport(storedDataChanged: changed, shownDataChanged: liveChanged, readRecentDays: readAll))
    }

    /// Whether today's heart rate differs from the last check. The first check only notes it: the cards were just
    /// built from it. Values rather than the newest time, since a watch syncs readings minutes after they're taken.
    private func heartRateChanged() async -> Bool {
        let today = calendar.startOfDay(for: .now)
        var values: [[TimedValue]] = []
        for source in availableSources {
            do { values.append(try await source.heartRate(in: DateInterval(start: today, end: max(today, .now)))) }
            catch {
                logger.error("Checking heart rate from \(source.id) failed: \(error.localizedDescription)")
                return false
            }
        }
        defer { checkedHeartRate = (today, values) }
        guard let checked = checkedHeartRate, checked.day == today else { return checkedHeartRate != nil }
        return checked.values != values
    }

    /// Re-imports finished months whose totals changed since their import: older data can reach a source after its
    /// history imported, e.g. when access to more types is allowed later or a new iPad syncs years of Apple Health
    /// from iCloud over several days (#191). The current month is left to the recent imports, as it changes daily.
    /// It also finds deletions a source no longer reports. Months without saved totals are imported again once.
    /// Returns whether a re-import changed what's stored.
    @discardableResult
    func reimportChangedMonths(of source: any HealthSource) async throws -> Bool {
        guard !missesHistory(source) else { return false }
        let current = monthKeyed(try await source.monthlyTotals(before: currentMonthStart))
        var saved = source.progress.monthTotals
        let changed = Set(current.keys).union(saved.keys)
            .filter { !Self.sameTotals(current[$0] ?? [:], saved[$0] ?? [:]) }
            .compactMap(monthStart(forKey:))
            .sorted(by: >)
        guard !changed.isEmpty else { return false }
        logger.info("Re-importing \(changed.count) months from \(source.id) that changed since their import")

        // Newest first, like the history import, with neighbouring months read together.
        var runs: [[Date]] = []
        for month in changed {
            if let run = runs.last, run.count < Self.monthsPerReimport,
               calendar.date(byAdding: .month, value: -1, to: run.last!) == month {
                runs[runs.count - 1].append(month)
            } else {
                runs.append([month])
            }
        }
        var stored = false
        for run in runs {
            let end = calendar.date(byAdding: .month, value: 1, to: run.first!)!
            // Only the kinds of data that differ.
            let kinds = Set(run.flatMap { month in
                let key = monthKey(month)
                let (now, before) = (current[key] ?? [:], saved[key] ?? [:])
                return Set(now.keys).union(before.keys).filter { kind in
                    !Self.sameTotals(now.filter { $0.key == kind }, before.filter { $0.key == kind })
                }
            })
            if try await importDays(DateInterval(start: run.last!, end: end), from: source, scope: .totals(kinds)) { stored = true }
            for month in run {
                let key = monthKey(month)
                saved[key] = current[key]
            }
            source.progress.monthTotals = saved
        }
        return stored
    }

    private var currentMonthStart: Date { calendar.dateInterval(of: .month, for: .now)!.start }

    private func monthKey(_ month: Date) -> String {
        let components = calendar.dateComponents([.year, .month], from: month)
        return String(format: "%04d-%02d", components.year!, components.month!)
    }

    private func monthStart(forKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1]))
    }

    /// Keyed by year and month rather than date, so a move to another time zone doesn't make every month look new.
    private func monthKeyed(_ totals: [Date: [String: Double]]) -> [String: [String: Double]] {
        Dictionary(totals.map { (monthKey($0.key), $0.value) }) { first, _ in first }
    }

    /// Equal but for rounding: Apple Health may add up the same samples in another order.
    nonisolated static func sameTotals(_ a: [String: Double], _ b: [String: Double]) -> Bool {
        Set(a.keys) == Set(b.keys) && a.allSatisfy { key, value in abs(value - b[key]!) <= 1e-6 * max(abs(value), 1) }
    }

    /// Imports a source the user just connected: its whole history, then the latest days.
    func sourceConnected(_ source: any HealthSource) async {
        lastRecentImport[source.id] = nil
        await importHistoryThenRecent()
    }

    private func importHistoryThenRecent() async {
        await beforeImportEnds { await importHistoryIfNeeded() }
        await importRecent()
    }

    /// The source's data and how far its import got stay, so the same account continues where it stopped.
    func sourceDisconnected(_ source: any HealthSource) {
        triedHistory.remove(source.id)
        lastRecentImport[source.id] = nil
        triedRecentDays.remove(source.id)
    }

    /// Imports a source's whole history again, then its latest days, for data the first import and the monthly check
    /// missed (#259). Stored days are replaced as the import reaches them, so cards keep showing data meanwhile.
    /// Returns false if it didn't finish, e.g. when access was denied and the source returned nothing; it then
    /// resumes on the next launch like a first import.
    func reimportHistory(of source: any HealthSource) async -> Bool {
        guard historyImport == nil else { return false }
        forgetHistory(of: source)
        lastRecentImport[source.id] = nil
        await importHistoryThenRecent()
        return !missesHistory(source)
    }

    private var appleHealth: (any HealthSource)? { availableSources.first { $0.id == HealthSourceID.appleHealth } }

    public var canReimportAppleHealth: Bool { appleHealth != nil }

    public func reimportAppleHealth() async -> Bool {
        guard let appleHealth else { return false }
        return await reimportHistory(of: appleHealth)
    }

    private var garminSource: GarminSource? { sources.lazy.compactMap { $0 as? GarminSource }.first }

    public var garmin: (any GarminConnection)? { garminSource }

    public func syncGarmin() async {
        guard let garminSource else { return }
        await sourceConnected(garminSource)
    }

    public func disconnectGarmin() {
        guard let garminSource else { return }
        garminSource.disconnect()
        sourceDisconnected(garminSource)
    }

    /// The next history import reads all of it again.
    private func forgetHistory(of source: any HealthSource) {
        source.progress.importedFrom = nil
        source.progress.historyDone = false
        source.progress.rereadsHistory = true
        source.progress.monthTotals = [:]
        triedHistory.remove(source.id)
    }

#if DEBUG && targetEnvironment(simulator)
    /// Throws away results and imports everything again, after seeding sample data.
    public func reimportHistory() async {
        for source in sources {
            let id = source.id
            do { _ = try await withWriter { try await $0.removeResults(of: id) } }
            catch { logger.error("Clearing results failed: \(error.localizedDescription)") }
            forgetHistory(of: source)
        }
        lastRecentImport = [:]
        dataChanged()
        await importHistoryThenRecent()
    }
#endif

    /// Returns whether results changed.
    @discardableResult
    private func importDays(_ days: DateInterval, from source: any HealthSource, scope: ReadScope = .changes) async throws -> Bool {
        try await source.fetch(days, scope: scope)
        // While its history is missing, a source's other days are still to be read, and their results would be partial.
        return try await buildResults(of: source, in: missesHistory(source) ? days : nil)
    }

    /// Makes results for the days whose data changed, in `days` or all of them. One at a time per source: a build that
    /// read older data mustn't save after one that read newer. Returns whether results changed.
    @discardableResult
    private func buildResults(of source: any ResultSource, in days: DateInterval? = nil) async throws -> Bool {
        let previous = builds[source.id]
        let build = Task {
            await previous?.value
            var changed = false
            let id = source.id
            if try await source.mustClearResults() {
                if try await withWriter({ try await $0.removeResults(of: id) }) {
                    changed = true
                    dataChanged()
                }
                try await source.resultsCleared()
            }
            for run in try await source.pendingResults(in: days) {
                let batch = try await source.results(for: run)
                if try await save(batch, from: id) { changed = true }
                try await source.resultsSaved(batch)
            }
            return changed
        }
        builds[source.id] = Task { _ = try? await build.value }
        return try await build.value
    }

    /// Run once, at launch, which iOS may do in the background for a change in Apple Health. A long rebuild mustn't keep the
    /// importer from hearing of it, so updates start in between. Not before the marking: an import would save some results,
    /// and then all of them no longer look missing.
    public func start() async {
        await rebuildResults { await self.startBackgroundUpdates() }
    }

    /// Finishes results that were interrupted, lost, or made by an older version of the app, from stored data and without
    /// a network connection. Marks the days first, then runs `onceMarked`, then makes their results.
    func rebuildResults(onceMarked: () async -> Void = {}) async {
        let changed = await beforeImportEnds {
            var changed = false
            var marked: [any ResultSource] = []
            for source in resultSources where source.isStoreOpen {
                do {
                    let id = source.id
                    try await source.prepareResults(missing: !(try await withWriter { try await $0.hasResults(of: id) }))
                    marked.append(source)
                } catch {
                    logger.error("Preparing results of \(source.id) failed: \(String(describing: error))")
                }
            }
            await onceMarked()
            for source in marked {
                // The history import makes the results of the days it reads.
                if let source = source as? any HealthSource, source.isAvailable, missesHistory(source) { continue }
                do {
                    if try await buildResults(of: source) { changed = true }
                } catch {
                    logger.error("Rebuilding results of \(source.id) failed: \(String(describing: error))")
                }
            }
            return changed
        }
        // Also without a change: an import that ended meanwhile left goal reviews to this.
        await onImportFinished?(ImportReport(storedDataChanged: changed))
    }

    private var resultSources: [any ResultSource] { sources as [any ResultSource] + [fitFiles] }

    /// Reads and keeps FIT files the user picked, and adds what they hold to the results.
    public func importFiles(_ urls: [URL]) async throws -> FITImport {
        startImporting(.fitFiles)
        defer { stopImporting(.fitFiles) }
        do {
            let (files, changed) = try await beforeImportEnds {
                (try await fitFiles.read(urls), try await buildResults(of: fitFiles))
            }
            await onImportFinished?(ImportReport(storedDataChanged: changed))
            return files
        } catch {
            // A goal review may be waiting for this import to end.
            await onImportFinished?(ImportReport())
            throw error
        }
    }

    /// Saves one source's batch on the background `writer`, then, if that changed the store, bumps `revision` so
    /// screens reload. Returns whether it did.
    @discardableResult
    func save(_ batch: HealthBatch, from source: String) async throws -> Bool {
        let calendar = calendar
        let changed = try await withWriter { try await $0.save(batch, from: source, calendar: calendar) }
        if changed { dataChanged() }
        return changed
    }

    private func startImporting(_ name: HealthSourceName) { importing.append(name) }

    private func stopImporting(_ name: HealthSourceName) {
        if let index = importing.firstIndex(of: name) { importing.remove(at: index) }
    }

    /// Live sources, in their default order, that have stored data (#277). Being connected isn't enough: Apple Health
    /// is available on every iPhone, even when the user never allowed Grada to read it, and a source with nothing
    /// stored has nothing to rank.
    public func connectionsInUse() -> [HealthSourceConnection] {
        let context = ModelContext(container)
        return liveSources.filter { source in
            let id = source.id
            var days = FetchDescriptor<DaySummary>(predicate: #Predicate { $0.source == id })
            days.fetchLimit = 1
            var workouts = FetchDescriptor<WorkoutRecord>(predicate: #Predicate { $0.source == id })
            workouts.fetchLimit = 1
            return ((try? context.fetchCount(days)) ?? 0) + ((try? context.fetchCount(workouts)) ?? 0) > 0
        }.map { HealthSourceConnection(id: $0.id, name: Self.name(of: $0)) }
    }

    public var unopenedSources: [HealthSourceName] { resultSources.filter { !$0.isStoreOpen }.map(Self.name) }

    private static func name(of source: any LiveHealthSource) -> HealthSourceName {
        (source as? any HealthSource).map { .named($0.name) } ?? .fitFiles
    }

    /// The user reordered sources: stored rows merge differently, so every screen, report and widget reloads.
    public func priorityChanged() {
        dataChanged()
        Task { await onImportFinished?(ImportReport(shownDataChanged: true)) }
    }

    public func clearReadCache() { readCache.clear() }

    /// Drops the shared reads, then tells screens to reload, so none reloads from what was read before.
    private func dataChanged() {
        readCache.clear()
        revision += 1
    }

    /// Tells screens to reload for live data. Stored reads stay cached: nothing was saved, and live reads last
    /// `ReadCache.liveLifetime`, well under `returnInterval`.
    private func liveDataChanged() {
        revision += 1
    }

    /// Calls the writer from off the main actor; see `offMainActor`.
    @concurrent func withWriter<T: Sendable>(_ work: @Sendable (HealthStoreWriter) async throws -> T) async rethrows -> T {
        try await work(writer)
    }
}
