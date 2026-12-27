import CryptoKit
import Foundation
import GradaDomain
import SwiftData

/// A FIT file the user imported, unchanged. Kept once however often it's imported (#339).
@Model
nonisolated final class FITFile {
    /// SHA-256 of `data`, in hex.
    var contentHash: String
    var name: String
    @Attribute(.externalStorage) var data: Data
    var imported: Date
    /// First and last time any of its messages names; nil without one.
    var start: Date?
    var end: Date?

    init(_ file: FITFileData, imported: Date) {
        contentHash = file.contentHash
        name = file.name
        data = file.data
        self.imported = imported
        start = file.span?.start
        end = file.span?.end
    }
}

@Model
nonisolated final class FITImportState: ImportStateRow {
    var name: String
    var value: Data
    init(name: String, value: Data) {
        self.name = name
        self.value = value
    }
}

/// A file that decoded, ready to store.
nonisolated struct FITFileData: Sendable {
    let name: String
    let data: Data
    let span: DateInterval?

    init(name: String, data: Data, messages: [FITMessage]) {
        self.name = name
        self.data = data
        // Times below 2^28 count from when the device was switched on.
        let times = messages.flatMap { message in [253, message.number == 18 ? 2 : nil].compactMap { $0.flatMap { message.fields[$0] } } }
            .filter { $0 >= 0x1000_0000 }.map { FITMessage.epoch.addingTimeInterval(TimeInterval($0)) }
        span = times.min().map { DateInterval(start: $0, end: times.max()!) }
    }

    var contentHash: String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

@ModelActor
actor FITStore: RawStore {
    typealias StateRow = FITImportState
    static let resultsVersion = 1
    static let models: [any PersistentModel.Type] = [FITFile.self, FITImportState.self]

    /// Adds the files that aren't stored yet and returns their hashes, for `remove(_:)`.
    func add(_ files: [FITFileData], calendar: Calendar, now: Date) throws -> [String] {
        try modelContext.commit {
            var days = Set<String>(), added: [String] = []
            for file in files {
                let hash = file.contentHash
                guard !added.contains(hash),
                      try modelContext.fetchCount(FetchDescriptor<FITFile>(predicate: #Predicate { $0.contentHash == hash })) == 0 else { continue }
                modelContext.insert(FITFile(file, imported: now))
                added.append(hash)
                days.formUnion(Self.days(file.span?.start, file.span?.end, calendar: calendar))
            }
            try addPending(days)
            return added
        }
    }

    /// Takes back what an import that failed later had added.
    func remove(_ hashes: [String], calendar: Calendar) throws {
        try modelContext.commit {
            var days = Set<String>()
            for hash in hashes {
                for file in try modelContext.fetch(FetchDescriptor<FITFile>(predicate: #Predicate { $0.contentHash == hash })) {
                    days.formUnion(Self.days(file.start, file.end, calendar: calendar))
                    modelContext.delete(file)
                }
            }
            try addPending(days)
        }
    }

    /// The days a file's data can count toward: an evening's sleep and HRV belong to the next day.
    private static func days(_ start: Date?, _ end: Date?, calendar: Calendar) -> [String] {
        guard let start, let end else { return [] }
        return calendar.dayKeys(in: DateInterval(start: start, end: calendar.dayStart(byAdding: 2, to: end)))
    }

    func allDays(calendar: Calendar) throws -> Set<String> {
        var files = FetchDescriptor<FITFile>()
        files.propertiesToFetch = [\.start, \.end]
        return Set(try modelContext.fetch(files).flatMap { Self.days($0.start, $0.end, calendar: calendar) })
    }

    func pendingResults(in days: DateInterval?, calendar: Calendar) throws -> [ResultDays] {
        try pending.runs(in: days, calendar: calendar)
    }

    /// From every stored file that touches `days`, since a night's data can be spread over several.
    func results(for days: ResultDays, calendar: Calendar, deviceLabel: @escaping FITImport.DeviceLabel) throws -> HealthBatch {
        let calendar = calendar.inTimeZone(days.timeZone)
        // Wide enough for the whole of a sleep that begins or ends in `days`.
        let from = calendar.dayStart(byAdding: -2, to: days.days.start), to = calendar.dayStart(byAdding: 1, to: days.days.end)
        let never = Date.distantFuture, always = Date.distantPast
        let files = try modelContext.fetch(FetchDescriptor<FITFile>(predicate: #Predicate {
            ($0.start ?? never) < to && ($0.end ?? always) >= from
        }, sortBy: [SortDescriptor(\.contentHash)]))
        var reader = FITImport.Reader(calendar: calendar, deviceLabel: deviceLabel)
        for file in files { if let messages = try? FITDecoder.decode(file.data) { reader.add(messages) } }
        var batch = reader.finish().batch(for: days.days)
        batch.timeZone = days.timeZone
        batch.version = Self.resultsVersion
        batch.revision = try pending.revision
        return batch
    }
}
