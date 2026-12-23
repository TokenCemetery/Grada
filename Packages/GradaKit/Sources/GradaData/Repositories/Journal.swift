import Combine
import Foundation
import GradaDomain
import Observation
import SwiftData

/// One tag logged for one day. A day's tags belong to the day the behavior happened; later analysis
/// links them to the night after. Defaults on every property and no unique constraints keep it ready for
/// CloudKit sync; `dayKey` plus the tag is the identity used to merge duplicates.
@Model
final class JournalEntry {
    var dayKey: String = ""
    var day: Date = Date.distantPast
    var tagRawValue: String = ""
    var amount: Double?
    var updatedAt: Date = Date.distantPast

    init(day: Date, tag: JournalTag, amount: Double?, calendar: Calendar = .current) {
        self.day = calendar.startOfDay(for: day)
        dayKey = DayKey.make(day, calendar: calendar)
        tagRawValue = tag.rawValue
        self.amount = amount
        updatedAt = .now
    }

    /// Stored values as they are, for moving entries between stores.
    init(dayKey: String, day: Date, tagRawValue: String, amount: Double?) {
        self.dayKey = dayKey
        self.day = day
        self.tagRawValue = tagRawValue
        self.amount = amount
    }

    /// Nil if the stored tag no longer exists in this app version.
    var tag: JournalTag? { JournalTag(rawValue: tagRawValue) }
}

/// Reads and writes the journal. One instance, created in `GradaApp`, serves every screen.
@Observable
public final class JournalStore: JournalEntriesStore {
    /// Every logged tag of every day, kept up to date with the store.
    public private(set) var entries: [LoggedTag] = []

    private let container: ModelContainer
    @ObservationIgnored private var changes: AnyCancellable?

    private var context: ModelContext { container.mainContext }
    /// Read on each use: the store outlives a change of time zone.
    private var calendar: Calendar { .current }

    init(container: ModelContainer) {
        self.container = container
        refresh()
        changes = ModelStores.changes(in: container).sink { [weak self] in self?.refresh() }
    }

    /// The day's entries by tag; the first wins if iCloud delivered duplicates.
    public func entries(on day: Date) -> [JournalTag: LoggedTag] {
        let key = DayKey.make(day, calendar: calendar)
        var result: [JournalTag: LoggedTag] = [:]
        for entry in entries where entry.dayKey == key {
            if let tag = entry.tag, result[tag] == nil { result[tag] = entry }
        }
        return result
    }

    /// Marks the tag for the day, or removes it if it's already marked.
    public func toggle(_ tag: JournalTag, on day: Date) {
        if let row = mergedRows(on: day)[tag] {
            context.delete(row)
        } else {
            context.insert(JournalEntry(day: day, tag: tag, amount: tag.amount?.initial, calendar: calendar))
        }
        try? context.save()
        refresh()
    }

    public func setAmount(_ amount: Double, for tag: JournalTag, on day: Date) {
        guard let row = mergedRows(on: day)[tag] else { return }
        row.amount = amount
        row.updatedAt = .now
        try? context.save()
        refresh()
    }

    private func refresh() {
        guard let rows = try? context.fetch(FetchDescriptor<JournalEntry>()) else { return }
        let latest = rows.map { LoggedTag(dayKey: $0.dayKey, tag: $0.tag, amount: $0.amount) }
        if latest != entries { entries = latest }
    }

    /// The day's stored entries by tag, deleting duplicates iCloud delivered after the first.
    private func mergedRows(on day: Date) -> [JournalTag: JournalEntry] {
        let key = DayKey.make(day, calendar: calendar)
        let rows = (try? context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.dayKey == key }))) ?? []
        var result: [JournalTag: JournalEntry] = [:]
        for row in rows {
            guard let tag = row.tag else { continue }
            if result[tag] == nil { result[tag] = row } else { context.delete(row) }
        }
        return result
    }
}
