import Foundation
import GradaDomain

nonisolated extension SleepScore.Result {
    /// What cost the most points, e.g. "Late bedtime", or "Full points".
    var reason: String {
        switch mainLoss {
        case nil: String(localized: "Full points", bundle: .module)
        case .shortSleep: String(localized: "Short sleep", bundle: .module)
        case .longSleep: String(localized: "Long sleep", bundle: .module)
        case .lateBedtime: String(localized: "Late bedtime", bundle: .module)
        case .timeAwake: String(localized: "Long time awake", bundle: .module)
        }
    }
}
