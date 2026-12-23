import Foundation
import GradaDomain

nonisolated extension Resources.Cause {
    public var title: String {
        switch self {
        case .sleep: String(localized: "Sleep", bundle: .module)
        case .rest: String(localized: "Calm rest", bundle: .module)
        case .awake: String(localized: "Being awake", bundle: .module)
        case .raisedHeartRate: String(localized: "Raised heart rate", bundle: .module)
        case .workout: String(localized: "Workouts", bundle: .module)
        }
    }
}
