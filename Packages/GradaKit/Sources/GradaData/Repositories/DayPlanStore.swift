import Foundation
import GradaDomain

/// Each day's plan in `UserDefaults`, as JSON keyed by day.
public final class DayPlanStore: DayPlansStore {
    static let key = "dayPlans"
    /// Only yesterday's and today's are read; a week covers clocks and time zones moving the day.
    static let keptDays = 7

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func plan(for day: Date, calendar: Calendar) -> DayPlan? {
        all()[DayKey.make(day, calendar: calendar)]
    }

    @discardableResult
    public func saveMorning(_ plan: DayPlan, for day: Date, goals: GoalHistory, calendar: Calendar) -> DayPlan {
        update(day, calendar: calendar) { $0.replaceMorning(with: plan, goals: goals, on: day) }
    }

    public func saveBedtime(_ bedtime: Date, for day: Date, calendar: Calendar) {
        update(day, calendar: calendar) { $0.bedtime = bedtime }
    }

    @discardableResult
    private func update(_ day: Date, calendar: Calendar, _ change: (inout DayPlan) -> Void) -> DayPlan {
        var plans = all()
        let key = DayKey.make(day, calendar: calendar)
        var plan = plans[key] ?? DayPlan()
        change(&plan)
        plans[key] = plan
        // Day keys sort by date, so the oldest go first.
        for old in plans.keys.sorted().dropLast(Self.keptDays) { plans[old] = nil }
        defaults.set(try? JSONEncoder().encode(plans), forKey: Self.key)
        return plan
    }

    private func all() -> [String: DayPlan] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: DayPlan].self, from: $0) } ?? [:]
    }
}
