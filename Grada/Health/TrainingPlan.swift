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
    }

    struct Input {
        var readiness: TrainingReadiness.Result?
        /// A resting heart rate or HRV warning this morning.
        var bodyWarning: Recommendation?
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

    /// What decided the session, with the numbers its sentence needs.
    enum Basis: Equatable {
        case bodyWarning(Recommendation)
        /// The acute:chronic load ratio, in the danger zone.
        case loadVeryHigh(ratio: Double)
        case lowReadiness(TrainingReadiness.Result)
        case recovering(until: Date)
        /// The ratio, above the sweet spot but short of the danger zone.
        case loadHigh(ratio: Double)
        case goalsMet
        /// Nothing holds training back, and too little is known to call the week's goals met.
        case keepMoving
        case workoutsBehind(done: Int, goal: Double)
        case intensityBehind(minutes: Double, goal: Double)
    }

    struct Suggestion: Equatable {
        let level: Level
        let basis: Basis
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

        if let warning = input.bodyWarning {
            let rest = input.readiness?.rating == .poor || ratio >= Strain.dangerRatio
            return Suggestion(level: rest ? .rest : .easy, basis: .bodyWarning(warning), isPriority: true)
        }
        if ratio >= Strain.dangerRatio {
            return Suggestion(level: .rest, basis: .loadVeryHigh(ratio: ratio), isPriority: behind)
        }
        if let readiness = input.readiness, readiness.rating == .poor {
            return Suggestion(level: .easy, basis: .lowReadiness(readiness), isPriority: behind)
        }
        if let recovered = input.recoveredAt {
            return Suggestion(level: .easy, basis: .recovering(until: recovered), isPriority: behind)
        }
        if ratio > Strain.sweetSpot.upperBound {
            return Suggestion(level: .easy, basis: .loadHigh(ratio: ratio), isPriority: behind)
        }
        guard behind else {
            // Met only when there's data to say so; without a workouts goal or intensity minutes, nothing is known.
            let met = input.workoutsGoal != nil || (input.intensityMinutes != nil && input.intensityGoal != nil)
            return Suggestion(level: input.readiness?.rating == .good ? .moderate : .easy,
                              basis: met ? .goalsMet : .keepMoving, isPriority: false)
        }
        let basis: Basis = workoutsBehind
            ? .workoutsBehind(done: input.workouts, goal: input.workoutsGoal ?? 0)
            : .intensityBehind(minutes: input.intensityMinutes ?? 0, goal: input.intensityGoal ?? 0)
        return Suggestion(level: input.readiness?.rating == .good ? .hard : .moderate,
                          basis: basis, isPriority: true, weeklyGoal: workoutsBehind ? .workouts : .intensityMinutes)
    }

    /// `reason` is already text: the day's plan keeps it as the morning report said it.
    static func recommendation(_ level: Level, reason: String) -> Recommendation {
        .training(level, reason: reason)
    }
}
