import Foundation
import GradaDomain

nonisolated extension HealthAge.Impact {
    var name: String {
        switch kind {
        case .vo2Max: String(localized: "VO₂ Max")
        case .restingHeartRate: String(localized: "Resting HR")
        case .steps: String(localized: "Steps")
        case .sleep: String(localized: "Sleep")
        case .exercise: String(localized: "Exercise")
        }
    }
}
