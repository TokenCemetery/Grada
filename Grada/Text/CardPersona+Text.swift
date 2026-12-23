import Foundation
import GradaDomain

nonisolated extension CardPersona {
    var title: String {
        switch self {
        case .health: String(localized: "Health")
        case .recovery: String(localized: "Recovery")
        case .training: String(localized: "Training")
        }
    }

    /// Leads with what sets the set apart from the others (#289): steps with exercise minutes for Health, sleep
    /// consistency for Recovery, load, readiness and VO₂ max for Training.
    var summary: String {
        switch self {
        case .health: String(localized: "Everyday activity and exercise, with sleep and recovery")
        case .recovery: String(localized: "How well you recover: sleep consistency, HRV and sleep need")
        case .training: String(localized: "Training load, readiness and fitness")
        }
    }
}
