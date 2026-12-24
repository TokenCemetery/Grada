import Foundation
import GradaDomain

nonisolated extension TopCard {
    public var title: String {
        switch self {
        case .healthStatus: CardKind.healthStatus.title
        case .overallStatus: String(localized: "Overall Status", bundle: .module, comment: "Home's top card with a circle each for load, Resources and sleep")
        case .dayProgress: String(localized: "My Day", bundle: .module, comment: "Home's top card with nested rings for load, Resources and sleep")
        }
    }

    public var summary: String {
        switch self {
        case .healthStatus: String(localized: "Last night's vitals against your normal range", bundle: .module)
        case .overallStatus: String(localized: "Load, Resources and sleep at a glance", bundle: .module)
        case .dayProgress: String(localized: "Load, Resources and sleep as rings", bundle: .module)
        }
    }
}
