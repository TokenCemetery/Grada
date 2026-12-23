import Foundation
import GradaDomain

nonisolated extension TopCard {
    var title: String {
        switch self {
        case .healthStatus: CardKind.healthStatus.title
        case .overallStatus: String(localized: "Overall Status", comment: "Home's top card with a circle each for load, Resources and sleep")
        case .dayProgress: String(localized: "My Day", comment: "Home's top card with nested rings for load, Resources and sleep")
        }
    }

    var summary: String {
        switch self {
        case .healthStatus: String(localized: "Last night's vitals against your normal range")
        case .overallStatus: String(localized: "Load, Resources and sleep at a glance")
        case .dayProgress: String(localized: "Load, Resources and sleep as rings")
        }
    }
}
