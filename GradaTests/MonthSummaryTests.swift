import Foundation
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain

struct MonthSummaryTests {
    /// Fourteen days alternating around `mean` by `swing`, so the SD is a little over `swing`.
    private func days(_ mean: Double, swing: Double, count: Int = 14) -> [Double] {
        (0..<count).map { mean + ($0.isMultiple(of: 2) ? swing : -swing) }
    }

    @Test func changeBeyondAFifthOfTheDailySpreadCounts() {
        // Steps vary by about ±500 a day, so 0.2 × SD is ~130 and the averages' 95% interval about ±400.
        let row = MonthSummary.row(.steps, current: days(9_000, swing: 500), previous: days(8_200, swing: 500))
        #expect(row.average == 9_000)
        #expect(row.previous == 8_200)
        #expect(row.change == .changed(800))
    }

    @Test func smallChangeIsSteady() {
        let row = MonthSummary.row(.steps, current: days(8_300, swing: 1_500), previous: days(8_200, swing: 1_500))
        #expect(row.change == .steady)
    }

    @Test func tooFewDaysHaveNoAverageOrChange() {
        let row = MonthSummary.row(.restingHeartRate, current: days(55, swing: 2, count: 13), previous: days(58, swing: 2))
        #expect(row.average == nil, "13 days aren't enough")
        #expect(row.previous == 58)
        #expect(row.days == 13)
        #expect(row.change == .unknown)
    }

    @Test func exerciseIsPerWeek() {
        let row = MonthSummary.row(.exercise, current: days(30, swing: 5), previous: days(20, swing: 5))
        #expect(row.average == 210)
        #expect(row.change == .changed(70), "10 more minutes a day is 70 a week, beyond 0.2 × the weekly spread")
    }

    @Test func vo2MaxNeedsTwoReadings() {
        let row = MonthSummary.row(.vo2Max, current: [47, 48], previous: [45, 45.5])
        #expect(row.average == 47.5)
        #expect(row.change == .steady, "Two readings a side can't separate 2.25 from their spread")
        #expect(MonthSummary.row(.vo2Max, current: [47], previous: [45, 45]).change == .unknown)
    }

    /// The same spread around averages 0.3 SD apart: past 0.2 × SD, but within what 30 noisy days explain (#238).
    @Test func noiseAloneIsSteady() throws {
        let current = days(8_450, swing: 1_500, count: 30), previous = Array(days(8_000, swing: 1_500, count: 30).reversed())
        let spread = try #require(MonthSummary.standardDeviation(current + previous))
        #expect(450 > 0.2 * spread)
        #expect(MonthSummary.row(.steps, current: current, previous: previous).change == .steady)
    }

    @Test func shiftOfOneSDIsAChange() {
        let row = MonthSummary.row(.steps, current: days(9_500, swing: 1_500, count: 30), previous: days(8_000, swing: 1_500, count: 30))
        #expect(row.change == .changed(1_500))
    }

    /// 2,000 steps is about half the spread, but 14 days that vary by ±4,000 can't pin down either average.
    @Test func largeButUncertainDifferenceIsSteady() {
        let row = MonthSummary.row(.steps, current: days(10_000, swing: 4_000), previous: days(8_000, swing: 4_000))
        #expect(row.change == .steady)
    }

    /// With enough values even a tiny difference is outside the interval; it still has to be worth noticing. No real
    /// month has the 1,000 days this takes: with up to 31 a side the interval is always wider than 0.2 × SD.
    @Test func clearButTinyDifferenceIsSteady() throws {
        let current = days(8_015, swing: 100, count: 1_000), previous = days(8_000, swing: 100, count: 1_000)
        let halfWidth = try #require(TagEffect.welchHalfWidth(current, previous))
        let spread = try #require(MonthSummary.standardDeviation(current + previous))
        #expect(15 > halfWidth)
        #expect(15 < 0.2 * spread)
        #expect(MonthSummary.row(.steps, current: current, previous: previous).change == .steady)
    }

    /// Exercise is shown per week, and the test runs on the daily values, so the verdict doesn't depend on the scale.
    @Test func exerciseScaleDoesNotChangeTheVerdict() {
        for (current, previous) in [(days(30, swing: 5), days(20, swing: 5)), (days(30, swing: 20), days(20, swing: 20)),
                                    (days(22, swing: 5), days(20, swing: 5))] {
            let weekly = MonthSummary.row(.exercise, current: current, previous: previous).change
            let daily = MonthSummary.row(.restingHeartRate, current: current, previous: previous).change
            switch (weekly, daily) {
            case (.changed(let week), .changed(let day)): #expect(abs(week - day * 7) < 1e-9)
            default: #expect(weekly == daily)
            }
        }
    }

    @Test func twoReadingsAndConstantValuesDoNotCrash() {
        #expect(MonthSummary.row(.vo2Max, current: [47, 47], previous: [45, 45]).change == .changed(2))
        #expect(MonthSummary.row(.vo2Max, current: [45, 45], previous: [45, 45]).change == .steady)
        #expect(MonthSummary.row(.vo2Max, current: [47, 48], previous: [45, 45]).change == .steady)
        #expect(MonthSummary.row(.steps, current: days(8_000, swing: 0), previous: days(8_000, swing: 0)).change == .steady)
    }

    /// Months drawn from the same distribution should read "changed" about 5% of the time, not 44% (#238).
    @Test func sameDistributionRarelyReadsChanged() {
        var state: UInt64 = 238
        func uniform() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Double(state >> 11) + 0.5) / Double(1 << 53)
        }
        func normal() -> Double { (-2 * log(uniform())).squareRoot() * cos(2 * .pi * uniform()) }
        let month = { (0..<30).map { _ in 8_000 + 1_500 * normal() } }
        let changed = (0..<500).filter { _ in
            if case .changed = MonthSummary.row(.steps, current: month(), previous: month()).change { return true }
            return false
        }.count
        #expect(changed < 50, "\(changed) of 500")
    }

    @Test func standardDeviationIsTheSampleOne() {
        #expect(MonthSummary.standardDeviation([2, 4, 4, 4, 5, 5, 7, 9]) == (32.0 / 7).squareRoot())
        #expect(MonthSummary.standardDeviation([1]) == nil)
    }

    /// Sample data covers every day up to today, so this month has one step value per finished day so far: today's
    /// partial count is left out (#163).
    @Test func sampleDataSplitsDaysByMonth() async throws {
        let calendar = Calendar.current
        let summary = try await MonthSummary.load(month: .now, source: SampleDataSource(), calendar: calendar)
        #expect(summary.month == calendar.dateInterval(of: .month, for: .now)?.start)
        #expect(summary.rows.map(\.metric) == MonthSummary.Metric.allCases)
        let steps = try #require(summary.rows.first { $0.metric == .steps })
        #expect(steps.days == calendar.component(.day, from: .now) - 1)
        let heartRate = try #require(summary.rows.first { $0.metric == .restingHeartRate })
        #expect(heartRate.days == calendar.component(.day, from: .now))
        #expect(steps.previous != nil, "Last month is complete")
    }

    /// Exercise on every other day: worn days without exercise count as 0, so last month's average is about 105 a
    /// week (#235); days the watch wasn't worn are left out, so it's 210 (#173).
    @Test func exerciseCountsWornDaysWithoutExerciseAsZero() async throws {
        let calendar = Calendar.current
        let previousMonth = try #require(calendar.date(byAdding: .month, value: -1, to: .now))
        func previousExercise(wornEveryDay: Bool) async throws -> Double? {
            let source = SparseExerciseSource(wornEveryDay: wornEveryDay, every: 2)
            let summary = try await MonthSummary.load(month: .now, source: source, calendar: calendar)
            return try #require(summary.rows.first { $0.metric == .exercise }).previous
        }
        let monthDays = try #require(calendar.range(of: .day, in: .month, for: previousMonth)).count
        let exerciseDays = try await SparseExerciseSource(every: 2).daily(.exerciseMinutes, days: 70)
            .filter { $0.value != nil && calendar.isDate($0.day, equalTo: previousMonth, toGranularity: .month) }.count

        #expect(try await previousExercise(wornEveryDay: true) == 30 * Double(exerciseDays) / Double(monthDays) * 7)
        #expect(try await previousExercise(wornEveryDay: false) == 210)
    }
}
