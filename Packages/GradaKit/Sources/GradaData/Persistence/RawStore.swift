import Foundation
import GradaDomain
import SwiftData

/// One named value of a source's import state, such as its sync position. Each raw store has its own model for it.
nonisolated protocol ImportStateRow: PersistentModel {
    var name: String { get }
    var value: Data { get set }
    init(name: String, value: Data)
}

nonisolated enum ImportStateName {
    static let pending = "pending"
    static let progress = "progress"
}

/// The days whose results are older than the stored data. Saved together with the data, so a crash can't lose them.
nonisolated struct PendingDays: Codable, Equatable {
    /// Counts changes; each day keeps the one that last touched it.
    var revision = 0
    var days: [String: Int] = [:]
    /// The conversion the results were last asked for with; nil in a new store.
    var version: Int?
    /// Set when the current results belong to another account.
    var clearsFirst = false

    mutating func add(_ keys: some Collection<String>) {
        guard !keys.isEmpty else { return }
        revision += 1
        for key in keys { days[key] = revision }
    }

    /// Forgets the days in `keys` that haven't changed since `revision`.
    mutating func remove(_ keys: some Sequence<String>, through revision: Int) {
        for key in keys where days[key].map({ $0 <= revision }) == true { days[key] = nil }
    }

    /// Longest run of days converted at once: a year of heart rate is a lot to hold.
    static let longestRun = 92

    /// The pending days as runs, newest first. A day is in the time zone `timeZones` has for it, else `calendar`'s.
    func runs(in window: DateInterval?, calendar: Calendar, timeZones: [String: String] = [:]) -> [ResultDays] {
        var keys = days.keys.sorted(by: >)
        if let window {
            let wanted = Set(calendar.dayStarts(in: window).map { DayKey.make($0, calendar: calendar) })
            keys.removeAll { !wanted.contains($0) }
        }
        var runs: [(first: Date, end: Date, calendar: Calendar, count: Int)] = []
        var calendars: [String: Calendar] = [:]
        for key in keys {
            let zone = timeZones[key] ?? calendar.timeZone.identifier
            let dayCalendar = calendars[zone] ?? {
                var other = calendar
                other.timeZone = TimeZone(identifier: zone) ?? calendar.timeZone
                calendars[zone] = other
                return other
            }()
            guard let day = DayKey.date(key, calendar: dayCalendar) else { continue }
            let next = dayCalendar.dayStart(byAdding: 1, to: day)
            if let last = runs.last, last.first == next, last.calendar.timeZone == dayCalendar.timeZone, last.count < Self.longestRun {
                runs[runs.count - 1].first = day
                runs[runs.count - 1].count += 1
            } else {
                runs.append((day, next, dayCalendar, 1))
            }
        }
        return runs.map { ResultDays(days: DateInterval(start: $0.first, end: $0.end), timeZone: $0.calendar.timeZone) }
    }
}

nonisolated extension Calendar {
    func inTimeZone(_ zone: TimeZone) -> Calendar {
        var calendar = self
        calendar.timeZone = zone
        return calendar
    }

    /// The keys of the days in `interval`.
    func dayKeys(in interval: DateInterval) -> [String] {
        dayStarts(in: interval).map { DayKey.make($0, calendar: self) }
    }
}

extension ModelContext {
    /// Saves everything `work` changes, or nothing: after a failure a later save mustn't pick up what's left (#339).
    nonisolated func commit<T>(_ work: () throws -> T) throws -> T {
        do {
            let result = try work()
            if hasChanges { try save() }
            return result
        } catch {
            rollback()
            throw error
        }
    }

    nonisolated func state<Row: ImportStateRow, Value: Decodable>(_ name: String, in rows: Row.Type) throws -> Value? {
        // Filtered here, not in the store: a predicate can't use a protocol's property, and there are only a few rows.
        try fetch(FetchDescriptor<Row>()).first { $0.name == name }.map { try JSONDecoder().decode(Value.self, from: $0.value) }
    }

    nonisolated func setState<Row: ImportStateRow, Value: Encodable>(_ name: String, _ value: Value, in rows: Row.Type) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(value)
        if let row = try fetch(FetchDescriptor<Row>()).first(where: { $0.name == name }) {
            if row.value != data { row.value = data }
        } else {
            insert(Row(name: name, value: data))
        }
    }
}

/// What the stores of original data share: the list of days whose results are out of date.
protocol RawStore: ModelActor {
    associatedtype StateRow: ImportStateRow
    /// Increase it when the conversion to results changes, so stored results are made again.
    static var resultsVersion: Int { get }
    /// Every day with stored data that has results.
    func allDays(calendar: Calendar) throws -> Set<String>
}

extension RawStore {
    var pending: PendingDays { get throws { try modelContext.state(ImportStateName.pending, in: StateRow.self) ?? PendingDays() } }

    func setPending(_ pending: PendingDays) throws {
        try modelContext.setState(ImportStateName.pending, pending, in: StateRow.self)
    }

    /// For use inside `ModelContext.commit`, with the data that makes the days' results out of date.
    func addPending(_ keys: some Collection<String>) throws {
        guard !keys.isEmpty else { return }
        var pending = try pending
        pending.add(keys)
        try setPending(pending)
    }

    func prepareResults(missing: Bool, calendar: Calendar) throws {
        try modelContext.commit {
            var pending = try pending
            guard missing || pending.version != Self.resultsVersion else { return }
            pending.version = Self.resultsVersion
            pending.add(try allDays(calendar: calendar))
            try setPending(pending)
        }
    }

    func resultsSaved(_ batch: HealthBatch, calendar: Calendar) throws {
        try modelContext.commit {
            var pending = try pending
            pending.remove(calendar.inTimeZone(batch.timeZone ?? calendar.timeZone).dayKeys(in: batch.days), through: batch.revision)
            try setPending(pending)
        }
    }

    func mustClearResults() throws -> Bool { try pending.clearsFirst }

    func resultsCleared() throws {
        try modelContext.commit {
            var pending = try pending
            pending.clearsFirst = false
            try setPending(pending)
        }
    }
}

/// Runs `work` off the main actor. A `@ModelActor` called from the main thread runs there, not on its own queue, so the
/// hop has to come first.
@concurrent nonisolated func offMainActor<T: Sendable>(_ work: @Sendable () async throws -> T) async rethrows -> T {
    try await work()
}

/// `ImportProgress` kept in a source's raw store, and in memory, since the importer asks for it often.
final class ProgressStore<Row: ImportStateRow> {
    private let container: ModelContainer
    private var loaded: (name: String, progress: ImportProgress)?

    init(container: ModelContainer) { self.container = container }

    subscript(name: String) -> ImportProgress {
        get {
            if let loaded, loaded.name == name { return loaded.progress }
            let progress: ImportProgress = (try? ModelContext(container).state(name, in: Row.self)) ?? ImportProgress()
            loaded = (name, progress)
            return progress
        }
        set {
            guard newValue != self[name] else { return }
            loaded = (name, newValue)
            // Its own row, which no other context writes. A failed save only makes the next launch import more again.
            let context = ModelContext(container)
            try? context.commit { try context.setState(name, newValue, in: Row.self) }
        }
    }
}
