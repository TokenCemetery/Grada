import Foundation

/// The day's training as a concrete session. Levels and durations are Grada's choice; the rules follow the
/// readiness, recovery and load the cards already show, so the suggestion never disagrees with them.
nonisolated enum TrainingPlan {
    enum Level: String, Codable, CaseIterable {
        case rest, easy, moderate, hard

        /// Session length, warm-up included; nil for rest.
        var minutes: ClosedRange<Int>? {
            switch self {
            case .rest: nil
            case .easy: 30...40
            case .moderate: 40...60
            case .hard: 45...60
            }
        }

        var symbol: String {
            switch self {
            case .rest: "bed.double"
            case .easy: "figure.walk"
            case .moderate: "figure.run"
            case .hard: "flame"
            }
        }

        var text: String {
            switch self {
            case .rest: String(localized: "Rest day")
            case .easy: String(localized: "Easy session, 30–40 minutes")
            case .moderate: String(localized: "Moderate session, 40–60 minutes")
            case .hard: String(localized: "Hard session, 45–60 minutes")
            }
        }
    }

    struct Input {
        var readiness: TrainingReadiness.Result?
        /// The reason of a resting heart rate or HRV warning this morning.
        var bodyWarning: String?
        var loadRatio: Double?
        /// When recovery from recent workouts ends; nil once recovered.
        var recoveredAt: Date?
        var workouts = 0
        var workoutsGoal: Double?
        var intensityMinutes: Double?
        var intensityGoal: Double?

        var shouldHoldGoalIncreases: Bool {
            readiness?.rating == .poor || bodyWarning != nil || TrainingPlan.suggest(self).level == .rest
        }
    }

    struct Suggestion: Equatable {
        let level: Level
        let reason: String
        /// A body warning or a weekly goal behind: training is then the day's focus.
        let isPriority: Bool
        /// The established goal driving a moderate or hard session.
        var weeklyGoal: GoalMetric? = nil
    }

    static func suggest(_ input: Input) -> Suggestion {
        let workoutsBehind = input.workoutsGoal.map { Double(input.workouts) < $0 } ?? false
        var intensityBehind = false
        if let minutes = input.intensityMinutes, let goal = input.intensityGoal { intensityBehind = minutes < goal }
        let behind = workoutsBehind || intensityBehind
        let ratio = input.loadRatio ?? 0
        let ratioText = ratio.formatted(.number.precision(.fractionLength(1)))

        if let warning = input.bodyWarning {
            let rest = input.readiness?.rating == .poor || ratio >= Strain.dangerRatio
            return Suggestion(level: rest ? .rest : .easy, reason: warning, isPriority: true)
        }
        if ratio >= Strain.dangerRatio {
            return Suggestion(level: .rest, reason: String(localized: "This week's load is \(ratioText)× your 4-week average, so give it a few calmer days."),
                              isPriority: behind)
        }
        if let readiness = input.readiness, readiness.rating == .poor {
            return Suggestion(level: .easy, reason: String(localized: "Training readiness is low (\(readiness.reason))."), isPriority: behind)
        }
        if let recovered = input.recoveredAt {
            return Suggestion(level: .easy, reason: String(localized: "Still recovering from your last workout until \(recovered.formatted(date: .omitted, time: .shortened))."),
                              isPriority: behind)
        }
        if ratio > Strain.sweetSpot.upperBound {
            return Suggestion(level: .easy, reason: String(localized: "This week's load is \(ratioText)× your 4-week average, so hold it steady."),
                              isPriority: behind)
        }
        guard behind else {
            // Met only when there's data to say so; without a workouts goal or intensity minutes, nothing is known.
            let met = input.workoutsGoal != nil || (input.intensityMinutes != nil && input.intensityGoal != nil)
            return Suggestion(level: input.readiness?.rating == .good ? .moderate : .easy,
                              reason: met ? String(localized: "Your week's training goals are met, so today's session is a bonus.")
                                  : String(localized: "A comfortable session keeps you moving."),
                              isPriority: false)
        }
        let week = workoutsBehind
            ? weekWorkouts(input.workouts, goal: input.workoutsGoal ?? 0)
            : String(localized: "\(whole(input.intensityMinutes ?? 0)) of \(whole(input.intensityGoal ?? 0)) intensity minutes in the last 7 days.")
        return Suggestion(level: input.readiness?.rating == .good ? .hard : .moderate,
                          reason: input.readiness?.rating == .good ? String(localized: "Training readiness is high. \(week)") : week,
                          isPriority: true, weeklyGoal: workoutsBehind ? .workouts : .intensityMinutes)
    }

    static func recommendation(_ level: Level, reason: String) -> Recommendation {
        Recommendation(symbol: level.symbol, text: level.text, reason: reason)
    }

    static func weekWorkouts(_ done: Int, goal: Double) -> String {
        done == 1 ? String(localized: "1 of \(whole(goal)) workouts in the last 7 days.")
            : String(localized: "\(done) of \(whole(goal)) workouts in the last 7 days.")
    }

    private static func whole(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }
}
