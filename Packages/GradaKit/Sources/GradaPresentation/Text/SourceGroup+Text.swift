import Foundation
import GradaDomain

nonisolated extension SourceGroup {
    public var title: String {
        switch self {
        case .sleep: String(localized: "Sleep", bundle: .module)
        case .heartRate: String(localized: "Heart Rate", bundle: .module)
        case .overnightVitals: String(localized: "HRV and Overnight Vitals", bundle: .module)
        case .activity: String(localized: "Activity", bundle: .module)
        case .workouts: String(localized: "Workouts", bundle: .module)
        case .body: String(localized: "Body", bundle: .module)
        }
    }
}
