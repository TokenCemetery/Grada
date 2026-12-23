import Foundation
import GradaDomain

nonisolated extension TrainingReadiness.Result {
    var word: String {
        switch rating {
        case .good: String(localized: "High")
        case .fair: String(localized: "Moderate")
        case .poor: String(localized: "Low")
        }
    }

    /// The first input that's off, e.g. "Poor sleep", or "Ready for hard training".
    var reason: String {
        switch off.count {
        case 0: String(localized: "Ready for hard training")
        case 1: off[0].reason
        // Says what the count is, so it doesn't read as a change to the score (#287).
        default: String(localized: "\(off[0].reason) · \(Recovery.moreFactors(off.count - 1))")
        }
    }
}

nonisolated extension TrainingReadiness.Factor {
    private var historyDays: Int { TrainingReadiness.historyDays }

    /// How it's described when off.
    var reason: String {
        switch self {
        case .sleepScore: String(localized: "Poor sleep")
        case .recovery: String(localized: "Still recovering")
        case .hrv(.balanced): String(localized: "HRV balanced")
        case .hrv(.unbalanced): String(localized: "HRV unbalanced")
        case .hrv(.low): String(localized: "HRV low")
        case .load: String(localized: "Load rising fast")
        case .recentSleep: String(localized: "Short sleep \(historyDays) nights")
        }
    }
}
