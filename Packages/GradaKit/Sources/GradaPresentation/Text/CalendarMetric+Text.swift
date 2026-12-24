import Foundation
import GradaDomain

nonisolated extension CalendarMetric {
    public var title: String {
        switch self {
        case .health: String(localized: "Health", bundle: .module)
        case .recovery: String(localized: "Recovery", bundle: .module)
        case .activity: String(localized: "Activity", bundle: .module)
        case .workouts: String(localized: "Workouts", bundle: .module)
        case .cycle: String(localized: "Cycle", bundle: .module, comment: "Calendar type: the menstrual cycle")
        }
    }
}
