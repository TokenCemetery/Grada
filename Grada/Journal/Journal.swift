import Foundation
import GradaDomain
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

/// Reads and writes one day's journal.
@MainActor
struct JournalStore {
    let context: ModelContext
    var calendar: Calendar = .current

    /// The day's entries by tag; the first wins if iCloud delivered duplicates.
    func entries(on day: Date) -> [JournalTag: JournalEntry] {
        let key = DayKey.make(day, calendar: calendar)
        let entries = (try? context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.dayKey == key }))) ?? []
        var result: [JournalTag: JournalEntry] = [:]
        for entry in entries {
            guard let tag = entry.tag else { continue }
            if result[tag] == nil { result[tag] = entry } else { context.delete(entry) }
        }
        return result
    }

    /// Marks the tag for the day, or removes it if it's already marked.
    func toggle(_ tag: JournalTag, on day: Date) {
        if let entry = entries(on: day)[tag] {
            context.delete(entry)
        } else {
            context.insert(JournalEntry(day: day, tag: tag, amount: tag.amount?.initial, calendar: calendar))
        }
        try? context.save()
    }

    func setAmount(_ amount: Double, for tag: JournalTag, on day: Date) {
        guard let entry = entries(on: day)[tag] else { return }
        entry.amount = amount
        entry.updatedAt = .now
        try? context.save()
    }
}
