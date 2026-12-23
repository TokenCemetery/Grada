import Foundation
import GradaDomain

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
