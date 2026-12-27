import Foundation
import GradaDomain
import SwiftData

/// The original samples of one Apple Health type that started on one UTC day. Not a row per sample: years of heart rate
/// are close to a million.
@Model
nonisolated final class AppleSampleBatch {
    /// The HealthKit type identifier.
    var type: String
    /// Days since 1970 in UTC, so the batch a sample belongs to never depends on where the phone is.
    var utcDay: Int
    /// The unit of the samples' values; empty for categories.
    var unit: String
    var count: Int
    /// 16 bytes per sample, in the samples' order and uncompressed: a deletion names only the sample's UUID.
    var uuids: Data
    /// `AppleSampleColumns`, compressed.
    var columns: Data

    init(type: String, utcDay: Int, unit: String) {
        self.type = type
        self.utcDay = utcDay
        self.unit = unit
        count = 0
        uuids = Data()
        columns = Data()
    }

    static func utcDay(of date: Date) -> Int { Int((date.timeIntervalSince1970 / 86_400).rounded(.down)) }
}

/// An original Apple Health workout, with the statistics HealthKit keeps for it.
@Model
nonisolated final class AppleWorkout {
    var uuid: String
    var start: Date
    var end: Date
    /// Seconds, without pauses.
    var duration: TimeInterval
    var activityType: Int
    var energyKcal: Double?
    var averageHeartRate: Double?
    var maxHeartRate: Double?
    /// Meters, of whichever distance the workout measured.
    var distance: Double?
    var appName: String
    var appID: String
    var appVersion: String?
    var productType: String?
    var deviceName: String?
    var deviceModel: String?
    /// A property list.
    var metadata: Data?

    init(_ workout: AppleWorkoutData) {
        uuid = workout.uuid
        start = workout.start
        end = workout.end
        duration = workout.duration
        activityType = workout.activityType
        energyKcal = workout.energyKcal
        averageHeartRate = workout.averageHeartRate
        maxHeartRate = workout.maxHeartRate
        distance = workout.distance
        appName = workout.app.name
        appID = workout.app.id
        appVersion = workout.app.version
        productType = workout.app.productType
        deviceName = workout.deviceName
        deviceModel = workout.deviceModel
        metadata = workout.metadata
    }

    var data: AppleWorkoutData {
        AppleWorkoutData(uuid: uuid, start: start, end: end, duration: duration, activityType: activityType, energyKcal: energyKcal,
                         averageHeartRate: averageHeartRate, maxHeartRate: maxHeartRate, distance: distance,
                         app: AppleApp(id: appID, name: appName, version: appVersion, productType: productType),
                         deviceName: deviceName, deviceModel: deviceModel, metadata: metadata)
    }
}

/// HealthKit's own totals of one day, merged across apps by the user's order in the Health app. They can't be worked out
/// from the samples.
@Model
nonisolated final class AppleDailyTotal {
    /// "yyyy-MM-dd" in `timeZone`.
    var dayKey: String
    var timeZone: String
    /// By `DataKind` raw value, in the metric's display unit.
    var values: [String: Double] = [:]
    /// The apps and devices that added to each total.
    var origins: [String: [String]] = [:]

    init(dayKey: String, timeZone: String) {
        self.dayKey = dayKey
        self.timeZone = timeZone
    }
}

@Model
nonisolated final class AppleImportState: ImportStateRow {
    var name: String
    var value: Data
    init(name: String, value: Data) {
        self.name = name
        self.value = value
    }
}

nonisolated struct AppleApp: Codable, Hashable, Sendable {
    /// The bundle identifier, which for Apple's own data differs per device.
    var id: String
    var name: String
    var version: String?
    var productType: String?
    var system: String?
}

nonisolated struct AppleDevice: Codable, Hashable, Sendable {
    var name: String?
    var manufacturer: String?
    var model: String?
    var hardware: String?
    var firmware: String?
    var software: String?
    var localID: String?
    var udi: String?
}

nonisolated struct AppleSample: Equatable, Sendable {
    var uuid: UUID
    var start: Date
    var end: Date
    /// In the type's unit, or the category's raw value.
    var value: Double
    var app: AppleApp
    /// Many apps give none, so nothing may depend on it.
    var device: AppleDevice?
    /// A property list.
    var metadata: Data?

    var origin: String { AppleSample.originName(app: app.name, device: device?.name) }

    /// The name Apple Health shows for a source, plus the device when it says more, e.g.
    /// "Garmin Connect · Forerunner 265". Apple's own sources are already named after the device.
    static func originName(app: String, device: String?) -> String {
        guard let device, !device.isEmpty, !app.localizedCaseInsensitiveContains(device) else { return app }
        return "\(app) · \(device)"
    }
}

nonisolated struct AppleWorkoutData: Equatable, Sendable {
    var uuid: String
    var start: Date
    var end: Date
    var duration: TimeInterval
    var activityType: Int
    var energyKcal: Double?
    var averageHeartRate: Double?
    var maxHeartRate: Double?
    var distance: Double?
    var app: AppleApp
    var deviceName: String?
    var deviceModel: String?
    var metadata: Data?
}

/// Samples as columns, with each app, device and metadata kept once.
nonisolated struct AppleSampleColumns: Codable {
    var starts = Data()
    var ends = Data()
    var values = Data()
    /// Indexes into the lists below; -1 for none.
    var appIndexes = Data()
    var deviceIndexes = Data()
    var metadataIndexes = Data()
    var apps: [AppleApp] = []
    var devices: [AppleDevice] = []
    var metadata: [Data] = []

    static func encode(_ samples: [AppleSample]) throws -> (uuids: Data, columns: Data) {
        var columns = AppleSampleColumns()
        var apps: [AppleApp: Int32] = [:], devices: [AppleDevice: Int32] = [:], metadata: [Data: Int32] = [:]
        func index<Value: Hashable>(_ value: Value?, _ known: inout [Value: Int32], _ list: inout [Value]) -> Int32 {
            guard let value else { return -1 }
            if let index = known[value] { return index }
            let index = Int32(list.count)
            known[value] = index
            list.append(value)
            return index
        }
        columns.starts = pack(samples.map(\.start.timeIntervalSinceReferenceDate))
        columns.ends = pack(samples.map(\.end.timeIntervalSinceReferenceDate))
        columns.values = pack(samples.map(\.value))
        columns.appIndexes = pack(samples.map { index($0.app, &apps, &columns.apps) })
        columns.deviceIndexes = pack(samples.map { index($0.device, &devices, &columns.devices) })
        columns.metadataIndexes = pack(samples.map { index($0.metadata, &metadata, &columns.metadata) })
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try (encoder.encode(columns) as NSData).compressed(using: .lzfse) as Data
        return (pack(samples.map(\.uuid.uuid)), data)
    }

    static func decode(uuids: Data, columns: Data) throws -> [AppleSample] {
        guard !uuids.isEmpty else { return [] }
        let list = try PropertyListDecoder().decode(Self.self, from: (columns as NSData).decompressed(using: .lzfse) as Data)
        let ids = unpack(uuids, as: uuid_t.self)
        let starts = unpack(list.starts, as: Double.self), ends = unpack(list.ends, as: Double.self), values = unpack(list.values, as: Double.self)
        let apps = unpack(list.appIndexes, as: Int32.self), devices = unpack(list.deviceIndexes, as: Int32.self)
        let metadata = unpack(list.metadataIndexes, as: Int32.self)
        guard [starts.count, ends.count, values.count, apps.count, devices.count, metadata.count].allSatisfy({ $0 == ids.count }) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return ids.indices.map { row in
            AppleSample(uuid: UUID(uuid: ids[row]), start: Date(timeIntervalSinceReferenceDate: starts[row]),
                        end: Date(timeIntervalSinceReferenceDate: ends[row]), value: values[row], app: list.apps[Int(apps[row])],
                        device: devices[row] < 0 ? nil : list.devices[Int(devices[row])],
                        metadata: metadata[row] < 0 ? nil : list.metadata[Int(metadata[row])])
        }
    }

    /// Fixed-size numbers as bytes. Every device Grada runs on is little-endian.
    private static func pack<Value: BitwiseCopyable>(_ values: [Value]) -> Data { values.withUnsafeBytes { Data($0) } }

    static func unpack<Value: BitwiseCopyable>(_ data: Data, as type: Value.Type) -> [Value] {
        data.withUnsafeBytes { bytes in
            (0..<(bytes.count / MemoryLayout<Value>.size)).map {
                bytes.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Value>.size, as: type)
            }
        }
    }
}

/// Apple Health's data as HealthKit gave it (#339).
@ModelActor
actor AppleHealthStore: RawStore {
    typealias StateRow = AppleImportState
    static let resultsVersion = 1

    static let models: [any PersistentModel.Type] = [AppleSampleBatch.self, AppleWorkout.self, AppleDailyTotal.self, AppleImportState.self]
    static let workoutType = "HKWorkoutTypeIdentifier"

    private static func anchorName(_ type: String) -> String { "anchor.\(type)" }
    /// Days whose samples changed since their totals were read.
    private static let staleTotals = "staleTotals"

    func anchor(of type: String) throws -> Data? { try modelContext.state(Self.anchorName(type), in: StateRow.self) }

    // MARK: Samples

    /// Saves one page of changes HealthKit reported, with the position after it.
    func apply(type: AppleType, added: [AppleSample], deleted: [UUID], anchor: Data?, calendar: Calendar, now: Date) throws {
        try modelContext.commit {
            var changed = try remove(deleted, of: type)
            let byDay = Dictionary(grouping: added) { AppleSampleBatch.utcDay(of: $0.start) }
            changed += try update(type, days: Set(byDay.keys)) { samples, day in Self.merging(byDay[day] ?? [], into: samples) }
            if let anchor { try modelContext.setState(Self.anchorName(type.id), anchor, in: StateRow.self) }
            try markChanged(changed, of: type, calendar: calendar, now: now)
        }
    }

    /// Makes the samples that start in `interval` the ones just read, for deletions HealthKit no longer reports. Reading
    /// nothing changes nothing unless `canRead`, as HealthKit doesn't say whether access was turned off.
    func replace(type: AppleType, in interval: DateInterval, with read: [AppleSample], canRead: Bool = false, calendar: Calendar, now: Date) throws {
        guard canRead || !read.isEmpty else { return }
        try modelContext.commit {
            let first = AppleSampleBatch.utcDay(of: interval.start), last = AppleSampleBatch.utcDay(of: interval.end)
            let byDay = Dictionary(grouping: read.filter { interval.start <= $0.start && $0.start < interval.end }) {
                AppleSampleBatch.utcDay(of: $0.start)
            }
            let changed = try update(type, days: Set(first...last)) { samples, day in
                let outside = samples.filter { $0.start < interval.start || $0.start >= interval.end }
                return Self.merging(byDay[day] ?? [], into: outside)
            }
            try markChanged(changed, of: type, calendar: calendar, now: now)
        }
    }

    private static func merging(_ added: [AppleSample], into samples: [AppleSample]) -> [AppleSample] {
        guard !added.isEmpty else { return samples }
        let ids = Set(added.map(\.uuid))
        var seen = Set<UUID>()
        return samples.filter { !ids.contains($0.uuid) } + added.reversed().filter { seen.insert($0.uuid).inserted }
    }

    /// Rewrites the batches of `days` that `change` alters. Returns the samples that were added, removed or altered.
    private func update(_ type: AppleType, days: Set<Int>, _ change: ([AppleSample], Int) -> [AppleSample]) throws -> [AppleSample] {
        guard let first = days.min(), let last = days.max() else { return [] }
        let id = type.id
        let rows = try modelContext.fetch(FetchDescriptor<AppleSampleBatch>(
            predicate: #Predicate { $0.type == id && $0.utcDay >= first && $0.utcDay <= last }))
        let existing = Dictionary(rows.map { ($0.utcDay, $0) }, uniquingKeysWith: { first, _ in first })
        var changed: [AppleSample] = []
        for day in days {
            let row = existing[day]
            let old = try row.map { try AppleSampleColumns.decode(uuids: $0.uuids, columns: $0.columns) } ?? []
            let new = change(old, day).sorted { ($0.start, $0.uuid.uuidString) < ($1.start, $1.uuid.uuidString) }
            guard new != old else { continue }
            let before = Dictionary(old.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
            let after = Dictionary(new.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
            changed += old.filter { after[$0.uuid] != $0 } + new.filter { before[$0.uuid] != $0 }
            try write(new, to: row, type: type, day: day)
        }
        return changed
    }

    private func write(_ samples: [AppleSample], to row: AppleSampleBatch?, type: AppleType, day: Int) throws {
        guard !samples.isEmpty else {
            if let row { modelContext.delete(row) }
            return
        }
        let batch = row ?? AppleSampleBatch(type: type.id, utcDay: day, unit: type.unit)
        if row == nil { modelContext.insert(batch) }
        (batch.uuids, batch.columns) = try AppleSampleColumns.encode(samples)
        batch.count = samples.count
    }

    /// Removes samples by UUID, the only thing HealthKit says about a deleted one.
    private func remove(_ deleted: [UUID], of type: AppleType) throws -> [AppleSample] {
        guard !deleted.isEmpty else { return [] }
        var wanted = Set(deleted)
        let id = type.id
        // Newest first: most deletions are of recent samples, and the search ends with the last one found.
        let rows = try modelContext.fetch(FetchDescriptor<AppleSampleBatch>(predicate: #Predicate { $0.type == id },
                                                                            sortBy: [SortDescriptor(\.utcDay, order: .reverse)]))
        var removed: [AppleSample] = []
        for row in rows where !wanted.isEmpty {
            let ids = AppleSampleColumns.unpack(row.uuids, as: uuid_t.self).map { UUID(uuid: $0) }
            guard ids.contains(where: wanted.contains) else { continue }
            let samples = try AppleSampleColumns.decode(uuids: row.uuids, columns: row.columns)
            removed += samples.filter { wanted.contains($0.uuid) }
            try write(samples.filter { !wanted.contains($0.uuid) }, to: row, type: type, day: row.utcDay)
            wanted.subtract(ids)
        }
        return removed
    }

    private func markChanged(_ samples: [AppleSample], of type: AppleType, calendar: Calendar, now: Date) throws {
        let days = AppleResults.affectedDays(samples.map { ($0.start, $0.end) }, reach: type.reach, calendar: calendar, now: now)
        try addPending(days)
        if type.metric?.isCumulative == true, !days.isEmpty {
            let stale: Set<String> = try modelContext.state(Self.staleTotals, in: StateRow.self) ?? []
            try modelContext.setState(Self.staleTotals, stale.union(days).sorted(), in: StateRow.self)
        }
    }

    // MARK: Workouts

    func applyWorkouts(added: [AppleWorkoutData], deleted: [UUID], anchor: Data?, calendar: Calendar, now: Date) throws {
        try modelContext.commit {
            try updateWorkouts(added, removing: Set(deleted.map(\.uuidString)), calendar: calendar, now: now)
            if let anchor { try modelContext.setState(Self.anchorName(Self.workoutType), anchor, in: StateRow.self) }
        }
    }

    /// Like `replace(type:in:with:canRead:calendar:now:)`.
    func replaceWorkouts(in interval: DateInterval, with read: [AppleWorkoutData], canRead: Bool = false, calendar: Calendar, now: Date) throws {
        guard canRead || !read.isEmpty else { return }
        try modelContext.commit {
            let start = interval.start, end = interval.end
            let stored = try modelContext.fetch(FetchDescriptor<AppleWorkout>(predicate: #Predicate { $0.start >= start && $0.start < end }))
            try updateWorkouts(read, removing: Set(stored.map(\.uuid)).subtracting(read.map(\.uuid)), calendar: calendar, now: now)
        }
    }

    private func updateWorkouts(_ added: [AppleWorkoutData], removing: Set<String>, calendar: Calendar, now: Date) throws {
        guard !added.isEmpty || !removing.isEmpty else { return }
        var stored = Dictionary(try modelContext.fetch(FetchDescriptor<AppleWorkout>()).map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        var changed: [AppleWorkoutData] = []
        for uuid in removing {
            guard let workout = stored.removeValue(forKey: uuid) else { continue }
            changed.append(workout.data)
            modelContext.delete(workout)
        }
        for workout in added {
            if let old = stored[workout.uuid] {
                guard old.data != workout else { continue }
                changed.append(old.data)
                modelContext.delete(old)
            }
            changed.append(workout)
            let row = AppleWorkout(workout)
            modelContext.insert(row)
            stored[workout.uuid] = row
        }
        try addPending(AppleResults.affectedDays(changed.map { ($0.start, $0.start) }, reach: 0, calendar: calendar, now: now))
    }

    // MARK: Totals

    struct Totals: Sendable {
        /// By day key, then `DataKind` raw value.
        var values: [String: [String: Double]] = [:]
        var origins: [String: [String: [String]]] = [:]
    }

    /// Days outside `window` whose totals have to be read again, as their samples changed.
    func staleTotals(outside window: DateInterval, calendar: Calendar) throws -> [DateInterval] {
        let stale: [String] = try modelContext.state(Self.staleTotals, in: StateRow.self) ?? []
        var days = PendingDays()
        days.add(Set(stale).subtracting(calendar.dayKeys(in: window)))
        return days.runs(in: nil, calendar: calendar).map(\.days)
    }

    /// Saves the totals of every day in `days`, whose days `calendar` decided. A total that vanished from all of them is
    /// kept while samples for it are stored: access to it was turned off.
    func saveTotals(_ totals: Totals, in days: DateInterval, calendar: Calendar) throws {
        try modelContext.commit {
            let keys = calendar.dayKeys(in: days)
            guard let first = keys.first, let last = keys.last else { return }
            let zone = calendar.timeZone.identifier
            let stored = Dictionary(try modelContext.fetch(FetchDescriptor<AppleDailyTotal>(
                predicate: #Predicate { $0.dayKey >= first && $0.dayKey <= last })).map { ($0.dayKey, $0) }, uniquingKeysWith: { first, _ in first })
            var kept: Set<String> = []
            for type in AppleType.all where type.metric?.isCumulative == true {
                let kind = DataKind(type.metric!).rawValue
                guard !totals.values.values.contains(where: { $0[kind] != nil }),
                      stored.values.contains(where: { $0.values[kind] != nil }),
                      try hasSamples(type, in: days) else { continue }
                kept.insert(kind)
            }
            var changed: [String] = []
            for key in keys {
                let row = stored[key]
                let values = (totals.values[key] ?? [:]).merging((row?.values ?? [:]).filter { kept.contains($0.key) }) { new, _ in new }
                let origins = (totals.origins[key] ?? [:]).merging((row?.origins ?? [:]).filter { kept.contains($0.key) }) { new, _ in new }
                if let row, Self.isSame(row.values, values), row.origins == origins, row.timeZone == zone { continue }
                if row == nil, values.isEmpty { continue }
                let total = row ?? AppleDailyTotal(dayKey: key, timeZone: zone)
                if row == nil { modelContext.insert(total) }
                total.timeZone = zone
                total.values = values
                total.origins = origins
                changed.append(key)
            }
            try addPending(changed)
            if let stale: Set<String> = try modelContext.state(Self.staleTotals, in: StateRow.self), !stale.isDisjoint(with: keys) {
                try modelContext.setState(Self.staleTotals, stale.subtracting(keys).sorted(), in: StateRow.self)
            }
        }
    }

    /// Equal but for rounding: Apple Health may add up the same samples in another order.
    private static func isSame(_ lhs: [String: Double], _ rhs: [String: Double]) -> Bool {
        lhs.count == rhs.count && lhs.allSatisfy { key, value in rhs[key].map { abs($0 - value) <= 1e-9 * max(abs(value), 1) } ?? false }
    }

    /// By the samples' own times: a batch covers a UTC day, which also holds samples of the days around `days`.
    func hasSamples(_ type: AppleType, in days: DateInterval) throws -> Bool {
        // From a day earlier, for a sample that runs past midnight.
        try samples(type, from: days.start - 86_400, to: days.end).contains { $0.start >= days.start || $0.end > days.start }
    }

    func hasWorkouts(in interval: DateInterval) throws -> Bool { try !workouts(from: interval.start, to: interval.end).isEmpty }

    // MARK: Results

    func samples(_ type: AppleType, from start: Date, to end: Date) throws -> [AppleSample] {
        let id = type.id, first = AppleSampleBatch.utcDay(of: start), last = AppleSampleBatch.utcDay(of: end)
        return try modelContext.fetch(FetchDescriptor<AppleSampleBatch>(
            predicate: #Predicate { $0.type == id && $0.utcDay >= first && $0.utcDay <= last }, sortBy: [SortDescriptor(\.utcDay)]))
            .flatMap { try AppleSampleColumns.decode(uuids: $0.uuids, columns: $0.columns) }
            .filter { $0.start >= start && $0.start < end }
    }

    func workouts(from start: Date, to end: Date) throws -> [AppleWorkoutData] {
        try modelContext.fetch(FetchDescriptor<AppleWorkout>(predicate: #Predicate { $0.start >= start && $0.start < end },
                                                             sortBy: [SortDescriptor(\.start, order: .reverse), SortDescriptor(\.uuid)])).map(\.data)
    }

    func pendingResults(in days: DateInterval?, calendar: Calendar) throws -> [ResultDays] {
        let pending = try pending
        guard !pending.days.isEmpty else { return [] }
        let zones = Dictionary(try modelContext.fetch(FetchDescriptor<AppleDailyTotal>()).map { ($0.dayKey, $0.timeZone) },
                               uniquingKeysWith: { first, _ in first })
        return pending.runs(in: days, calendar: calendar, timeZones: zones)
    }

    /// `days` and the time between them and the days around, which a flight west leaves when those are in another time
    /// zone. Both sides cover it, so a workout then is found whichever is made again.
    private func workoutSpan(of days: ResultDays, calendar: Calendar) throws -> DateInterval {
        let own = calendar.inTimeZone(days.timeZone)
        func neighbour(_ day: Date) throws -> (day: Date, calendar: Calendar)? {
            let key = DayKey.make(day, calendar: own)
            let zone = try modelContext.fetch(FetchDescriptor<AppleDailyTotal>(predicate: #Predicate { $0.dayKey == key })).first
                .flatMap { TimeZone(identifier: $0.timeZone) } ?? calendar.timeZone
            let other = calendar.inTimeZone(zone)
            return DayKey.date(key, calendar: other).map { ($0, other) }
        }
        let before = try neighbour(own.dayStart(byAdding: -1, to: days.days.start)).map { $0.calendar.dayStart(byAdding: 1, to: $0.day) }
        let after = try neighbour(days.days.end)?.day
        return DateInterval(start: min(days.days.start, before ?? days.days.start), end: max(days.days.end, after ?? days.days.end))
    }

    func results(for days: ResultDays, calendar: Calendar) throws -> HealthBatch {
        let workoutSpan = try workoutSpan(of: days, calendar: calendar)
        let calendar = calendar.inTimeZone(days.timeZone)
        let keys = calendar.dayKeys(in: days.days)
        var batch = HealthBatch(days: days.days)
        if let first = keys.first, let last = keys.last {
            let totals = try modelContext.fetch(FetchDescriptor<AppleDailyTotal>(predicate: #Predicate { $0.dayKey >= first && $0.dayKey <= last }))
            batch = try AppleResults.batch(days: days.days, workoutSpan: workoutSpan, calendar: calendar, totals: totals.map { ($0.dayKey, $0.values, $0.origins) },
                                           samples: samples, workouts: workouts)
        }
        batch.timeZone = days.timeZone
        batch.version = Self.resultsVersion
        batch.revision = try pending.revision
        return batch
    }

    func allDays(calendar: Calendar) throws -> Set<String> {
        var days = Set(try modelContext.fetch(FetchDescriptor<AppleDailyTotal>()).map(\.dayKey))
        var batches = FetchDescriptor<AppleSampleBatch>()
        batches.propertiesToFetch = [\.utcDay]
        // A UTC day touches the local days around it, and a sleep counts toward the day after it began.
        for utcDay in Set(try modelContext.fetch(batches).map(\.utcDay)) {
            let noon = Date(timeIntervalSince1970: (Double(utcDay) + 0.5) * 86_400)
            for offset in -1...1 { days.insert(DayKey.make(calendar.dayStart(byAdding: offset, to: noon), calendar: calendar)) }
        }
        for workout in try modelContext.fetch(FetchDescriptor<AppleWorkout>()) { days.insert(DayKey.make(workout.start, calendar: calendar)) }
        return days
    }
}
