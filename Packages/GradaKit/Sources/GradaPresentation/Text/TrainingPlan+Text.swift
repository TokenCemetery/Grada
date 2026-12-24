import Foundation
import GradaDomain

nonisolated extension TrainingPlan.Level {
    var text: String {
        switch self {
        case .rest: String(localized: "Rest day", bundle: .module)
        case .easy: String(localized: "Easy session, 30–40 minutes", bundle: .module)
        case .moderate: String(localized: "Moderate session, 40–60 minutes", bundle: .module)
        case .hard: String(localized: "Hard session, 45–60 minutes", bundle: .module)
        }
    }
}

nonisolated extension TrainingPlan.Suggestion {
    var reason: String { basis.reason(for: level) }
}

nonisolated extension DayPlan {
    /// Why the day's training, in the app's language; plans saved by earlier versions keep the language they had then.
    var trainingReasonText: String? {
        if let training, let trainingBasis { return trainingBasis.reason(for: training) }
        return trainingReason
    }
}

nonisolated extension TrainingPlan.Basis {
    func reason(for level: TrainingPlan.Level) -> String {
        // A hard session is only suggested with high readiness.
        level == .hard ? String(localized: "Training readiness is high. \(reason)", bundle: .module) : reason
    }

    var reason: String {
        switch self {
        case let .bodyWarning(warning):
            return warning.reason
        case let .loadVeryHigh(ratio):
            let ratioText = Self.ratioText(ratio)
            return String(localized: "This week's load is \(ratioText)× your 4-week average, so give it a few calmer days.", bundle: .module)
        case let .lowReadiness(readiness):
            return String(localized: "Training readiness is low (\(readiness.reason)).", bundle: .module)
        case let .recovering(recovered):
            return String(localized: "Still recovering from your last workout until \(recovered.formatted(date: .omitted, time: .shortened)).", bundle: .module)
        case let .loadHigh(ratio):
            let ratioText = Self.ratioText(ratio)
            return String(localized: "This week's load is \(ratioText)× your 4-week average, so hold it steady.", bundle: .module)
        case .goalsMet:
            return String(localized: "Your week's training goals are met, so today's session is a bonus.", bundle: .module)
        case .keepMoving:
            return String(localized: "A comfortable session keeps you moving.", bundle: .module)
        case let .workoutsBehind(done, goal):
            return done == 1 ? String(localized: "1 of \(whole(goal)) workouts in the last 7 days.", bundle: .module)
                : String(localized: "\(done) of \(whole(goal)) workouts in the last 7 days.", bundle: .module)
        case let .intensityBehind(minutes, goal):
            return String(localized: "\(whole(minutes)) of \(whole(goal)) intensity minutes in the last 7 days.", bundle: .module)
        }
    }

    private static func ratioText(_ ratio: Double) -> String {
        ratio.formatted(.number.precision(.fractionLength(1)))
    }

    private func whole(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }
}
