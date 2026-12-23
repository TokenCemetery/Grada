import Foundation
import GradaDomain

nonisolated extension DayRating {
    public var title: String {
        switch self {
        case .good: String(localized: "Good", bundle: .module)
        case .fair: String(localized: "Fair", bundle: .module)
        case .poor: String(localized: "Poor", bundle: .module)
        }
    }
}
