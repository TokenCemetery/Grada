import Foundation
import GradaDomain

nonisolated extension SleepScore.Result {
    /// The first indicator missed, e.g. "Short sleep", or "All indicators met".
    var reason: String {
        switch missed.count {
        case 0: String(localized: "All indicators met", bundle: .module)
        case 1: missed[0].miss
        default: String(localized: "\(missed[0].miss) · \(missed.count - 1) more", bundle: .module)
        }
    }
}

nonisolated extension SleepScore.Indicator {
    /// How it's described when missed.
    var miss: String {
        switch self {
        case .duration: String(localized: "Short sleep", bundle: .module)
        case .timeAwake: String(localized: "Long time awake", bundle: .module)
        case .awakenings: String(localized: "Woke up often", bundle: .module)
        case .regularity: String(localized: "Irregular schedule", bundle: .module)
        }
    }
}
