import Foundation
import GradaDomain

nonisolated extension VO2MaxZones.Zone {
    public var word: String {
        switch self {
        case .poor: String(localized: "Poor", bundle: .module)
        case .fair: String(localized: "Fair", bundle: .module)
        case .good: String(localized: "Good", bundle: .module)
        case .excellent: String(localized: "Excellent", bundle: .module)
        case .superior: String(localized: "Superior", bundle: .module)
        }
    }
}
