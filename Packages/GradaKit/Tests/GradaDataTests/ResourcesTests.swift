import Foundation
import Testing
@testable import GradaData
@testable import GradaDomain

@MainActor
struct ResourcesTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private func hours(_ value: Double) -> Date { start.addingTimeInterval(value * 3600) }

    private func run(_ length: Double, heartRate: Double?, sleep: [SleepPeriod] = [], workouts: [DateInterval] = [],
                     startLevel: Double = 50) -> [TimedValue] {
        let interval = DateInterval(start: start, end: hours(length))
        let samples = heartRate.map { bpm in
            stride(from: 0, to: length * 3600, by: Resources.step).map { TimedValue(date: start.addingTimeInterval($0), value: bpm) }
        } ?? []
        return Resources.timeline(interval: interval, heartRate: samples, sleep: sleep, workouts: workouts,
                                  restingHeartRate: 55, maxHeartRate: 185, startLevel: startLevel)
    }

    @Test func sleepCharges() async throws {
        let night = [SleepPeriod(start: start, end: hours(8), stage: .core)]
        let level = try #require(run(8, heartRate: 50, sleep: night, startLevel: 20).last).value
        #expect(level > 70)
    }

    /// Being awake costs about 4 an hour: 10 hours take 80 to about 40.
    @Test func calmDayDrainsSlowly() async throws {
        let level = try #require(run(10, heartRate: 65, startLevel: 80).last).value
        #expect(level < 80 && level > 35)
    }

    @Test func calmDaytimeRestCharges() async throws {
        let level = try #require(run(2, heartRate: 56, startLevel: 50).last).value
        #expect(level > 50)
    }

    @Test func workoutDrainsMoreThanRest() async throws {
        let workout = [DateInterval(start: start, duration: 3600)]
        let worked = try #require(run(1, heartRate: 150, workouts: workout, startLevel: 80).last).value
        let rested = try #require(run(1, heartRate: 60, startLevel: 80).last).value
        #expect(worked < rested - 10)
    }

    @Test func staysWithinZeroAndHundred() {
        let night = [SleepPeriod(start: start, end: hours(24), stage: .deep)]
        #expect(run(24, heartRate: 45, sleep: night, startLevel: 90).allSatisfy { $0.value <= 100 })
        let workout = [DateInterval(start: start, duration: 24 * 3600)]
        #expect(run(24, heartRate: 180, workouts: workout, startLevel: 10).allSatisfy { $0.value >= 0 })
    }

    // Simulated days for the balance bounds of #243: resting 55, max 180, heart rate every 5 minutes, 58 bpm asleep.
    // Hours count from `start`, the midnight that begins day 0.

    /// Ordinary waking heart rate: 65–85 bpm, with 12:00–13:00 and 17:00–18:00 at 95–110.
    private func ordinaryHeartRate(_ hour: Double, step: Int) -> Double {
        (12..<13).contains(hour) || (17..<18).contains(hour) ? [95, 100, 105, 110][step % 4] : [65, 70, 75, 80, 85][step % 5]
    }

    /// 15% deep, 60% core and 25% REM, in that order: 75, 285 and 120 minutes of an 8-hour night.
    private func stagedNight(bed: Double, wake: Double) -> [SleepPeriod] {
        let length = wake - bed
        let deepEnd = bed + length * 75 / 480, coreEnd = bed + length * 360 / 480
        return [SleepPeriod(start: hours(bed), end: hours(deepEnd), stage: .deep),
                SleepPeriod(start: hours(deepEnd), end: hours(coreEnd), stage: .core),
                SleepPeriod(start: hours(coreEnd), end: hours(wake), stage: .rem)]
    }

    private func simulate(from first: Double, to last: Double, sleep: [SleepPeriod], unstagedCharges: [Date: Double] = [:],
                          workouts: [DateInterval] = [], workoutHeartRate: Double = 150,
                          awake: (Double) -> Double? = { _ in nil }, startLevel: Double = 50) -> [Resources.Step] {
        let interval = DateInterval(start: hours(first), end: hours(last))
        let heartRate = stride(from: interval.start, to: interval.end, by: Resources.step).enumerated().map { index, date in
            let time = date.timeIntervalSince(start) / 3600
            let hour = time.truncatingRemainder(dividingBy: 24) + (time < 0 ? 24 : 0)
            let bpm = if sleep.contains(where: { $0.start <= date && date < $0.end }) { 58.0 }
                else if workouts.contains(where: { $0.contains(date) }) { workoutHeartRate }
                else { awake(time) ?? ordinaryHeartRate(hour, step: index) }
            return TimedValue(date: date, value: bpm)
        }
        return Resources.steps(interval: interval, heartRate: heartRate, sleep: sleep, unstagedCharges: unstagedCharges,
                               workouts: workouts, restingHeartRate: 55, maxHeartRate: 180, startLevel: startLevel)
    }

    private func level(_ steps: [Resources.Step], at hour: Double) throws -> Double {
        try #require(steps.first { $0.date == hours(hour) }).level
    }

    /// 23:00 the evening before `day` to 07:00.
    private func ordinaryNight(_ day: Int) -> [SleepPeriod] {
        stagedNight(bed: Double(24 * day) - 1, wake: Double(24 * day) + 7)
    }

    /// 8-hour nights from 23:00 and 16 ordinary hours awake: full by morning, 15–35 at bedtime, never empty (#243).
    @Test func ordinaryDaysBalance() throws {
        let nights = (0..<5).flatMap(ordinaryNight)
        let steps = simulate(from: -1, to: 4 * 24 + 23, sleep: nights)
        for day in 3...4 {
            #expect(try level(steps, at: Double(24 * day + 7)) >= 90)
            let bedtime = try level(steps, at: Double(24 * day + 23))
            #expect(bedtime >= 15 && bedtime <= 35, "\(bedtime)")
        }
        #expect(steps.allSatisfy { $0.level > 0 })

        // The same nights without stage detail charge the flat rate, and still balance.
        let unstaged = (0..<5).map { (day: Int) -> SleepPeriod in
            SleepPeriod(start: hours(Double(24 * day) - 1), end: hours(Double(24 * day) + 7), stage: nil)
        }
        let flat = simulate(from: -1, to: 4 * 24 + 23, sleep: unstaged)
        #expect(try level(flat, at: 4 * 24 + 7) >= 90)
        let bedtime = try level(flat, at: 4 * 24 + 23)
        #expect(bedtime >= 15 && bedtime <= 35, "\(bedtime)")
    }

    /// After ordinary days, a 5-hour night, an hour's workout at 150 bpm and a busy day empty the level by evening,
    /// but it eases toward the floor instead of sitting on it.
    @Test func hardDayOnShortSleepApproachesEmpty() throws {
        let nights: [SleepPeriod] = (0..<3).flatMap(ordinaryNight)
            + stagedNight(bed: 3 * 24 + 2, wake: 3 * 24 + 7)
        let workout = DateInterval(start: hours(3 * 24 + 8), duration: 3600)
        // Up until 02:00 at 75 bpm, then 80 bpm with 6 busy hours at 105.
        let steps = simulate(from: -1, to: 4 * 24, sleep: nights, workouts: [workout]) { time in
            let hour = time - 3 * 24
            guard hour >= -1 else { return nil }
            if hour < 2 { return 75 }
            return [11..<14, 15..<17, 19..<20].contains { $0.contains(hour) } ? 105 : 80
        }
        #expect(try level(steps, at: 3 * 24 + 18) > 0)
        #expect(try level(steps, at: 3 * 24 + 22) < 10)
        #expect(steps.allSatisfy { $0.level > 0 }, "Eases toward 0 instead of reaching it")
    }

    /// A full night takes a low evening level to 90 or more, with or without stage detail.
    @Test func fullNightRefillsFromLow() throws {
        let staged = simulate(from: 0, to: 8, sleep: stagedNight(bed: 0, wake: 8), startLevel: 20)
        #expect(try #require(staged.last).level >= 90)
        let unstaged = simulate(from: 0, to: 8, sleep: [SleepPeriod(start: start, end: hours(8), stage: nil)], startLevel: 20)
        #expect(try #require(unstaged.last).level >= 90)
    }

    /// A Garmin night, one period without stages, charges by its stage totals: as much as the same stages in
    /// order, and less when the totals hold awake time.
    @Test func unstagedNightChargesByStageTotals() throws {
        let night = SleepNight(wakeDay: start, stages: [.deep: 75 * 60, .core: 285 * 60, .rem: 120 * 60], unspecified: 0)
        let period = [SleepPeriod(start: start, end: hours(8), stage: nil)]
        let staged = try #require(simulate(from: 0, to: 8, sleep: stagedNight(bed: 0, wake: 8), startLevel: 0).last).level
        let charge = Resources.sleepCharge(night, over: 8 * 3600)
        let byTotals = try #require(simulate(from: 0, to: 8, sleep: period, unstagedCharges: [start: charge], startLevel: 0).last).level
        #expect(abs(byTotals - staged) < 0.01, "\(byTotals) vs \(staged)")

        let restless = SleepNight(wakeDay: start, stages: [.deep: 75 * 60, .core: 165 * 60, .rem: 120 * 60, .awake: 120 * 60],
                                  unspecified: 0)
        let lessCharge = Resources.sleepCharge(restless, over: 8 * 3600)
        let awake = try #require(simulate(from: 0, to: 8, sleep: period, unstagedCharges: [start: lessCharge], startLevel: 0).last)
        #expect(awake.level < byTotals - 10)
    }

    /// Within 2% of the reserve above resting is rest (#247); 75 bpm (16%) is only being awake; 100 bpm (36%) is raised.
    @Test func heartRateSharesPickTheCause() throws {
        let interval = DateInterval(start: start, end: hours(1))
        func cause(_ bpm: Double) throws -> (Resources.Cause, Double) {
            let samples = [TimedValue(date: start, value: bpm)]
            let step = try #require(Resources.steps(interval: interval, heartRate: samples, sleep: [], workouts: [],
                                                    restingHeartRate: 55, maxHeartRate: 180, startLevel: 50).first)
            return (step.cause, step.change)
        }
        let rest = try cause(57)
        #expect(rest.0 == .rest && rest.1 > 0)
        let calm = try cause(75)
        #expect(calm.0 == .awake)
        let raised = try cause(100)
        #expect(raised.0 == .raisedHeartRate && raised.1 < calm.1)
    }

    /// While the drain eases near empty, each step still reports the change actually applied.
    @Test func contributionsAddUpWhileEasing() throws {
        let workout = DateInterval(start: start, duration: 3 * 3600)
        let steps = simulate(from: 0, to: 4, sleep: [], workouts: [workout], workoutHeartRate: 170, startLevel: 25)
        let amounts = Resources.contributions(steps, from: start)
        #expect(abs(amounts.values.reduce(0, +) - (steps.last!.level - steps.first!.level)) < 0.000_1)
        #expect(steps.last!.level > 0 && steps.last!.level < 5)
    }

    @Test func maxHeartRateFromAgeFirst() {
        #expect(Resources.maxHeartRate(age: 60, highestRecorded: nil) == 166, "Tanaka: 208 − 0.7 × age, not 220 − age")
        #expect(Resources.maxHeartRate(age: nil, highestRecorded: 195) == 195)
        #expect(Resources.maxHeartRate(age: nil, highestRecorded: nil) == nil)
    }

    /// Age 40 gives 180; a higher recorded maximum raises it by at most 20 bpm (#241).
    @Test func recordedMaxHeartRateRaisesTheFormula() {
        #expect(Resources.maxHeartRate(age: 40, highestRecorded: nil) == 180)
        #expect(Resources.maxHeartRate(age: 40, highestRecorded: 170) == 180)
        #expect(Resources.maxHeartRate(age: 40, highestRecorded: 180) == 180)
        #expect(Resources.maxHeartRate(age: 40, highestRecorded: 188) == 188)
        #expect(Resources.maxHeartRate(age: 40, highestRecorded: 230) == 200)
    }

    /// The highest heart rate reached on 3 days, so one artefact day doesn't count (#241).
    @Test func highestRecordedIsReachedOnThreeDays() {
        #expect(HealthKitReader.highestReachedOnSeveralDays([150, 205, 160, 170]) == 160)
        #expect(HealthKitReader.highestReachedOnSeveralDays([205, 150, 204, 203]) == 203)
        #expect(HealthKitReader.highestReachedOnSeveralDays([170, 205]) == 205)
        #expect(HealthKitReader.highestReachedOnSeveralDays([]) == nil)
    }
}
