import Foundation
import GradaDomain

nonisolated extension CardPersona {
    public var title: String {
        switch self {
        case .health: String(localized: "Health", bundle: .module)
        case .recovery: String(localized: "Recovery", bundle: .module)
        case .training: String(localized: "Training", bundle: .module)
        }
    }

    /// Leads with what sets the set apart from the others (#289): steps with exercise minutes for Health, sleep
    /// consistency for Recovery, load, readiness and VO₂ max for Training.
    public var summary: String {
        switch self {
        case .health: String(localized: "Everyday activity and exercise, with sleep and recovery", bundle: .module)
        case .recovery: String(localized: "How well you recover: sleep consistency, HRV and sleep need", bundle: .module)
        case .training: String(localized: "Training load, readiness and fitness", bundle: .module)
        }
    }
}
