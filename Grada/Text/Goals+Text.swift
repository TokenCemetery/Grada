import Foundation
import GradaDomain

nonisolated extension GoalMetric {
    var title: String {
        switch self {
        case .steps: String(localized: "Steps")
        case .floors: String(localized: "Floors", comment: "Flights of stairs climbed")
        case .activeEnergy: String(localized: "Active energy")
        case .sleep: String(localized: "Sleep")
        case .intensityMinutes: String(localized: "Intensity minutes")
        case .workouts: String(localized: "Workouts")
        }
    }

    func formatted(_ value: Double) -> String {
        switch self {
        case .steps, .floors: value.formatted(.number.precision(.fractionLength(0)))
        case .activeEnergy: String(localized: "\(value.formatted(.number.precision(.fractionLength(0)))) kcal")
        case .sleep: DurationText.hoursMinutes(value)
        case .intensityMinutes: String(localized: "\(value.formatted(.number.precision(.fractionLength(0)))) min a week")
        case .workouts: String(localized: "\(value.formatted(.number.precision(.fractionLength(0)))) a week", comment: "Workouts per week, e.g. 3 a week")
        }
    }

    func learningText(_ count: Int) -> String {
        switch self {
        case .sleep: String(localized: "Learning · \(count) of \(minimumObservations) weekend nights")
        case .intensityMinutes, .workouts: String(localized: "Learning · \(count) of \(minimumObservations) weeks")
        default: String(localized: "Learning · \(count) of \(minimumObservations) days")
        }
    }
}

nonisolated extension GoalPreset {
    var title: String {
        switch self {
        case .gentle: String(localized: "Gentle", comment: "Goal preset name")
        case .balanced: String(localized: "Balanced", comment: "Goal preset name")
        case .active: String(localized: "Active", comment: "Goal preset name, for people who exercise regularly")
        case .athlete: String(localized: "Athlete", comment: "Goal preset name")
        }
    }

    var summary: String {
        switch self {
        case .gentle: String(localized: "Getting moving or recovering")
        case .balanced: String(localized: "General health")
        case .active: String(localized: "Regular exercise")
        case .athlete: String(localized: "Training for performance")
        }
    }
}
