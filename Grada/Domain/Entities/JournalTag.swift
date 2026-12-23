import Foundation

/// Built-in journal tags: only those Grada can calculate with, flag a night with, or fill from health data
/// (#102). The raw value is persisted, so don't rename cases; entries of removed tags are ignored.
nonisolated enum JournalTag: String, CaseIterable, Identifiable {
    case alcohol, caffeine, nap
    case illness
    case travel, nightShift, outdoorTime
    case meditation

    enum Group: CaseIterable {
        case lifestyle, health, situation, recovery

        var tags: [JournalTag] { JournalTag.allCases.filter { $0.group == self } }
    }

    /// What an amount tag counts, and the steps it's entered in.
    struct Amount {
        enum Unit { case drinks, cups, minutes }

        let unit: Unit
        let step: Double
        let range: ClosedRange<Double>
        let initial: Double
    }

    var id: String { rawValue }

    var symbol: String {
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
    var amount: Amount? {
        switch self {
        case .alcohol: Amount(unit: .drinks, step: 1, range: 1...20, initial: 1)
        case .caffeine: Amount(unit: .cups, step: 1, range: 1...10, initial: 1)
        case .nap: Amount(unit: .minutes, step: 5, range: 5...240, initial: 20)
        default: nil
        }
    }
}
