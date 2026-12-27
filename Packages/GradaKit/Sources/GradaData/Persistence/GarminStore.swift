import Foundation
import GradaDomain
import SwiftData

/// A Garmin account whose data Grada has. Two accounts' histories never mix (#339).
@Model
nonisolated final class GarminAccount {
    var id: String
    /// Garmin's `userProfilePk`; nil until a response names it.
    var profileID: String?
    /// The account results are made from: the connected one, or the last one after disconnecting.
    var isCurrent: Bool
    var added: Date

    init(id: String, profileID: String?, added: Date) {
        self.id = id
        self.profileID = profileID
        self.added = added
        isCurrent = true
    }
}

/// One day, night, HRV summary, activity or day of heart rate, exactly as Garmin sent it.
@Model
nonisolated final class GarminRecord {
    /// `GarminAccount.id`.
    var account: String
    /// `GarminRecordKind` raw value.
    var kind: String
    /// Garmin's ID or the date; unique for its account and kind.
    var identity: String
    /// "yyyy-MM-dd", the day Garmin files it under; empty when it names none.
    var dayKey: String
    /// The record's own bytes from the response.
    var payload: Data
    /// What the response said beside its list of records, such as `userProfilePk`.
    var envelope: Data?
    /// When `payload` last changed, or for heart rate, was last read. Not `updated`: Core Data has a property of that name,
    /// and SwiftData then never stores this one.
    var updatedAt: Date

    init(account: String, kind: GarminRecordKind, element: GarminElement, envelope: Data?, updatedAt: Date) {
        self.account = account
        self.kind = kind.rawValue
        identity = element.identity
        dayKey = element.dayKey
        payload = element.payload
        self.envelope = envelope
        self.updatedAt = updatedAt
    }
}

@Model
nonisolated final class GarminImportState: ImportStateRow {
    var name: String
    var value: Data
    init(name: String, value: Data) {
        self.name = name
        self.value = value
    }
}

/// Stored with every record, so raw values must never change.
nonisolated enum GarminRecordKind: String, CaseIterable, Sendable {
    case daily, sleep, hrv, activity, heartRate
}

nonisolated struct GarminElement: Equatable, Sendable {
    let identity: String
    let dayKey: String
    let payload: Data
}

/// Every record of one kind for a range of days.
nonisolated struct GarminRead: Sendable {
    let kind: GarminRecordKind
    /// First and last day asked for.
    let first: String, last: String
    var elements: [GarminElement] = []
    var envelope: Data?
    /// Whether every page was read, so a record that's missing no longer exists.
    var isComplete = true
}

/// Splits a response into its records without changing a byte of them.
nonisolated enum GarminJSON {
    /// The records in `data`: the elements of the array under `key`, or of the top-level array when `key` is nil.
    static func elements(_ data: Data, key: String?) -> [Data] {
        let bytes = [UInt8](data)
        guard let start = key.map({ arrayStart(bytes, key: $0) }) ?? firstNonSpace(bytes, from: 0), bytes[start] == UInt8(ascii: "[") else { return [] }
        var elements: [Data] = []
        var index = start + 1
        while let first = firstNonSpace(bytes, from: index), bytes[first] != UInt8(ascii: "]") {
            let end = valueEnd(bytes, from: first)
            elements.append(Data(bytes[first..<end]))
            guard let next = firstNonSpace(bytes, from: end), bytes[next] == UInt8(ascii: ",") else { break }
            index = next + 1
        }
        return elements
    }

    /// The top-level object of `data` without `key`; nil when nothing is left.
    static func envelope(_ data: Data, without key: String) -> Data? {
        guard var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        object[key] = nil
        return object.isEmpty ? nil : try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
    }

    /// Garmin spells it both ways.
    static func profileID(_ data: Data?) -> String? {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = (object["userProfilePk"] ?? object["userProfilePK"]) as? NSNumber else { return nil }
        return id.stringValue
    }

    /// Where the array under `key` of the top-level object begins.
    private static func arrayStart(_ bytes: [UInt8], key: String) -> Int? {
        guard let start = firstNonSpace(bytes, from: 0), bytes[start] == UInt8(ascii: "{") else { return nil }
        let wanted = Array("\"\(key)\"".utf8)
        var index = start + 1
        while let name = firstNonSpace(bytes, from: index), bytes[name] == UInt8(ascii: "\"") {
            let nameEnd = valueEnd(bytes, from: name)
            guard let colon = firstNonSpace(bytes, from: nameEnd), let value = firstNonSpace(bytes, from: colon + 1) else { return nil }
            if bytes[name..<nameEnd].elementsEqual(wanted) { return value }
            guard let next = firstNonSpace(bytes, from: valueEnd(bytes, from: value)), bytes[next] == UInt8(ascii: ",") else { return nil }
            index = next + 1
        }
        return nil
    }

    private static func firstNonSpace(_ bytes: [UInt8], from index: Int) -> Int? {
        bytes[min(index, bytes.count)...].firstIndex { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }
    }

    /// The end of the JSON value that begins at `start`. The response is known to be valid JSON.
    private static func valueEnd(_ bytes: [UInt8], from start: Int) -> Int {
        var depth = 0, index = start, inString = false
        while index < bytes.count {
            let byte = bytes[index]
            if inString {
                if byte == UInt8(ascii: "\\") { index += 1 } else if byte == UInt8(ascii: "\"") {
                    inString = false
                    if depth == 0 { return index + 1 }
                }
            } else {
                switch byte {
                case UInt8(ascii: "\""): inString = true
                case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    if depth == 0 { return index }
                    depth -= 1
                    if depth == 0 { return index + 1 }
                case UInt8(ascii: ","), 0x20, 0x09, 0x0A, 0x0D: if depth == 0 { return index }
                default: break
                }
            }
            index += 1
        }
        return min(index, bytes.count)
    }
}

/// Garmin's responses, complete and per account. What Grada doesn't use is left out only when results are made (#339).
@ModelActor
actor GarminStore: RawStore {
    typealias StateRow = GarminImportState
    static let resultsVersion = 1
    static let models: [any PersistentModel.Type] = [GarminAccount.self, GarminRecord.self, GarminImportState.self]

    // MARK: Accounts

    private func currentAccount() throws -> GarminAccount? {
        try modelContext.fetch(FetchDescriptor<GarminAccount>(predicate: #Predicate { $0.isCurrent })).first
    }

    var hasAccount: Bool { get throws { try modelContext.fetchCount(FetchDescriptor<GarminAccount>()) > 0 } }

    /// The current account's ID, for its `ImportProgress`.
    func currentAccountID() throws -> String? { try currentAccount()?.id }

    /// Adds the first account if there's none.
    func addAccountIfNone(now: Date) throws -> String {
        if let current = try currentAccount() { return current.id }
        return try startAccount(profileID: nil, now: now)
    }

    /// Makes the account Garmin calls `profileID` the current one. Returns false, changing nothing, if that can't be told
    /// from an account whose ID isn't known: then the user has to say.
    func useAccount(profileID: String?, now: Date) throws -> Bool {
        let accounts = try modelContext.fetch(FetchDescriptor<GarminAccount>())
        if let profileID, let known = accounts.first(where: { $0.profileID == profileID }) {
            try switchTo(known)
            return true
        }
        guard accounts.isEmpty || (profileID != nil && accounts.allSatisfy { $0.profileID != nil }) else { return false }
        _ = try startAccount(profileID: profileID, now: now)
        return true
    }

    /// The user's answer: the current account under its new key, or another one. Garmin's ID, if it came by now, decides
    /// over the answer: a known account continues, and two IDs are never one account.
    func chooseAccount(isSame: Bool, profileID: String?, now: Date) throws {
        if let profileID, let known = try modelContext.fetch(FetchDescriptor<GarminAccount>()).first(where: { $0.profileID == profileID }) {
            return try switchTo(known)
        }
        guard isSame, let current = try currentAccount(), current.profileID == nil || profileID == nil else {
            _ = try startAccount(profileID: profileID, now: now)
            return
        }
        try modelContext.commit { if current.profileID == nil { current.profileID = profileID } }
    }

    private func startAccount(profileID: String?, now: Date) throws -> String {
        let account = GarminAccount(id: UUID().uuidString, profileID: profileID, added: now)
        try switchTo(account)
        return account.id
    }

    /// Results of the account before are cleared, then made from `account`'s records.
    private func switchTo(_ account: GarminAccount) throws {
        try modelContext.commit {
            let previous = try currentAccount()
            guard previous?.id != account.id else { return }
            previous?.isCurrent = false
            if account.modelContext == nil { modelContext.insert(account) }
            account.isCurrent = true
            var pending = PendingDays()
            pending.version = Self.resultsVersion
            pending.revision = try self.pending.revision + 1
            pending.clearsFirst = previous != nil
            pending.add(try days(of: account.id))
            try setPending(pending)
        }
    }

    // MARK: Records

    /// Saves everything `reads` hold for `account`, or nothing.
    func save(_ reads: [GarminRead], account: String, calendar: Calendar, now: Date) throws {
        try modelContext.commit {
            guard let owner = try currentAccount(), owner.id == account else { throw CancellationError() }
            var changed = Set<String>()
            for read in reads { changed.formUnion(try save(read, account: account, calendar: calendar, now: now)) }
            if owner.profileID == nil, let profileID = reads.lazy.compactMap({ GarminJSON.profileID($0.envelope) }).first,
               try modelContext.fetch(FetchDescriptor<GarminAccount>()).allSatisfy({ $0.profileID != profileID }) {
                owner.profileID = profileID
            }
            try addPending(changed)
        }
    }

    /// Returns the days whose results it changes.
    private func save(_ read: GarminRead, account: String, calendar: Calendar, now: Date) throws -> Set<String> {
        let kind = read.kind.rawValue, first = read.first, last = read.last
        let ids = Array(Set(read.elements.map(\.identity)))
        var stored: [String: GarminRecord] = [:]
        for record in try modelContext.fetch(FetchDescriptor<GarminRecord>(predicate: #Predicate {
            $0.account == account && $0.kind == kind && $0.dayKey >= first && $0.dayKey <= last
        })) { stored[record.identity] = record }
        // Also records Garmin moved here from another day.
        for start in stride(from: 0, to: ids.count, by: 400) {
            let some = Array(ids[start..<min(start + 400, ids.count)])
            for record in try modelContext.fetch(FetchDescriptor<GarminRecord>(predicate: #Predicate {
                $0.account == account && $0.kind == kind && some.contains($0.identity)
            })) { stored[record.identity] = record }
        }
        var changed = Set<String>()
        for element in read.elements {
            if let record = stored[element.identity] {
                if read.kind == .heartRate { record.updatedAt = now }
                if record.payload != element.payload || record.dayKey != element.dayKey {
                    changed.formUnion([record.dayKey, element.dayKey])
                    record.payload = element.payload
                    record.dayKey = element.dayKey
                    record.updatedAt = now
                }
                if record.envelope != read.envelope { record.envelope = read.envelope }
            } else {
                let record = GarminRecord(account: account, kind: read.kind, element: element, envelope: read.envelope, updatedAt: now)
                modelContext.insert(record)
                stored[element.identity] = record
                changed.insert(element.dayKey)
            }
        }
        if read.isComplete {
            let returned = Set(ids)
            for record in stored.values where !returned.contains(record.identity) {
                changed.insert(record.dayKey)
                modelContext.delete(record)
            }
        }
        return Self.resultDays(changed, of: read.kind, calendar: calendar)
    }

    /// The days `dayKeys`' records can count toward. Garmin files sleeps and activities by its own clock, which can be a
    /// day off the phone's. Heart rate through the day is read from the records directly.
    private static func resultDays(_ dayKeys: Set<String>, of kind: GarminRecordKind, calendar: Calendar) -> Set<String> {
        switch kind {
        case .heartRate: []
        case .daily, .hrv: dayKeys.filter { !$0.isEmpty }
        case .sleep, .activity:
            Set(dayKeys.compactMap { DayKey.date($0, calendar: calendar) }.flatMap { day in
                (-1...1).map { DayKey.make(calendar.dayStart(byAdding: $0, to: day), calendar: calendar) }
            })
        }
    }

    private func days(of account: String) throws -> Set<String> {
        let calendar = Calendar.autoupdatingCurrent
        var days = Set<String>()
        for kind in GarminRecordKind.allCases {
            let name = kind.rawValue
            var records = FetchDescriptor<GarminRecord>(predicate: #Predicate { $0.account == account && $0.kind == name })
            records.propertiesToFetch = [\.dayKey]
            days.formUnion(Self.resultDays(Set(try modelContext.fetch(records).map(\.dayKey)), of: kind, calendar: calendar))
        }
        return days
    }

    func allDays(calendar: Calendar) throws -> Set<String> { try currentAccount().map { try days(of: $0.id) } ?? [] }

    /// The current account's heart rate for the day `key`, and when it was read.
    func heartRate(on key: String) throws -> (payload: Data, updatedAt: Date)? {
        guard let account = try currentAccount()?.id else { return nil }
        let kind = GarminRecordKind.heartRate.rawValue
        return try modelContext.fetch(FetchDescriptor<GarminRecord>(predicate: #Predicate {
            $0.account == account && $0.kind == kind && $0.identity == key
        })).first.map { ($0.payload, $0.updatedAt) }
    }

    // MARK: Results

    func pendingResults(in days: DateInterval?, calendar: Calendar) throws -> [ResultDays] {
        try pending.runs(in: days, calendar: calendar)
    }

    func results(for days: ResultDays, calendar: Calendar) throws -> HealthBatch {
        let calendar = calendar.inTimeZone(days.timeZone)
        let account = try currentAccount()?.id ?? ""
        let first = DayKey.make(calendar.dayStart(byAdding: -1, to: days.days.start), calendar: calendar)
        let last = DayKey.make(days.days.end, calendar: calendar)
        func records<Record: Decodable>(_ kind: GarminRecordKind, as type: Record.Type) throws -> [Record] {
            let name = kind.rawValue
            return try modelContext.fetch(FetchDescriptor<GarminRecord>(predicate: #Predicate {
                $0.account == account && $0.kind == name && $0.dayKey >= first && $0.dayKey <= last
            }, sortBy: [SortDescriptor(\.dayKey), SortDescriptor(\.identity)])).compactMap { try? JSONDecoder().decode(type, from: $0.payload) }
        }
        var batch = GarminData.batch(days: days.days, dailies: try records(.daily, as: GarminData.Daily.self),
                                     sleep: try records(.sleep, as: GarminData.Sleep.self), hrv: try records(.hrv, as: GarminData.HRV.self),
                                     activities: try records(.activity, as: GarminData.Activity.self), calendar: calendar)
        batch.timeZone = days.timeZone
        batch.version = Self.resultsVersion
        batch.revision = try pending.revision
        return batch
    }
}
