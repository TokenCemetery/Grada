import Foundation
import GradaDomain

nonisolated extension Mobility {
    static func speedUnit(usesMetric: Bool) -> String {
        usesMetric ? String(localized: "km/h", bundle: .module, comment: "Unit: kilometres per hour") : String(localized: "mph", bundle: .module, comment: "Unit: miles per hour")
    }
}

nonisolated extension Mobility.Steadiness {
    var title: String {
        switch self {
        case .ok: String(localized: "steadiness.ok", defaultValue: "OK", bundle: .module, comment: "Apple Walking Steadiness class")
        case .low: String(localized: "steadiness.low", defaultValue: "Low", bundle: .module, comment: "Apple Walking Steadiness class")
        case .veryLow: String(localized: "steadiness.veryLow", defaultValue: "Very Low", bundle: .module, comment: "Apple Walking Steadiness class")
        }
    }
}
