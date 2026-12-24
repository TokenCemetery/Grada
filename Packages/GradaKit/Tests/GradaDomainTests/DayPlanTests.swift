import Foundation
import Testing
@testable import GradaDomain

/// When a newer morning plan replaces the saved one.
struct DayPlanTests {
    private let today = Date(timeIntervalSince1970: 1_794_787_200)

    private func learning(_ metric: GoalMetric) -> GoalHistory {
        GoalHistory([GoalEntry(metric: metric, value: metric.startingValue, effectiveFrom: today, reason: .learning)])
    }

    @Test func theFirstMorningPlanFillsInBesideTheBedtime() {
        let bedtime = today.addingTimeInterval(23 * 3600)
        var saved = DayPlan(bedtime: bedtime)
        saved.replaceMorning(with: DayPlan(focus: .training, training: .hard, trainingReason: "Ready", trainingGoal: "workouts",
                                           stepsGoal: 8_000, bodyWarning: false), goals: GoalHistory(), on: today)
        #expect(saved == DayPlan(focus: .training, training: .hard, trainingReason: "Ready", trainingGoal: "workouts",
                                 stepsGoal: 8_000, bodyWarning: false, bedtime: bedtime))
    }

    @Test func aReportReloadedLaterKeepsTheMorningsPlan() {
        let first = DayPlan(focus: .steps, training: .easy, stepsGoal: 8_000)
        var saved = first
        saved.replaceMorning(with: DayPlan(focus: .training, training: .hard), goals: GoalHistory(), on: today)
        #expect(saved == first)
    }

    @Test func aLaterBodyWarningReplacesTheMorningPlanOnce() {
        var saved = DayPlan(focus: .steps, training: .hard, bodyWarning: false)
        let warned = DayPlan(focus: .training, training: .easy, bodyWarning: true)
        saved.replaceMorning(with: warned, goals: GoalHistory(), on: today)
        #expect(saved == warned, "Last night's HRV arrived later and was low")
        saved.replaceMorning(with: DayPlan(focus: .training, training: .rest, bodyWarning: true), goals: GoalHistory(), on: today)
        #expect(saved == warned, "Only the first warning replaces it")
    }

    @Test func aPlanOnALearningGoalIsReplaced() {
        let newer = DayPlan(focus: .training, training: .easy)
        var steps = DayPlan(focus: .steps, stepsGoal: 8_000)
        steps.replaceMorning(with: newer, goals: learning(.workouts), on: today)
        #expect(steps.focus == .steps, "Another goal is learning")
        steps.replaceMorning(with: newer, goals: learning(.steps), on: today)
        #expect(steps == newer)

        var training = DayPlan(focus: .training, training: .hard, trainingGoal: GoalMetric.workouts.rawValue)
        training.replaceMorning(with: newer, goals: learning(.steps), on: today)
        #expect(training.training == .hard, "The steps goal didn't drive the session")
        training.replaceMorning(with: newer, goals: learning(.workouts), on: today)
        #expect(training == newer)
    }
}
