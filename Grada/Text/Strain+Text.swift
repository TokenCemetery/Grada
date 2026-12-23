import Foundation
import GradaDomain

nonisolated extension Strain.Level {
    var word: String {
        switch self {
        case .low: String(localized: "Low")
        case .optimal: String(localized: "Optimal")
        case .high: String(localized: "High")
        case .veryHigh: String(localized: "Very high")
        }
    }
}
