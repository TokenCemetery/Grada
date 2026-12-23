import Foundation
import GradaDomain

nonisolated extension CalendarMetric {
    var title: String {
        switch self {
        case .health: String(localized: "Health")
        case .recovery: String(localized: "Recovery")
        case .activity: String(localized: "Activity")
        case .workouts: String(localized: "Workouts")
        case .cycle: String(localized: "Cycle", comment: "Calendar type: the menstrual cycle")
        }
    }
}
