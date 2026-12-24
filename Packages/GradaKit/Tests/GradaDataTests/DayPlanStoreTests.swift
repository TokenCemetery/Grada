import Foundation
import Testing
@testable import GradaData
@testable import GradaDomain

@MainActor
struct DayPlanStoreTests {
    /// 2026-11-16, 00:00 UTC.
    private let today = Date(timeIntervalSince1970: 1_794_787_200)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// One suite per test: Swift Testing runs tests in parallel, and a shared suite gets cleared mid-test.
    private func freshDefaults(_ name: String = #function) throws -> UserDefaults {
        let suite = "DayPlanStoreTests.\(name)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// Plans on users' devices are in this format, so it must keep loading.
    @Test func readsPlansSavedByEarlierVersions() throws {
        let defaults = try freshDefaults()
        let json = """
            {"2026-11-15":{"bedtime":816562800},
             "2026-11-16":{"focus":"training","training":"moderate","trainingReason":"Your week needs it",
                           "trainingGoal":"workouts","stepsGoal":8000,"bodyWarning":false,"bedtime":816562800}}
            """
        defaults.set(Data(json.utf8), forKey: "dayPlans")
        let store = DayPlanStore(defaults: defaults)
        let bedtime = Date(timeIntervalSinceReferenceDate: 816_562_800)
        #expect(store.plan(for: today, calendar: calendar)
                == DayPlan(focus: .training, training: .moderate, trainingReason: "Your week needs it", trainingGoal: "workouts",
                           stepsGoal: 8_000, bodyWarning: false, bedtime: bedtime))
        #expect(store.plan(for: today.addingTimeInterval(-86_400), calendar: calendar) == DayPlan(bedtime: bedtime))
    }

    /// The training's reason is saved as facts, in this format from #320 on.
    @Test func readsASavedTrainingBasis() throws {
        let defaults = try freshDefaults()
        let json = """
            {"2026-11-15":{"focus":"training","training":"easy",
                           "trainingBasis":{"lowReadiness":{"_0":{"rating":"poor","measured":4,
                                                                  "off":[{"sleepScore":{}},{"hrv":{"_0":{"low":{}}}}]}}}},
             "2026-11-16":{"focus":"training","training":"easy",
                           "trainingBasis":{"bodyWarning":{"_0":{"restingHeartRateHigh":{"_0":62,"normal":[52,58]}}}}}}
            """
        defaults.set(Data(json.utf8), forKey: "dayPlans")
        let store = DayPlanStore(defaults: defaults)
        #expect(store.plan(for: today, calendar: calendar)?.trainingBasis == .bodyWarning(.restingHeartRateHigh(62, normal: 52...58)))
        #expect(store.plan(for: today.addingTimeInterval(-86_400), calendar: calendar)?.trainingBasis
                == .lowReadiness(.init(rating: .poor, measured: 4, off: [.sleepScore, .hrv(.low)])))
    }

    @Test func everyTrainingBasisIsReadBack() throws {
        let store = DayPlanStore(defaults: try freshDefaults())
        let bases: [TrainingPlan.Basis] = [
            .bodyWarning(.hrvLow), .loadVeryHigh(ratio: 1.62), .lowReadiness(.init(rating: .poor, measured: 3, off: [.load, .recovery])),
            .recovering(until: today), .loadHigh(ratio: 1.4), .goalsMet, .keepMoving, .workoutsBehind(done: 1, goal: 3),
            .intensityBehind(minutes: 99.6, goal: 150),
        ]
        for (index, basis) in bases.enumerated() {
            let day = today.addingTimeInterval(Double(index) * 86_400)
            store.saveMorning(DayPlan(focus: .training, training: .easy, trainingBasis: basis), for: day, goals: GoalHistory(),
                              calendar: calendar)
            #expect(store.plan(for: day, calendar: calendar)?.trainingBasis == basis)
        }
    }

    @Test func anUnknownTrainingBasisKeepsEveryPlan() throws {
        let defaults = try freshDefaults()
        let json = """
            {"2026-11-15":{"focus":"steps","stepsGoal":8000},
             "2026-11-16":{"focus":"training","training":"easy","trainingBasis":{"fromALaterVersion":{}}}}
            """
        defaults.set(Data(json.utf8), forKey: "dayPlans")
        let store = DayPlanStore(defaults: defaults)
        #expect(store.plan(for: today, calendar: calendar) == DayPlan(focus: .training, training: .easy))
        #expect(store.plan(for: today.addingTimeInterval(-86_400), calendar: calendar) == DayPlan(focus: .steps, stepsGoal: 8_000))
    }

    @Test func morningPlanIsSavedOnceAndBedtimeEachTime() throws {
        let defaults = try freshDefaults()
        let store = DayPlanStore(defaults: defaults)
        let first = store.saveMorning(DayPlan(focus: .steps, training: .easy, stepsGoal: 8_000), for: today,
                                      goals: GoalHistory(), calendar: calendar)
        let second = store.saveMorning(DayPlan(focus: .training, training: .hard), for: today,
                                       goals: GoalHistory(), calendar: calendar)
        #expect(second == first, "A report reloaded later in the day keeps the morning's plan")
        let bedtime = today.addingTimeInterval(23 * 3600)
        store.saveBedtime(today.addingTimeInterval(22 * 3600), for: today, calendar: calendar)
        store.saveBedtime(bedtime, for: today, calendar: calendar)
        #expect(DayPlanStore(defaults: defaults).plan(for: today, calendar: calendar)
                == DayPlan(focus: .steps, training: .easy, stepsGoal: 8_000, bedtime: bedtime), "Read back from the defaults")
    }

    @Test func oldPlansAreDropped() throws {
        let store = DayPlanStore(defaults: try freshDefaults())
        for offset in 0..<10 {
            store.saveBedtime(today, for: today.addingTimeInterval(Double(offset) * 86_400), calendar: calendar)
        }
        let kept = (0..<10).filter { store.plan(for: today.addingTimeInterval(Double($0) * 86_400), calendar: calendar) != nil }
        #expect(kept == Array(3..<10), "The last \(DayPlanStore.keptDays) days stay")
    }
}
