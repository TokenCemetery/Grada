import Foundation
import SwiftData
import Testing
@testable import GradaData
@testable import GradaDomain

@MainActor
struct GoalStoreTests {
    private let calendar = Calendar.current
    private let container: ModelContainer

    init() throws {
        container = try ModelStores.makeInMemoryContainer()
    }

    private func store() -> GoalStore {
        GoalStore(container: container, source: SampleDataSource())
    }

    /// Two complete local weeks are available for review.
    private func start(steps: Double) {
        let boundary = Goals.weekStart(on: .now, calendar: calendar)
        let weeksAgo = calendar.dayStart(byAdding: -14, to: boundary)
        container.mainContext.insert(GoalChange(GoalEntry(metric: .steps, value: steps, effectiveFrom: weeksAgo, reason: .edit)))
        try? container.mainContext.save()
    }

    @Test func nothingAdjustsWithoutAGoal() async throws {
        let store = store()
        #expect(try await store.adjustIfNeeded() == false)
        #expect(store.history.isEmpty)
    }

    /// Sample steps are about 9,000 a day, so a 5,000 goal is hit on every measured day: raised by 5%.
    @Test func raisesAGoalThatWasMetMostDays() async throws {
        let store = store()
        start(steps: 5_000)
        #expect(try await store.adjustIfNeeded() == true)
        let automatic = store.history.entries.filter { $0.reason == .automatic && $0.metric == .steps }
        #expect(automatic.first?.value == 5_250)
        #expect(automatic.allSatisfy { $0.effectiveFrom > store.history.entries.first!.effectiveFrom })
    }

    /// A 30,000 goal is hit on no day: lowered by 5%.
    @Test func lowersAGoalThatWasMissedMostDays() async throws {
        let store = store()
        start(steps: 30_000)
        #expect(try await store.adjustIfNeeded() == true)
        let automatic = store.history.entries.filter { $0.reason == .automatic && $0.metric == .steps }
        #expect(automatic.first?.value == 28_500)
    }

    @Test func adjustingTwiceDoesNotRepeatTheChange() async throws {
        let store = store()
        start(steps: 5_000)
        _ = try await store.adjustIfNeeded()
        #expect(try await store.adjustIfNeeded() == false)
    }

    /// Data can change while a review reads it, so it's checked right before the save (#333).
    @Test func anOutdatedReviewSavesNothing() async throws {
        let store = store()
        start(steps: 5_000)
        let before = try GoalHistory(context: container.mainContext)
        var steps: [String] = []
        await #expect(throws: OutdatedGoalDataError.self) {
            func isCurrent() -> Bool {
                steps.append("check")
                return false
            }
            try await store.adjustIfNeeded(isCurrent: isCurrent()) {
                steps.append("veto")
                return false
            }
        }
        #expect(steps == ["veto", "check"])
        #expect(try GoalHistory(context: container.mainContext) == before)
        #expect(try await store.adjustIfNeeded() == true)
        #expect(try await store.adjustIfNeeded(isCurrent: false) == false, "Nothing is due")
    }

    @Test func recoveryVetoIsLazyAndAProcessedWeekStaysReviewed() async throws {
        let store = store()
        var checks = 0
        #expect(try await store.adjustIfNeeded {
            checks += 1
            return true
        } == false)
        start(steps: 5_000)
        #expect(try await store.adjustIfNeeded {
            checks += 1
            return true
        })
        #expect(checks == 1)
        #expect(store.history.entries.count == 1)
        #expect(store.history.value(.steps, on: .now) == 5_000)
        let relaunched = self.store()
        #expect(try await relaunched.adjustIfNeeded() == false)
    }

    @Test func lateImportPromotesOnceAndPreservesEarlierLearning() async throws {
        let today = calendar.startOfDay(for: .now)
        let yesterday = calendar.dayStart(byAdding: -1, to: today)
        container.mainContext.insert(GoalChange(GoalEntry(metric: .steps, value: 7_500, effectiveFrom: yesterday,
                                                 reason: .learning, observationCount: 5)))
        try container.mainContext.save()
        let relaunched = self.store()
        #expect(relaunched.history.learningProgress(.steps, on: today)?.observationCount == 5)
        async let first = relaunched.recalibrateIfNeeded()
        async let second = relaunched.recalibrateIfNeeded()
        let changed = try await [first, second]
        #expect(changed.filter { $0 }.count == 1)
        let history = relaunched.history
        #expect(history.entries.filter { $0.reason == .calibrated }.count == 1)
        #expect(history.value(.steps, on: yesterday) == 7_500)
        #expect(history.isLearning(.steps, on: yesterday))
        #expect(!history.isLearning(.steps, on: today))
        #expect(try await relaunched.adjustIfNeeded() == false)
    }

    @Test func outdatedDataLeavesAGoalLearning() async throws {
        let yesterday = calendar.dayStart(byAdding: -1, to: calendar.startOfDay(for: .now))
        let learning = GoalEntry(metric: .steps, value: 7_500, effectiveFrom: yesterday, reason: .learning, observationCount: 5)
        container.mainContext.insert(GoalChange(learning))
        try container.mainContext.save()
        let store = store()
        await #expect(throws: OutdatedGoalDataError.self) { try await store.recalibrateIfNeeded(isCurrent: false) }
        #expect(store.history.entries == [learning])
        #expect(try await store.recalibrateIfNeeded())
        #expect(!store.history.isLearning(.steps, on: .now))
    }

    @Test func aPresetAndManualEditEndLearningForTheirMetrics() async throws {
        let store = store()
        try store.finishCalibration([:])
        try store.finishCalibration([:])
        #expect(store.history.entries.count == GoalMetric.allCases.count)
        try store.start(with: GoalPreset.balanced.goals, reason: .preset)
        #expect(store.history.isLearning(.sleep, on: .now))
        let sleepGoal: TimeInterval = 8 * 3600
        try store.edit(.sleep, to: sleepGoal)
        try store.edit(.intensityMinutes, to: 60)
        let preview = try await store.calibration()
        try store.finishCalibration(preview)
        #expect(try await store.recalibrateIfNeeded() == false)
        let history = store.history
        #expect(history.entries.count == GoalMetric.allCases.count)
        #expect(history.value(.intensityMinutes, on: .now) == 60)
        #expect(history.value(.sleep, on: .now) == sleepGoal)
        #expect(!history.isLearning(.steps, on: .now))
        #expect(!history.isLearning(.sleep, on: .now))
    }

    @Test func balancedValueInRestoredHistoryDoesNotBecomeProvisional() async throws {
        let store = store()
        try store.start(with: GoalPreset.balanced.goals, reason: .preset)
        let preview = try await store.calibration()
        try store.finishCalibration(preview)
        #expect(store.history.entries.count == GoalPreset.balanced.goals.count)
        #expect(store.history.value(.steps, on: .now) == 7_500)
        #expect(!store.history.isLearning(.steps, on: .now))
    }

    /// Hit 3 or 4 of 7 days: the goal holds. Weekly goals hold between 70% and 100% of the target.
    @Test func holdsAGoalMetOnSomeDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        let monday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 2))!
        let start = calendar.date(byAdding: .day, value: -7, to: monday)!
        let entry = GoalEntry(metric: .steps, value: 9_000, effectiveFrom: start, reason: .edit)
        let values: [Double] = [9_000, 9_000, 9_000, 1_000, 1_000, 1_000, 1_000]
        let daily = Dictionary(uniqueKeysWithValues: values.enumerated().map {
            (calendar.date(byAdding: .day, value: $0.offset - 7, to: monday)!, $0.element)
        })
        #expect(Goals.review(entry, daily: daily, today: monday, calendar: calendar, increaseVeto: false).changes.isEmpty)
    }
}
