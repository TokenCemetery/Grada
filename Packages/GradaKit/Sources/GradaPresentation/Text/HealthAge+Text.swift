import Foundation
import GradaDomain

nonisolated extension HealthAge.Impact {
    var name: String {
        switch kind {
        case .vo2Max: String(localized: "VO₂ Max", bundle: .module)
        case .restingHeartRate: String(localized: "Resting HR", bundle: .module)
        case .steps: String(localized: "Steps", bundle: .module)
        case .sleep: String(localized: "Sleep", bundle: .module)
        case .exercise: String(localized: "Exercise", bundle: .module)
        }
    }
}
