import Foundation
import GradaDomain
import SwiftData

/// Writes imported health data on its own background context, so a year-long history import's day-by-day merging
/// stays off the main actor. The main context sees each save once it is committed. Saves can't interleave:
/// `save` has no suspension point, and the actor runs one call at a time.
@ModelActor
actor HealthStoreWriter {
    /// Upserts one source's batch: one summary per day, one record per workout. Touches only that
    /// source's rows. Removes duplicates (e.g. from two devices importing the same history) and
    /// workouts deleted from the source. With `merging`, as for file imports that each hold only some
    /// days and kinds of data, values and workouts the batch lacks are kept instead.
    /// Returns whether the store changed: most refreshes read back what's already stored, and screens, widgets and
    /// notifications only rebuild after a save that changed something (#268).
    @discardableResult
    func save(_ batch: HealthBatch, from source: String, merging: Bool, calendar: Calendar) throws -> Bool {
        let start = batch.days.start, end = batch.days.end
        // A day stored in another time zone starts at a different instant, so look a day either side and match
        // rows by `dayKey`; otherwise an edge day after travel gets a second row (#118).
        let fetchStart = calendar.dayStart(byAdding: -1, to: start)
        let fetchEnd = calendar.dayStart(byAdding: 1, to: end)
        // Every write goes through `assign`, an insert or a delete, each of which counts here.
        var changes = 0

        var summaries: [String: DaySummary] = [:]
        let summaryDescriptor = FetchDescriptor<DaySummary>(
            predicate: #Predicate { $0.source == source && $0.day >= fetchStart && $0.day < fetchEnd }
        )
        for summary in try modelContext.fetch(summaryDescriptor) {
            if summaries[summary.dayKey] == nil {
                summaries[summary.dayKey] = summary
            } else {
                modelContext.delete(summary)
                changes += 1
            }
        }

        let sleepByDay = Dictionary(batch.sleepNights.map { ($0.wakeDay, $0) }, uniquingKeysWith: { first, _ in first })
        let overnightByDay = Dictionary(batch.overnight.map { ($0.wakeDay, $0) }, uniquingKeysWith: { first, _ in first })
        let standByDay = Dictionary(batch.standHours.map { ($0.day, $0.value) }, uniquingKeysWith: { first, _ in first })
        let dailyByDay = batch.daily.mapValues { values in
            Dictionary(values.map { ($0.day, $0.value) }, uniquingKeysWith: { first, _ in first })
        }

        func update<Value>(_ new: Value?, keeping old: Value?) -> Value? { merging ? new ?? old : new }
        /// Writes `value` only when it differs from what's stored.
        func assign<Model, Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<Model, Value>, of model: Model, _ value: Value) {
            guard model[keyPath: keyPath] != value else { return }
            model[keyPath: keyPath] = value
            changes += 1
        }
        /// Apple Health may add up the same samples in another order, so a value equal but for rounding is unchanged.
        func assign<Model>(_ keyPath: ReferenceWritableKeyPath<Model, Double?>, of model: Model, _ value: Double?) {
            let old = model[keyPath: keyPath]
            if let old, let value, abs(old - value) <= 1e-9 * max(abs(old), 1) { return }
            if old == nil, value == nil { return }
            model[keyPath: keyPath] = value
            changes += 1
        }

        var day = start
        while day < end {
            let key = DayKey.make(day, calendar: calendar)
            let metrics = dailyByDay.mapValues { $0[day] ?? nil }
            let stand = standByDay[day] ?? nil
            let sleep = sleepByDay[day]
            let overnight = overnightByDay[day]
            let hasData = metrics.values.contains { $0 != nil } || stand != nil || sleep != nil || overnight != nil

            if let summary = summaries[key] ?? (hasData ? DaySummary(day: day, dayKey: key, source: source) : nil) {
                let before = changes
                if summaries[key] == nil {
                    modelContext.insert(summary)
                    changes += 1
                }
                for (metric, value) in metrics {
                    assign(DaySummary.keyPath(for: metric), of: summary, update(value, keeping: summary.value(for: metric)))
                }
                assign(\.standHours, of: summary, update(stand, keeping: summary.standHours))
                if sleep != nil || !merging {
                    for (keyPath, value) in DaySummary.sleepFields(sleep) { assign(keyPath, of: summary, value) }
                }
                assign(\.overnightHRV, of: summary, update(overnight?.hrv, keeping: summary.overnightHRV))
                assign(\.sleepingHeartRate, of: summary, update(overnight?.heartRate, keeping: summary.sleepingHeartRate))
                assign(\.bedtime, of: summary, update(overnight?.bedtime, keeping: summary.bedtime))
                assign(\.wakeTime, of: summary, update(overnight?.wakeTime, keeping: summary.wakeTime))
                let origins: [String: [String]] = batch.origins.reduce(into: [:]) { origins, entry in
                    if let names = entry.value[day], !names.isEmpty { origins[entry.key.rawValue] = names }
                }
                assign(\.origins, of: summary,
                       merging ? summary.origins.merging(origins) { Array(Set($0 + $1)).sorted() } : origins)
                if changes != before { summary.updatedAt = .now }
            }
            day = calendar.dayStart(byAdding: 1, to: day)
        }

        let fetched = Dictionary(batch.workouts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var kept = Set<String>()
        let workoutDescriptor = FetchDescriptor<WorkoutRecord>(
            predicate: #Predicate { $0.source == source && $0.start >= start && $0.start < end }
        )
        for record in try modelContext.fetch(workoutDescriptor) {
            if let workout = fetched[record.healthID] {
                if kept.insert(record.healthID).inserted {
                    assign(\.origin, of: record, workout.origin)
                    // Workouts stored before their type was kept get it the next time they're read (#196).
                    if let type = workout.activityType { assign(\.activityType, of: record, type) }
                } else {
                    modelContext.delete(record)
                    changes += 1
                }
            } else if !merging {
                modelContext.delete(record)
                changes += 1
            }
        }
        for var workout in fetched.values where !kept.contains(workout.id) {
            workout.source = source
            modelContext.insert(WorkoutRecord(workout))
            changes += 1
        }

        guard changes > 0 else { return false }
        try modelContext.save()
        return true
    }
}
