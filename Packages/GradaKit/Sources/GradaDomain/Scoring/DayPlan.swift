import Foundation

/// What Grada suggested for one day, so the next report can follow up on what was actually said rather than on
/// a recalculation with newer data. Drawn from health data, so it stays in this device's UserDefaults and never
/// goes to iCloud (#111).
public nonisolated struct DayPlan: Codable, Equatable {
    public enum Focus: String, Codable {
        case training, steps, bedtime
    }

    /// The morning's focus.
    public var focus: Focus?
    public var training: TrainingPlan.Level?
    /// Why that training, as the morning report said it.
    public var trainingReason: String?
    /// The goal that drove a training session, if any.
    public var trainingGoal: String?
    public var stepsGoal: Double?
    /// Resting heart rate or HRV was off this morning.
    public var bodyWarning: Bool?
    /// Tonight's bedtime, as the evening report last gave it.
    public var bedtime: Date?

    public init(focus: Focus? = nil, training: TrainingPlan.Level? = nil, trainingReason: String? = nil,
                trainingGoal: String? = nil, stepsGoal: Double? = nil, bodyWarning: Bool? = nil, bedtime: Date? = nil) {
        self.focus = focus
        self.training = training
        self.trainingReason = trainingReason
        self.trainingGoal = trainingGoal
        self.stepsGoal = stepsGoal
        self.bodyWarning = bodyWarning
        self.bedtime = bedtime
    }

    /// Takes the morning part from `plan` if this has none yet, or if `plan` supersedes it. A report reloaded after a
    /// workout doesn't change the plan the workout followed. Only a body warning that arrives later, with last night's
    /// HRV or resting heart rate, replaces it once. A plan based on a provisional goal also gets replaced when its
    /// status becomes known. The bedtime stays.
    public mutating func replaceMorning(with plan: DayPlan, goals: GoalHistory, on day: Date) {
        let learningSteps = focus == .steps && goals.isLearning(.steps, on: day)
        guard focus == nil || (plan.bodyWarning == true && bodyWarning != true)
                || learningSteps || isTrainingGoalLearning(in: goals, on: day) else { return }
        focus = plan.focus
        training = plan.training
        trainingReason = plan.trainingReason
        trainingGoal = plan.trainingGoal
        stepsGoal = plan.stepsGoal
        bodyWarning = plan.bodyWarning
    }

    public func isTrainingGoalLearning(in goals: GoalHistory, on day: Date) -> Bool {
        guard let trainingGoal, let metric = GoalMetric(rawValue: trainingGoal) else { return false }
        return goals.isLearning(metric, on: day)
    }

    public func canNudgeTraining(in goals: GoalHistory, on day: Date) -> Bool {
        if trainingGoal != nil { return !isTrainingGoalLearning(in: goals, on: day) }
        return !goals.isLearning(.workouts, on: day) && !goals.isLearning(.intensityMinutes, on: day)
    }
}

/// Whether a day's advice was followed, judged only from Health data. Nil when the data can't say.
public nonisolated enum FollowUp {
    public enum Outcome: Equatable {
        case followed, missed
    }

    /// A bedtime within this of the planned one counts as on time. Grada's choice.
    static let bedtimeLeeway: TimeInterval = 15 * 60
    /// A workout this long counts as the planned session. Grada's choice.
    static let sessionMinutes: TimeInterval = 20 * 60

    public static func bedtime(planned: Date, actual: Date?) -> Outcome? {
        actual.map { $0 <= planned.addingTimeInterval(bedtimeLeeway) ? .followed : .missed }
    }

    public static func steps(goal: Double, steps: Double?) -> Outcome? {
        steps.map { $0 >= goal ? .followed : .missed }
    }

    /// Rest and easy days hold if no workout reached the threshold zone; moderate and hard ones need a workout
    /// of `sessionMinutes`. Workouts without heart rate, or no max heart rate, can't tell an easy day.
    public static func training(_ level: TrainingPlan.Level, workouts: [WorkoutSummary], maxHeartRate: Double?) -> Outcome? {
        switch level {
        case .rest, .easy:
            var unknown = false
            for workout in workouts {
                guard let average = workout.averageHeartRate, let maxHeartRate else { unknown = true; continue }
                if IntensityZones.zone(average, maxHeartRate: maxHeartRate) != .low { return .missed }
            }
            return unknown ? nil : .followed
        case .moderate, .hard:
            return workouts.contains { $0.duration >= sessionMinutes } ? .followed : .missed
        }
    }
}
