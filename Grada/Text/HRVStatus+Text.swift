import Foundation
import GradaDomain

nonisolated extension HRVStatus.State {
    var word: String {
        switch self {
        case .balanced: String(localized: "hrv.balanced", defaultValue: "Balanced", comment: "HRV status: within the usual range")
        case .unbalanced: String(localized: "Unbalanced")
        case .low: String(localized: "Low")
        }
    }
}
