import Combine
import Foundation
import GradaDomain
import Observation
import os
import SwiftData

/// One stored goal change. Defaults on every property and no unique constraints keep it ready for
/// CloudKit sync, like `DaySummary`.
@Model
final class GoalChange {
    var metricRawValue: String = ""
    var value: Double = 0
    var effectiveFrom: Date = Date.distantPast
    var reasonRawValue: String = ""
    var observationCount: Int = 0
    var reviewBoundary: Date?
    var strongWeeks: Int = 0

    init(_ entry: GoalEntry) {
        update(from: entry)
    }

    /// Stored values as they are, for moving goals between stores.
    init(metricRawValue: String, value: Double, effectiveFrom: Date, reasonRawValue: String,
         observationCount: Int, reviewBoundary: Date?, strongWeeks: Int) {
        self.metricRawValue = metricRawValue
        self.value = value
        self.effectiveFrom = effectiveFrom
        self.reasonRawValue = reasonRawValue
        self.observationCount = observationCount
        self.reviewBoundary = reviewBoundary
        self.strongWeeks = strongWeeks
    }

    func update(from entry: GoalEntry) {
        metricRawValue = entry.metric.rawValue
        value = entry.value
        effectiveFrom = entry.effectiveFrom
        reasonRawValue = entry.reason.rawValue
        observationCount = entry.observationCount
        review = entry.review
    }

    var review: GoalReview? {
        get { reviewBoundary.map { GoalReview(boundary: $0, strongWeeks: strongWeeks) } }
        set {
            reviewBoundary = newValue?.boundary
            strongWeeks = newValue?.strongWeeks ?? 0
        }
    }

    var entry: GoalEntry? {
        guard let metric = GoalMetric(rawValue: metricRawValue), let reason = GoalEntry.Reason(rawValue: reasonRawValue) else { return nil }
        return GoalEntry(metric: metric, value: value, effectiveFrom: effectiveFrom, reason: reason,
                         observationCount: observationCount, review: review)
    }
}

extension GoalHistory {
    /// Every goal change stored in `context`. Everything but the store reads `GoalStore.history` instead.
    init(context: ModelContext) throws {
        self.init(try context.fetch(FetchDescriptor<GoalChange>()).compactMap(\.entry))
    }
}

/// `GoalStore.recalibrateIfNeeded` or `adjustIfNeeded` saved nothing: the data it read is outdated.
public struct OutdatedGoalDataError: Error {}

/// Reads and writes goals, and runs the weekly adjustment. One instance, created in `GradaApp`, serves every screen,
/// the imports, the notifications and the widgets.
@Observable
public final class GoalStore: GoalsStore {
    private typealias GoalUpdate = (change: GoalChange?, entry: GoalEntry)

    /// Every stored goal change, kept up to date with the store.
    public var history: GoalHistory {
        var history = stored
        history.calendar = calendar
        return history
    }

    private var stored = GoalHistory()
    private let container: ModelContainer
    private let source: HealthDataSource
    @ObservationIgnored private var changes: AnyCancellable?

    private var context: ModelContext { container.mainContext }
    /// Read on each use: the store outlives a change of time zone.
    private var calendar: Calendar { .current }
    private var today: Date { calendar.startOfDay(for: .now) }

    init(container: ModelContainer, source: HealthDataSource) {
        self.container = container
        self.source = source
        refresh()
        changes = ModelStores.changes(in: container).sink { [weak self] in self?.refresh() }
    }

    /// A failed read keeps the goals already loaded: without any, the app would start onboarding again.
    private func refresh() {
        do {
            let latest = try GoalHistory(context: context)
            if latest != stored { stored = latest }
        } catch {
            Logger(subsystem: "Grada", category: "Goals").error("Reading goals failed: \(error.localizedDescription)")
        }
    }

    public func calibration() async throws -> [GoalMetric: GoalCalibration] {
        try await calibration(for: Set(GoalMetric.allCases))
    }

    /// First-run setup also accepts an empty result after a failed read. Existing goals keep their ownership.
    public func finishCalibration(_ calibration: [GoalMetric: GoalCalibration]) throws {
        let latest = try latestGoals()
        var results = calibration
        if latest.isEmpty {
            for metric in GoalMetric.allCases where results[metric] == nil {
                results[metric] = .starting(metric)
            }
        }
        try save(calibrationUpdates(results, latest: latest, seedMissing: latest.isEmpty))
    }

    /// Calibrates goals that are still learning. Once calibrated they stay so, whatever data comes later, so `isCurrent`
    /// is evaluated right before saving, as in `adjustIfNeeded`, and this throws `OutdatedGoalDataError` if it's false
    /// (#337).
    @discardableResult
    public func recalibrateIfNeeded(isCurrent: @autoclosure () -> Bool = true) async throws -> Bool {
        let pending = try latestGoals().compactMap { metric, change in
            change.entry?.reason == .learning ? metric : nil
        }
        guard !pending.isEmpty else { return false }
        let results: [GoalMetric: GoalCalibration]
        do {
            results = try await calibration(for: Set(pending))
        } catch let error as GoalCalibrationReadError {
            guard isCurrent() else { throw OutdatedGoalDataError() }
            try save(calibrationUpdates(error.partial, latest: latestGoals(), seedMissing: false))
            throw error
        }
        guard isCurrent() else { throw OutdatedGoalDataError() }
        let updates = try calibrationUpdates(results, latest: latestGoals(), seedMissing: false)
        try save(updates)
        return !updates.isEmpty
    }

    /// Replaces the activity goals supplied by a preset, starting today.
    public func start(with goals: [GoalMetric: Double], reason: GoalEntry.Reason) throws {
        let latest = try latestGoals()
        let day = today
        let updates = goals.map { metric, value in
            let entry = GoalEntry(metric: metric, value: metric.rounded(value), effectiveFrom: day, reason: reason)
            return (sameDay(latest[metric], as: day), entry)
        }
        try save(updates)
    }

    /// The user's own value, holding for a week before automatic adjustment continues from it.
    public func edit(_ metric: GoalMetric, to value: Double) throws {
        let latest = try latestGoals()[metric]
        let entry = GoalEntry(metric: metric, value: metric.rounded(value), effectiveFrom: today, reason: .edit)
        try save([(sameDay(latest, as: entry.effectiveFrom), entry)])
    }

    /// Saves due reviews, evaluating recovery only when a representable increase is possible. A saved review is final, so
    /// `isCurrent` is evaluated right before, with nothing awaited in between: whether the data read still holds. If not,
    /// this throws `OutdatedGoalDataError` (#333).
    @discardableResult
    public func adjustIfNeeded(isCurrent: @autoclosure () -> Bool = true,
                               increaseVeto: () async throws -> Bool = { false }) async throws -> Bool {
        let day = today
        let due = try dueGoals(on: day)
        guard !due.isEmpty else { return false }
        let weekStart = Goals.weekStart(on: day, calendar: calendar)
        var values: [GoalMetric: [Date: Double]] = [:]
        for (metric, change) in due {
            guard let entry = change.entry else { continue }
            let first = metric == .workouts
                ? calendar.dayStart(byAdding: -7 * metric.calibrationWindow, to: weekStart)
                : calendar.dayStart(byAdding: -7, to: Goals.nextReview(for: entry, today: day, calendar: calendar))
            values[metric] = try await activityValues(metric, from: first, before: weekStart, today: day)
        }
        // Re-read after the measurements and recovery, since another refresh or edit can finish while they load.
        let canIncrease = try dueGoals(on: day).values.contains { change in
            guard let entry = change.entry, let daily = values[entry.metric] else { return false }
            let changes = Goals.review(entry, daily: daily, today: day, calendar: calendar, increaseVeto: false).changes
            let earlier = [entry.value] + changes.map(\.value)
            return zip(earlier, changes).contains { $0 < $1.value }
        }
        let veto = canIncrease ? try await increaseVeto() : false
        var updates: [GoalUpdate] = []
        for (metric, change) in try dueGoals(on: day) {
            guard let entry = change.entry, let daily = values[metric] else { continue }
            let outcome = Goals.review(entry, daily: daily, today: day, calendar: calendar, increaseVeto: veto)
            if let last = outcome.changes.last {
                updates.append(contentsOf: outcome.changes.dropLast().map { (nil, $0) })
                var reviewed = last
                reviewed.review = outcome.latestReview
                updates.append((nil, reviewed))
            } else if outcome.latestReview != entry.review {
                var reviewed = entry
                reviewed.review = outcome.latestReview
                updates.append((change, reviewed))
            }
        }
        // Another review may have saved meanwhile, which leaves nothing to check.
        guard updates.isEmpty || isCurrent() else { throw OutdatedGoalDataError() }
        try save(updates)
        return !updates.isEmpty
    }

    private func latestGoals() throws -> [GoalMetric: GoalChange] {
        let changes = try context.fetch(FetchDescriptor<GoalChange>(sortBy: [SortDescriptor(\.effectiveFrom)]))
        return Dictionary(changes.compactMap { change in change.entry.map { ($0.metric, change) } },
                          uniquingKeysWith: { _, latest in latest })
    }

    private func dueGoals(on day: Date) throws -> [GoalMetric: GoalChange] {
        try latestGoals().filter { metric, change in
            guard metric != .sleep, let entry = change.entry, entry.reason != .learning else { return false }
            return Goals.nextReview(for: entry, today: day, calendar: calendar) <= day
        }
    }

    private func sameDay(_ change: GoalChange?, as day: Date) -> GoalChange? {
        change?.effectiveFrom == day ? change : nil
    }

    private func save(_ updates: [GoalUpdate]) throws {
        guard !updates.isEmpty else { return }
        var previous: [(GoalChange, GoalEntry)] = []
        var inserted: [GoalChange] = []
        for (change, entry) in updates {
            if let change, let old = change.entry {
                previous.append((change, old))
                change.update(from: entry)
            } else {
                let row = GoalChange(entry)
                context.insert(row)
                inserted.append(row)
            }
        }
        do {
            try context.save()
        } catch {
            // Leave unrelated pending changes in the shared context alone.
            for (row, entry) in previous.reversed() { row.update(from: entry) }
            for row in inserted { context.delete(row) }
            throw error
        }
        refresh()
    }

    private func calibrationUpdates(_ results: [GoalMetric: GoalCalibration], latest: [GoalMetric: GoalChange],
                                    seedMissing: Bool) -> [GoalUpdate] {
        let day = today
        return results.compactMap { metric, result in
            let change = latest[metric]
            if let change {
                guard var existing = change.entry, existing.reason == .learning else { return nil }
                if result.isLearning {
                    guard existing.observationCount != result.observationCount else { return nil }
                    existing.observationCount = result.observationCount
                    return (change, existing)
                }
            } else if !seedMissing {
                return nil
            }
            let entry = GoalEntry(metric: metric, value: result.value, effectiveFrom: day,
                                  reason: result.isLearning ? .learning : .calibrated,
                                  observationCount: result.observationCount)
            return (sameDay(change, as: day), entry)
        }
    }

    private func calibration(for metrics: Set<GoalMetric>) async throws -> [GoalMetric: GoalCalibration] {
        let day = today
        var results: [GoalMetric: GoalCalibration] = [:]
        var firstError: (any Error)?
        for metric in GoalMetric.allCases where metrics.contains(metric) {
            try Task.checkCancellation()
            do {
                results[metric] = try await calibration(for: metric, on: day)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        try Task.checkCancellation()
        if let firstError { throw GoalCalibrationReadError(partial: results, underlying: firstError) }
        return results
    }

    private func calibration(for metric: GoalMetric, on day: Date) async throws -> GoalCalibration {
        if metric == .sleep {
            let nights = try await source.sleepNights(days: SleepNeed.learningDays)
            return GoalCalibration.sleep(nights: nights, today: day, age: try await source.age(), calendar: calendar)
        }
        let end = metric.isWeekly ? Goals.weekStart(on: day, calendar: calendar) : day
        let days = metric.calibrationWindow * (metric.isWeekly ? 7 : 1)
        let first = calendar.dayStart(byAdding: -days, to: end)
        let daily = try await activityValues(metric, from: first, before: end, today: day)
        return GoalCalibration.activity(metric, daily: daily, today: day, calendar: calendar)
    }

    private func activityValues(_ metric: GoalMetric, from first: Date, before end: Date, today: Date) async throws -> [Date: Double] {
        let days = calendar.days(from: first, to: today) + 1
        let series: [DayValue]
        switch metric {
        case .steps: series = try await source.daily(.steps, days: days)
        case .floors: series = try await source.daily(.floors, days: days)
        case .activeEnergy: series = try await source.daily(.activeEnergy, days: days)
        case .intensityMinutes: series = try await IntensityMinutes.byDay(days, source: source, calendar: calendar, now: .now)
        case .workouts:
            let workouts = try await source.workouts(days: days)
            let steps = try await source.daily(.steps, days: days)
            return Goals.workoutDays(workouts, steps: steps, from: first, before: end, calendar: calendar)
        case .sleep: return [:]
        }
        return Dictionary(series.compactMap { reading -> (Date, Double)? in
            guard reading.day >= first, reading.day < end, let value = reading.value else { return nil }
            return (reading.day, value)
        }, uniquingKeysWith: { first, _ in first })
    }
}
