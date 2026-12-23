import Foundation
import GradaDomain

nonisolated extension Strain.Level {
    var word: String {
        switch self {
        case .low: String(localized: "Low", bundle: .module)
        case .optimal: String(localized: "Optimal", bundle: .module)
        case .high: String(localized: "High", bundle: .module)
        case .veryHigh: String(localized: "Very high", bundle: .module)
        }
    }
}
