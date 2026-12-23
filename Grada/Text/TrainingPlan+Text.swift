import Foundation
import GradaDomain

nonisolated extension TrainingPlan.Level {
    var text: String {
        switch self {
        case .rest: String(localized: "Rest day")
        case .easy: String(localized: "Easy session, 30–40 minutes")
        case .moderate: String(localized: "Moderate session, 40–60 minutes")
        case .hard: String(localized: "Hard session, 45–60 minutes")
        }
    }
}

nonisolated extension TrainingPlan.Suggestion {
    var reason: String {
        let week = basis.reason
        // A hard session is only suggested with high readiness.
        return level == .hard ? String(localized: "Training readiness is high. \(week)") : week
    }
}

nonisolated extension TrainingPlan.Basis {
    var reason: String {
        switch self {
        case let .bodyWarning(warning):
            return warning.reason
        case let .loadVeryHigh(ratio):
            let ratioText = Self.ratioText(ratio)
            return String(localized: "This week's load is \(ratioText)× your 4-week average, so give it a few calmer days.")
        case let .lowReadiness(readiness):
            return String(localized: "Training readiness is low (\(readiness.reason)).")
        case let .recovering(recovered):
            return String(localized: "Still recovering from your last workout until \(recovered.formatted(date: .omitted, time: .shortened)).")
        case let .loadHigh(ratio):
            let ratioText = Self.ratioText(ratio)
            return String(localized: "This week's load is \(ratioText)× your 4-week average, so hold it steady.")
        case .goalsMet:
            return String(localized: "Your week's training goals are met, so today's session is a bonus.")
        case .keepMoving:
            return String(localized: "A comfortable session keeps you moving.")
        case let .workoutsBehind(done, goal):
            return done == 1 ? String(localized: "1 of \(whole(goal)) workouts in the last 7 days.")
                : String(localized: "\(done) of \(whole(goal)) workouts in the last 7 days.")
        case let .intensityBehind(minutes, goal):
            return String(localized: "\(whole(minutes)) of \(whole(goal)) intensity minutes in the last 7 days.")
        }
    }

    private static func ratioText(_ ratio: Double) -> String {
        ratio.formatted(.number.precision(.fractionLength(1)))
    }

    private func whole(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }
}
