import Foundation
import GradaDomain

nonisolated extension VO2MaxZones.Zone {
    var word: String {
        switch self {
        case .poor: String(localized: "Poor")
        case .fair: String(localized: "Fair")
        case .good: String(localized: "Good")
        case .excellent: String(localized: "Excellent")
        case .superior: String(localized: "Superior")
        }
    }
}
