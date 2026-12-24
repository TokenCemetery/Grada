import Foundation

/// Built-in journal tags: only those Grada can calculate with, flag a night with, or fill from health data
/// (#102). The raw value is persisted, so don't rename cases; entries of removed tags are ignored.
public nonisolated enum JournalTag: String, CaseIterable, Identifiable, Sendable {
    case alcohol, caffeine, nap
    case illness
    case travel, nightShift, outdoorTime
    case meditation

    public enum Group: CaseIterable, Sendable {
        case lifestyle, health, situation, recovery

        public var tags: [JournalTag] { JournalTag.allCases.filter { $0.group == self } }
    }

    /// What an amount tag counts, and the steps it's entered in.
    public struct Amount: Sendable {
        public enum Unit: Sendable { case drinks, cups, minutes }

        public let unit: Unit
        public let step: Double
        public let range: ClosedRange<Double>
        public let initial: Double
    }

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .alcohol: "wineglass"
        case .caffeine: "cup.and.saucer"
        case .nap: "powersleep"
        case .illness: "facemask"
        case .travel: "airplane"
        case .nightShift: "moon.haze"
        case .outdoorTime: "sun.max"
        case .meditation: "figure.mind.and.body"
        }
    }

    var group: Group {
        switch self {
        case .alcohol, .caffeine, .nap: .lifestyle
        case .illness: .health
        case .travel, .nightShift, .outdoorTime: .situation
        case .meditation: .recovery
        }
    }

    /// Nil for yes/no tags.
    public var amount: Amount? {
        switch self {
        case .alcohol: Amount(unit: .drinks, step: 1, range: 1...20, initial: 1)
        case .caffeine: Amount(unit: .cups, step: 1, range: 1...10, initial: 1)
        case .nap: Amount(unit: .minutes, step: 5, range: 5...240, initial: 20)
        default: nil
        }
    }
}
