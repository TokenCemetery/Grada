import Foundation

/// What Grada suggested for one day, so the next report can follow up on what was actually said rather than on
/// a recalculation with newer data. Drawn from health data, so it stays in this device's UserDefaults and never
/// goes to iCloud (#111).
nonisolated struct DayPlan: Codable, Equatable {
    enum Focus: String, Codable {
        case training, steps, bedtime
    }

    /// The morning's focus.
    var focus: Focus?
    var training: TrainingPlan.Level?
    /// Why that training, as the morning report said it.
    var trainingReason: String?
    /// The goal that drove a training session, if any.
    var trainingGoal: String?
    var stepsGoal: Double?
    /// Resting heart rate or HRV was off this morning.
    var bodyWarning: Bool?
    /// Tonight's bedtime, as the evening report last gave it.
    var bedtime: Date?

    func isTrainingGoalLearning(in goals: GoalHistory, on day: Date) -> Bool {
        guard let trainingGoal, let metric = GoalMetric(rawValue: trainingGoal) else { return false }
        return goals.isLearning(metric, on: day)
    }

    func canNudgeTraining(in goals: GoalHistory, on day: Date) -> Bool {
        if trainingGoal != nil { return !isTrainingGoalLearning(in: goals, on: day) }
        return !goals.isLearning(.workouts, on: day) && !goals.isLearning(.intensityMinutes, on: day)
    }
}

/// Each day's plan, keyed by day. The morning part is saved the first time the day's morning report has data, so a
/// report reloaded after a workout doesn't change the plan the workout followed. Only a body warning that arrives
/// later, with last night's HRV or resting heart rate, replaces it once. A plan based on a provisional goal also
/// gets replaced when its status becomes known.
/// The bedtime is saved each time the evening report loads, so it's the latest one the user saw.
nonisolated enum DayPlanStore {
    static let key = "dayPlans"
    /// Only yesterday's and today's are read; a week covers clocks and time zones moving the day.
    static let keptDays = 7

    static func plan(for day: Date, defaults: UserDefaults, calendar: Calendar) -> DayPlan? {
        all(defaults)[DayKey.make(day, calendar: calendar)]
    }

    /// Saves the morning part if it is new or supersedes the saved advice. Returns the day's plan either way.
    @discardableResult
    static func saveMorning(_ plan: DayPlan, for day: Date, defaults: UserDefaults, calendar: Calendar,
                            goals: GoalHistory = GoalHistory()) -> DayPlan {
        update(day, defaults: defaults, calendar: calendar) { saved in
            let learningSteps = saved.focus == .steps && goals.isLearning(.steps, on: day)
            guard saved.focus == nil || (plan.bodyWarning == true && saved.bodyWarning != true)
                    || learningSteps || saved.isTrainingGoalLearning(in: goals, on: day) else { return }
            saved.focus = plan.focus
            saved.training = plan.training
            saved.trainingReason = plan.trainingReason
            saved.trainingGoal = plan.trainingGoal
            saved.stepsGoal = plan.stepsGoal
            saved.bodyWarning = plan.bodyWarning
        }
    }

    static func saveBedtime(_ bedtime: Date, for day: Date, defaults: UserDefaults, calendar: Calendar) {
        update(day, defaults: defaults, calendar: calendar) { $0.bedtime = bedtime }
    }

    @discardableResult
    private static func update(_ day: Date, defaults: UserDefaults, calendar: Calendar,
                               _ change: (inout DayPlan) -> Void) -> DayPlan {
        var plans = all(defaults)
        let key = DayKey.make(day, calendar: calendar)
        var plan = plans[key] ?? DayPlan()
        change(&plan)
        plans[key] = plan
        // Day keys sort by date, so the oldest go first.
        for old in plans.keys.sorted().dropLast(keptDays) { plans[old] = nil }
        defaults.set(try? JSONEncoder().encode(plans), forKey: Self.key)
        return plan
    }

    private static func all(_ defaults: UserDefaults) -> [String: DayPlan] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: DayPlan].self, from: $0) } ?? [:]
    }
}

/// Whether a day's advice was followed, judged only from Health data. Nil when the data can't say.
nonisolated enum FollowUp {
    enum Outcome: Equatable {
        case followed, missed
    }

    /// A bedtime within this of the planned one counts as on time. Grada's choice.
    static let bedtimeLeeway: TimeInterval = 15 * 60
    /// A workout this long counts as the planned session. Grada's choice.
    static let sessionMinutes: TimeInterval = 20 * 60

    static func bedtime(planned: Date, actual: Date?) -> Outcome? {
        actual.map { $0 <= planned.addingTimeInterval(bedtimeLeeway) ? .followed : .missed }
    }

    static func steps(goal: Double, steps: Double?) -> Outcome? {
        steps.map { $0 >= goal ? .followed : .missed }
    }

    /// Rest and easy days hold if no workout reached the threshold zone; moderate and hard ones need a workout
    /// of `sessionMinutes`. Workouts without heart rate, or no max heart rate, can't tell an easy day.
    static func training(_ level: TrainingPlan.Level, workouts: [WorkoutSummary], maxHeartRate: Double?) -> Outcome? {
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
