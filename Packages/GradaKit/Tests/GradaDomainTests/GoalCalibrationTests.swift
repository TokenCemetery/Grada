import Foundation
import Testing
@testable import GradaDomain

struct GoalCalibrationTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    // Wednesday. The current week, including any readings on Monday and Tuesday, is incomplete.
    private var today: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 4))! }

    private func day(_ offset: Int) -> Date { calendar.dayStart(byAdding: offset, to: today) }

    @Test(arguments: [GoalMetric.steps, .floors, .activeEnergy])
    func dailyCalibrationUsesItsOwnWindowAndIncludesMeasuredZeroes(_ metric: GoalMetric) {
        let first = -metric.calibrationWindow
        var readings = Dictionary(uniqueKeysWithValues: (0..<(metric.minimumObservations - 1)).map {
            (day(first + $0), 0.0)
        })
        readings[day(first - 1)] = 80_000
        readings[today] = 80_000
        let sparse = GoalCalibration.activity(metric, daily: readings, today: today, calendar: calendar)
        #expect(sparse.observationCount == sparse.minimumObservations - 1)
        #expect(sparse.isLearning)
        #expect(sparse.value == metric.startingValue)

        readings[day(-1)] = 0
        let ready = GoalCalibration.activity(metric, daily: readings, today: today, calendar: calendar)
        #expect(!ready.isLearning)
        #expect(ready.observationCount == ready.minimumObservations)
        #expect(ready.value == metric.step)
    }

    @Test func dailyMedianAveragesBothMiddleValuesThenRounds() {
        let values: [Double] = [0, 250, 500, 1_000, 1_250, 2_000, 5_000, 10_000]
        let readings = Dictionary(uniqueKeysWithValues: zip((-8 ... -1).map(day), values))
        let result = GoalCalibration.activity(.steps, daily: readings, today: today, calendar: calendar)
        #expect(result.value == 1_250)
    }

    @Test(arguments: [GoalMetric.intensityMinutes, .workouts])
    func weeklyCalibrationCountsOnlyFullyMeasuredLocalWeeks(_ metric: GoalMetric) {
        let unit = metric == .intensityMinutes ? 20.0 : 1.0
        let totals = metric == .intensityMinutes ? [2.0, 3, 4] : [1.0, 2, 4, 5]
        var readings: [Date: Double] = [:]
        for week in 1...metric.calibrationWindow {
            let total = week <= totals.count ? totals[week - 1] * unit : 100
            for offset in 0..<7 {
                readings[day(-2 - 7 * week + offset)] = offset == 0 ? total : 0
            }
            if week >= totals.count { readings[day(-2 - 7 * week + 6)] = nil }
        }
        readings[day(-2)] = 1_000
        readings[day(-1)] = 1_000
        let sparse = GoalCalibration.activity(metric, daily: readings, today: today, calendar: calendar)
        #expect(sparse.observationCount == sparse.minimumObservations - 1)
        #expect(sparse.isLearning)

        readings[day(-2 - 7 * totals.count + 6)] = 0
        let ready = GoalCalibration.activity(metric, daily: readings, today: today, calendar: calendar)
        let expected: Double = metric == .intensityMinutes ? 60 : 3
        #expect(!ready.isLearning)
        #expect(ready.value == expected)
    }

    @Test func aWorkoutDayMeasuresItselfAndZeroesNeedEvidenceInTheWindow() {
        let monday = day(-9)
        let sunday = day(-3)
        let steps = calendar.dayStarts(6, endingOn: sunday).map { DayValue(day: $0, value: 0) }
        let todayOnly = WorkoutSummary(id: "later", start: today, duration: 3600, storedName: "Walk",
                                       symbol: "figure.walk", energyKcal: nil, averageHeartRate: nil)
        #expect(Goals.workoutDays([todayOnly], steps: steps, from: monday, before: day(-2), calendar: calendar).isEmpty)
        let session = WorkoutSummary(id: "session", start: monday, duration: 3600, storedName: "Walk",
                                     symbol: "figure.walk", energyKcal: nil, averageHeartRate: nil)
        let covered = Goals.workoutDays([session], steps: steps, from: monday, before: day(-2), calendar: calendar)
        #expect(covered.count == 7)
        #expect(covered[monday] == 1)
        #expect(covered[sunday] == 0)
    }

    @Test func sleepLearnsFromFourDistinctWeekendWakeDaysAndKeepsAgeBounds() {
        let weekendDays = calendar.dayStarts(28, endingOn: today).filter { calendar.isDateInWeekend($0) }
        let nights = weekendDays.suffix(4).map { SleepNight(wakeDay: $0, stages: [:], unspecified: 10 * 3600) }
        let weekday = SleepNight(wakeDay: today, stages: [:], unspecified: 10 * 3600)
        let missing = Array(nights.dropLast()) + [nights[0], weekday]
        let sparse = GoalCalibration.sleep(nights: missing, today: today, age: 65, calendar: calendar)
        #expect(sparse.observationCount == 3)
        #expect(sparse.isLearning)
        #expect(sparse.value == SleepNeed.baseline)

        let ready = GoalCalibration.sleep(nights: nights, today: today, age: 65, calendar: calendar)
        let ageLimit: TimeInterval = 8 * 3600
        #expect(ready.observationCount == 4)
        #expect(!ready.isLearning)
        #expect(ready.value == ageLimit)
    }
}
