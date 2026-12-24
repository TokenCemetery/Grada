import Foundation
import GradaDomain

nonisolated extension IntensityZones.Zone {
    var title: String {
        switch self {
        case .low: String(localized: "Low", bundle: .module)
        case .threshold: String(localized: "Threshold", bundle: .module)
        case .high: String(localized: "High", bundle: .module)
        }
    }
}
