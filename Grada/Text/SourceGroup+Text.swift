import Foundation
import GradaDomain

nonisolated extension SourceGroup {
    var title: String {
        switch self {
        case .sleep: String(localized: "Sleep")
        case .heartRate: String(localized: "Heart Rate")
        case .overnightVitals: String(localized: "HRV and Overnight Vitals")
        case .activity: String(localized: "Activity")
        case .workouts: String(localized: "Workouts")
        case .body: String(localized: "Body")
        }
    }
}
