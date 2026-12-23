import Foundation
import GradaDomain

nonisolated extension GoalMetric {
    public var title: String {
        switch self {
        case .steps: String(localized: "Steps", bundle: .module)
        case .floors: String(localized: "Floors", bundle: .module, comment: "Flights of stairs climbed")
        case .activeEnergy: String(localized: "Active energy", bundle: .module)
        case .sleep: String(localized: "Sleep", bundle: .module)
        case .intensityMinutes: String(localized: "Intensity minutes", bundle: .module)
        case .workouts: String(localized: "Workouts", bundle: .module)
        }
    }

    public func formatted(_ value: Double) -> String {
        switch self {
        case .steps, .floors: value.formatted(.number.precision(.fractionLength(0)))
        case .activeEnergy: String(localized: "\(value.formatted(.number.precision(.fractionLength(0)))) kcal", bundle: .module)
        case .sleep: DurationText.hoursMinutes(value)
        case .intensityMinutes: String(localized: "\(value.formatted(.number.precision(.fractionLength(0)))) min a week", bundle: .module)
        case .workouts: String(localized: "\(value.formatted(.number.precision(.fractionLength(0)))) a week", bundle: .module, comment: "Workouts per week, e.g. 3 a week")
        }
    }

    public func learningText(_ count: Int) -> String {
        switch self {
        case .sleep: String(localized: "Learning · \(count) of \(minimumObservations) weekend nights", bundle: .module)
        case .intensityMinutes, .workouts: String(localized: "Learning · \(count) of \(minimumObservations) weeks", bundle: .module)
        default: String(localized: "Learning · \(count) of \(minimumObservations) days", bundle: .module)
        }
    }
}

nonisolated extension GoalPreset {
    public var title: String {
        switch self {
        case .gentle: String(localized: "Gentle", bundle: .module, comment: "Goal preset name")
        case .balanced: String(localized: "Balanced", bundle: .module, comment: "Goal preset name")
        case .active: String(localized: "Active", bundle: .module, comment: "Goal preset name, for people who exercise regularly")
        case .athlete: String(localized: "Athlete", bundle: .module, comment: "Goal preset name")
        }
    }

    public var summary: String {
        switch self {
        case .gentle: String(localized: "Getting moving or recovering", bundle: .module)
        case .balanced: String(localized: "General health", bundle: .module)
        case .active: String(localized: "Regular exercise", bundle: .module)
        case .athlete: String(localized: "Training for performance", bundle: .module)
        }
    }
}
