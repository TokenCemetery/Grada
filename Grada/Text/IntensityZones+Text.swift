import Foundation
import GradaDomain

nonisolated extension IntensityZones.Zone {
    var title: String {
        switch self {
        case .low: String(localized: "Low")
        case .threshold: String(localized: "Threshold")
        case .high: String(localized: "High")
        }
    }
}
