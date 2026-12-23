import Foundation
import GradaDomain

nonisolated extension HRVStatus.State {
    var word: String {
        switch self {
        case .balanced: String(localized: "hrv.balanced", defaultValue: "Balanced", bundle: .module, comment: "HRV status: within the usual range")
        case .unbalanced: String(localized: "Unbalanced", bundle: .module)
        case .low: String(localized: "Low", bundle: .module)
        }
    }
}
