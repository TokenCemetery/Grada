import Foundation
import GradaDomain

nonisolated extension Resources.Cause {
    var title: String {
        switch self {
        case .sleep: String(localized: "Sleep")
        case .rest: String(localized: "Calm rest")
        case .awake: String(localized: "Being awake")
        case .raisedHeartRate: String(localized: "Raised heart rate")
        case .workout: String(localized: "Workouts")
        }
    }
}
