import Foundation
import GradaDomain
import SwiftData

/// Writes results on its own background context, so a year's day-by-day merging stays off the main actor. The main context
/// sees each save once it is committed. Saves can't interleave: `save` has no suspension point, and the actor runs one call
/// at a time.
@ModelActor
actor HealthStoreWriter {
    /// Makes one source's results for the batch's days exactly what the batch says: one summary per day, its sleeps and its
    /// workouts. Touches only that source's rows, and saves all of it or nothing.
    /// Returns whether the store changed: most refreshes read back what's already stored, and screens, widgets and
    /// notifications only rebuild after a save that changed something (#268).
    @discardableResult
    func save(_ batch: HealthBatch, from source: String, calendar: Calendar) throws -> Bool {
        try modelContext.commit {
            var changes = Changes()
            let calendar = calendar.inTimeZone(batch.timeZone ?? calendar.timeZone)
            try saveDays(batch, from: source, calendar: calendar, &changes)
            try saveSleeps(batch, from: source, calendar: calendar, &changes)
            try saveWorkouts(batch, from: source, &changes)
            return changes.count > 0
        }
    }

    /// Counts what a save changes. Every write goes through `assign`, an insert or a delete, each of which counts here.
    private struct Changes {
        var count = 0

        /// Writes `value` only when it differs from what's stored.
        mutating func assign<Model, Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<Model, Value>, of model: Model, _ value: Value) {
            guard model[keyPath: keyPath] != value else { return }
            model[keyPath: keyPath] = value
            count += 1
        }

        /// Apple Health may add up the same samples in another order, so a value equal but for rounding is unchanged.
        mutating func assign<Model>(_ keyPath: ReferenceWritableKeyPath<Model, Double?>, of model: Model, _ value: Double?) {
            let old = model[keyPath: keyPath]
            if let old, let value, abs(old - value) <= 1e-9 * max(abs(old), 1) { return }
            if old == nil, value == nil { return }
            model[keyPath: keyPath] = value
            count += 1
        }
    }

    private func saveDays(_ batch: HealthBatch, from source: String, calendar: Calendar, _ changes: inout Changes) throws {
        // By key, as a day stored in another time zone starts at a different instant (#118).
        let days = calendar.dayStarts(in: batch.days).map { (day: $0, key: DayKey.make($0, calendar: calendar)) }
        guard let first = days.first?.key, let last = days.last?.key else { return }
        var summaries: [String: DaySummary] = [:]
        for summary in try modelContext.fetch(FetchDescriptor<DaySummary>(
            predicate: #Predicate { $0.source == source && $0.dayKey >= first && $0.dayKey <= last })) {
            if summaries[summary.dayKey] == nil {
                summaries[summary.dayKey] = summary
            } else {
                modelContext.delete(summary)
                changes.count += 1
            }
        }

        let sleepByDay = Dictionary(batch.sleepNights.map { ($0.wakeDay, $0) }, uniquingKeysWith: { first, _ in first })
        let overnightByDay = Dictionary(batch.overnight.map { ($0.wakeDay, $0) }, uniquingKeysWith: { first, _ in first })
        let standByDay = Dictionary(batch.standHours.map { ($0.day, $0.value) }, uniquingKeysWith: { first, _ in first })
        let dailyByDay = batch.daily.mapValues { values in
            Dictionary(values.map { ($0.day, $0.value) }, uniquingKeysWith: { first, _ in first })
        }

        for (day, key) in days {
            let metrics = dailyByDay.compactMapValues { $0[day] ?? nil }
            let stand = standByDay[day] ?? nil
            let sleep = sleepByDay[day]
            let overnight = overnightByDay[day]
            let hasData = !metrics.isEmpty || stand != nil || sleep != nil || overnight != nil
            guard let summary = summaries[key] ?? (hasData ? DaySummary(day: day, dayKey: key, source: source) : nil) else { continue }
            let before = changes.count
            if summaries[key] == nil {
                modelContext.insert(summary)
                changes.count += 1
            }
            // Every metric, so one the source no longer has for the day is cleared.
            for metric in QuantityMetric.allCases { changes.assign(DaySummary.keyPath(for: metric), of: summary, metrics[metric]) }
            changes.assign(\.standHours, of: summary, stand)
            for (keyPath, value) in DaySummary.sleepFields(sleep) { changes.assign(keyPath, of: summary, value) }
            changes.assign(\.overnightHRV, of: summary, overnight?.hrv)
            changes.assign(\.sleepingHeartRate, of: summary, overnight?.heartRate)
            changes.assign(\.bedtime, of: summary, overnight?.bedtime)
            changes.assign(\.wakeTime, of: summary, overnight?.wakeTime)
            changes.assign(\.hrvMethod, of: summary, metrics[.hrv] != nil || overnight?.hrv != nil ? batch.hrvMethod?.rawValue : nil)
            changes.assign(\.origins, of: summary, batch.origins.reduce(into: [:]) { origins, entry in
                if let names = entry.value[day], !names.isEmpty { origins[entry.key.rawValue] = names }
            })
            changes.assign(\.day, of: summary, day)
            changes.assign(\.timeZone, of: summary, calendar.timeZone.identifier)
            changes.assign(\.version, of: summary, batch.version)
            if changes.count != before { summary.updatedAt = .now }
        }
    }

    private func saveSleeps(_ batch: HealthBatch, from source: String, calendar: Calendar, _ changes: inout Changes) throws {
        let keys = calendar.dayKeys(in: batch.days)
        guard let first = keys.first, let last = keys.last else { return }
        var stored: [Date: SleepSession] = [:]
        for session in try modelContext.fetch(FetchDescriptor<SleepSession>(
            predicate: #Predicate { $0.source == source && $0.dayKey >= first && $0.dayKey <= last })) {
            if let twin = stored.updateValue(session, forKey: session.start) {
                modelContext.delete(twin)
                changes.count += 1
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for sleep in batch.sleepSessions {
            let key = DayKey.make(sleep.wakeDay, calendar: calendar)
            let periods = try encoder.encode(sleep.periods)
            if let session = stored.removeValue(forKey: sleep.start) {
                changes.assign(\.dayKey, of: session, key)
                changes.assign(\.end, of: session, sleep.end)
                changes.assign(\.periods, of: session, periods)
                changes.assign(\.origin, of: session, sleep.origin)
                changes.assign(\.timeZone, of: session, calendar.timeZone.identifier)
                changes.assign(\.version, of: session, batch.version)
            } else {
                modelContext.insert(SleepSession(sleep, periods: periods, source: source, dayKey: key,
                                                 timeZone: calendar.timeZone.identifier, version: batch.version))
                changes.count += 1
            }
        }
        for session in stored.values {
            modelContext.delete(session)
            changes.count += 1
        }
    }

    private func saveWorkouts(_ batch: HealthBatch, from source: String, _ changes: inout Changes) throws {
        let span = batch.workoutSpan ?? batch.days
        let start = span.start, end = span.end
        var stored: [String: WorkoutRecord] = [:]
        func add(_ records: [WorkoutRecord]) {
            for record in records where stored[record.healthID]?.persistentModelID != record.persistentModelID {
                if stored[record.healthID] == nil { stored[record.healthID] = record } else {
                    modelContext.delete(record)
                    changes.count += 1
                }
            }
        }
        add(try modelContext.fetch(FetchDescriptor<WorkoutRecord>(
            predicate: #Predicate { $0.source == source && $0.start >= start && $0.start < end })))
        // Also a workout stored under a start its source has corrected since.
        let ids = Array(Set(batch.workouts.map(\.id)).subtracting(stored.keys))
        for first in stride(from: 0, to: ids.count, by: 400) {
            let some = Array(ids[first..<min(first + 400, ids.count)])
            add(try modelContext.fetch(FetchDescriptor<WorkoutRecord>(predicate: #Predicate { $0.source == source && some.contains($0.healthID) })))
        }
        let current = Dictionary(batch.workouts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for var workout in current.values {
            workout.source = source
            if let record = stored.removeValue(forKey: workout.id) {
                changes.assign(\.start, of: record, workout.start)
                changes.assign(\.duration, of: record, workout.duration)
                changes.assign(\.name, of: record, workout.storedName ?? "")
                changes.assign(\.symbol, of: record, workout.symbol)
                changes.assign(\.energyKcal, of: record, workout.energyKcal)
                changes.assign(\.averageHeartRate, of: record, workout.averageHeartRate)
                changes.assign(\.origin, of: record, workout.origin)
                changes.assign(\.activityType, of: record, workout.activityType)
                changes.assign(\.version, of: record, batch.version)
            } else {
                let record = WorkoutRecord(workout)
                record.version = batch.version
                modelContext.insert(record)
                changes.count += 1
            }
        }
        for record in stored.values {
            modelContext.delete(record)
            changes.count += 1
        }
    }

    /// Removes every result of `source`. Returns whether there were any.
    func removeResults(of source: String) throws -> Bool {
        try modelContext.commit {
            guard try hasResults(of: source) else { return false }
            try modelContext.delete(model: DaySummary.self, where: #Predicate { $0.source == source })
            try modelContext.delete(model: SleepSession.self, where: #Predicate { $0.source == source })
            try modelContext.delete(model: WorkoutRecord.self, where: #Predicate { $0.source == source })
            return true
        }
    }

    func hasResults(of source: String) throws -> Bool {
        var days = FetchDescriptor<DaySummary>(predicate: #Predicate { $0.source == source })
        days.fetchLimit = 1
        var workouts = FetchDescriptor<WorkoutRecord>(predicate: #Predicate { $0.source == source })
        workouts.fetchLimit = 1
        return try modelContext.fetchCount(days) + modelContext.fetchCount(workouts) > 0
    }

    /// Whether `source` has a reading or a workout in `days`.
    func hasReadings(of source: String, in days: DateInterval, calendar: Calendar) throws -> Bool {
        let keys = calendar.dayKeys(in: days)
        guard let first = keys.first, let last = keys.last else { return false }
        let start = days.start, end = days.end
        let summaries = FetchDescriptor<DaySummary>(predicate: #Predicate { $0.source == source && $0.dayKey >= first && $0.dayKey <= last })
        let workouts = FetchDescriptor<WorkoutRecord>(predicate: #Predicate { $0.source == source && $0.start >= start && $0.start < end })
        return try modelContext.fetch(summaries).contains { StoredDay($0).hasReading } || modelContext.fetchCount(workouts) > 0
    }
}
