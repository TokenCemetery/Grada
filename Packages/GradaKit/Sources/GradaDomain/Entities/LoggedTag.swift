import Foundation

/// One tag logged in the journal for one day.
public nonisolated struct LoggedTag: Equatable, Sendable {
    /// The day it belongs to, see `DayKey`.
    public let dayKey: String
    /// Nil if the stored tag no longer exists in this app version; its day still counts as journaled (#239).
    public let tag: JournalTag?
    public let amount: Double?

    public init(dayKey: String, tag: JournalTag?, amount: Double?) {
        self.dayKey = dayKey
        self.tag = tag
        self.amount = amount
    }
}
