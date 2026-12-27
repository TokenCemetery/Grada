import Foundation
import Testing
@testable import GradaDomain

struct RatingTests {
    @Test func resourcesBands() {
        #expect([Resources.rating(80), Resources.rating(50), Resources.rating(20)] == [.good, .fair, .poor])
        #expect([Resources.rating(67), Resources.rating(66), Resources.rating(34), Resources.rating(33)] == [.good, .fair, .fair, .poor])
    }

    @Test func wristTempOnlyFlagsARise() {
        let normal = 35.2...36.0
        #expect(DayRatings.range(34.6, normal: normal, higherIsBetter: false) == .good)
        #expect(DayRatings.range(35.6, normal: normal, higherIsBetter: false) == .good)
        #expect(DayRatings.range(36.1, normal: normal, higherIsBetter: false) == .fair)
        #expect(DayRatings.range(36.4, normal: normal, higherIsBetter: false) == .poor)
    }

    @Test func activityDaysRateStepsAgainstThatDaysGoal() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let day = { calendar.date(byAdding: .day, value: $0, to: today)! }
        let goals = GoalHistory([GoalEntry(metric: .steps, value: 6_000, effectiveFrom: day(-2), reason: .edit)])
        let series = [DayValue(day: day(-4), value: 9_000), DayValue(day: day(-3), value: nil),
                      DayValue(day: day(-2), value: 6_000), DayValue(day: day(-1), value: 4_000),
                      DayValue(day: today, value: 3_000)]
        let ratings = DayRatings.rateActivity(steps: series, activeEnergy: [], goals: goals, today: today)
        #expect(ratings[day(-4)] == .good, "Before the first goal, that goal")
        let unset = DayRatings.rateActivity(steps: [DayValue(day: day(-4), value: 9_000)], activeEnergy: [], goals: GoalHistory(), today: today)
        #expect(unset[day(-4)] == .fair, "Without any goal, 10,000 steps")
        #expect(ratings[day(-3)] == nil, "No steps, no rating")
        #expect(ratings[day(-2)] == .good)
        #expect(ratings[day(-1)] == .poor)
        #expect(ratings[today] == nil, "Today isn't over")
        let reached = DayRatings.rateActivity(steps: [DayValue(day: today, value: 6_500)], activeEnergy: [], goals: goals, today: today)
        #expect(reached[today] == .good)
    }

    @Test func calendarKeepsLearningDaysFreeOfMissesAfterCalibration() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let days = calendar.dayStarts(5, endingOn: today)
        let history = GoalHistory([
            GoalEntry(metric: .steps, value: 7_500, effectiveFrom: days[0], reason: .learning),
            GoalEntry(metric: .steps, value: 5_000, effectiveFrom: days[3], reason: .calibrated),
        ])
        let values = zip(days, [0.0, 6_000, 7_500, 3_000, 4_000]).map { DayValue(day: $0, value: $1) }
        let ratings = DayRatings.rateActivity(steps: values, activeEnergy: [], goals: history, today: today)
        #expect(ratings == [days[2]: .good, days[3]: .poor])
    }

    /// A ride adds few steps, so a day takes the better of steps and active energy (#306).
    @Test func activityDaysTakeTheBetterOfStepsAndEnergy() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        func rating(_ steps: Double?, _ energy: Double?, on day: Date? = nil, stepsReason: GoalEntry.Reason = .calibrated,
                    energyReason: GoalEntry.Reason? = .calibrated) -> DayRating? {
            let day = day ?? yesterday
            var entries = [GoalEntry(metric: .steps, value: 10_000, effectiveFrom: yesterday, reason: stepsReason)]
            if let energyReason {
                entries.append(GoalEntry(metric: .activeEnergy, value: 400, effectiveFrom: yesterday, reason: energyReason))
            }
            return DayRatings.rateActivity(steps: [DayValue(day: day, value: steps)],
                                           activeEnergy: [DayValue(day: day, value: energy)],
                                           goals: GoalHistory(entries), today: today)[day]
        }
        #expect(rating(5_000, 400) == .good)
        #expect(rating(5_000, 300) == .fair)
        #expect(rating(5_000, 100) == .poor)
        #expect(rating(10_000, 100) == .good, "Low energy doesn't lower a day")
        #expect(rating(8_000, 100) == .fair)
        #expect(rating(5_000, nil) == .poor)
        #expect(rating(5_000, 400, energyReason: nil) == .poor, "No Active Energy goal")
        #expect(rating(nil, 400) == nil, "No steps, no rating")

        #expect(rating(5_000, 300, on: today) == nil, "Today isn't over")
        #expect(rating(5_000, 400, on: today) == .good)

        #expect(rating(5_000, 100, stepsReason: .learning) == nil, "A learning goal has no misses")
        #expect(rating(5_000, 300, stepsReason: .learning) == nil)
        #expect(rating(5_000, 400, stepsReason: .learning) == .good)
        #expect(rating(5_000, 300, energyReason: .learning) == .poor)
        #expect(rating(5_000, 400, energyReason: .learning) == .good)
    }

    @Test func vo2MaxZonesFollowFRIENDPercentiles() {
        let men = VO2MaxZones.bounds(age: 25, sex: .male)
        #expect(men == [40.1, 48.0, 55.2, 61.8])
        #expect(VO2MaxZones.zone(40.0, bounds: men) == .poor)
        #expect(VO2MaxZones.zone(48.0, bounds: men) == .good)
        #expect(VO2MaxZones.zone(65, bounds: men) == .superior)
        #expect(VO2MaxZones.bounds(age: 18, sex: .female) == VO2MaxZones.bounds(age: 25, sex: .female))
        #expect(VO2MaxZones.bounds(age: 85, sex: .male) == VO2MaxZones.bounds(age: 75, sex: .male))
    }

    @Test func raceTrendIgnoresSmallChanges() {
        #expect(RacePredictor.trend(from: 48, to: 48.4) == .steady)
        #expect(RacePredictor.trend(from: 48, to: 48.6) == .improving)
        #expect(RacePredictor.trend(from: 48, to: 47.4) == .declining)
    }
}

@MainActor
struct BaselineTests {
    @Test func calibratingUntilSevenDays() {
        #expect(Baseline.normalRange(history: [50, 52, 51, 49, 50, 51], minimumHalfWidth: 1) == nil)
    }

    @Test func rangeIsMeanPlusMinusTwoStandardDeviations() throws {
        let range = try #require(Baseline.normalRange(history: [48, 50, 52, 48, 50, 52, 50], minimumHalfWidth: 0))
        // Mean 50, sample SD ≈ 1.633.
        #expect(abs(range.lowerBound - 46.73) < 0.01)
        #expect(abs(range.upperBound - 53.27) < 0.01)
    }

    @Test func rangeNeverNarrowerThanMinimum() throws {
        let range = try #require(Baseline.normalRange(history: Array(repeating: 54, count: 10), minimumHalfWidth: 3))
        #expect(range == 51...57)
    }
}

struct WorkoutNamesTests {
    @Test func storedTypesGradaDoesNotNameAreGeneric() {
        #expect(WorkoutNames.type(rawType: 37) == .running)
        #expect(WorkoutNames.type(rawType: 21) == .other && WorkoutNames.type(rawType: -1) == .other)
    }
}

struct SourceMergeTests {
    private let calendar = Calendar.current
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func workout(_ id: String, offset: TimeInterval = 0, duration: TimeInterval = 3600,
                         energy: Double? = 400, heartRate: Double? = 140) -> WorkoutSummary {
        WorkoutSummary(id: id, start: start + offset, duration: duration, storedName: "Run", symbol: "figure.run",
                       energyKcal: energy, averageHeartRate: heartRate)
    }

    @Test func overlappingWorkoutsKeepTheMostDetailed() {
        let watch = workout("watch")
        let band = workout("band", offset: 120, heartRate: nil)
        #expect(SourceMerge.uniqueWorkouts([band, watch]).map(\.id) == ["watch"])
    }

    @Test func workoutsThatBarelyOverlapStaySeparate() {
        let run = workout("run")
        let walk = workout("walk", offset: 3000, duration: 1800)
        #expect(SourceMerge.uniqueWorkouts([run, walk]).map(\.id) == ["walk", "run"])
    }

    /// Such as a stretch inside a strength workout (#339).
    @Test func shortWorkoutInsideALongOneStaysSeparate() {
        let long = workout("long", duration: 7200)
        let short = workout("short", offset: 600, duration: 1200)
        #expect(SourceMerge.uniqueWorkouts([long, short]).map(\.id) == ["short", "long"])
    }

    /// Apps can label one workout differently, so another type only asks for a closer match (#339).
    @Test func aDifferentTypeNeedsACloserMatch() {
        var run = workout("run"), walk = workout("walk", offset: 60, heartRate: nil)
        (run.activityType, walk.activityType) = (37, 52)
        #expect(SourceMerge.uniqueWorkouts([run, walk]).map(\.id) == ["run"])
        var late = workout("late", offset: 1300, heartRate: nil)
        late.activityType = 52
        #expect(SourceMerge.uniqueWorkouts([run, late]).count == 2)
        late.activityType = 37
        #expect(SourceMerge.uniqueWorkouts([run, late]).map(\.id) == ["run"])
    }

    private func days(_ count: Int, before end: Date) -> [Date] {
        (1...count).reversed().map { calendar.date(byAdding: .day, value: -$0, to: end)! }
    }

    @Test func theAppWithMostDaysWinsAndOthersFillDaysItMissed() {
        let recent = days(10, before: calendar.startOfDay(for: start))
        let values = [
            "watch": recent.dropLast().map { DayValue(day: $0, value: 50) },
            "band": recent.suffix(3).map { DayValue(day: $0, value: 70) },
        ]
        let merged = SourceMerge.preferredByDay(values, days: recent.suffix(3), calendar: calendar)
        #expect(merged.map(\.value.value) == [50, 50, 70])
        #expect(merged.map(\.app) == ["watch", "watch", "band"])
    }

    @Test func coverageTiesBreakByNameForAStableOrder() {
        let day = days(1, before: calendar.startOfDay(for: start))
        let values = ["b": day.map { DayValue(day: $0, value: 1) }, "a": day.map { DayValue(day: $0, value: 2) }]
        #expect(SourceMerge.preferredByDay(values, days: day, calendar: calendar).map(\.app) == ["a"])
    }

    /// A day's app doesn't depend on which days are read with it (#339).
    @Test func preferredAppIsTheSameWhateverTheSpan() {
        let all = days(90, before: calendar.startOfDay(for: start))
        // "a" stops after 50 days, "b" starts on day 40.
        let values = ["a": all.prefix(50).map { DayValue(day: $0, value: 1) }, "b": all.dropFirst(40).map { DayValue(day: $0, value: 2) }]
        let whole = SourceMerge.preferredByDay(values, days: all, calendar: calendar).map(\.app)
        #expect(all.map { SourceMerge.preferredByDay(values, days: [$0], calendar: calendar)[0].app } == whole)
        #expect(whole[45] == "a" && whole[60] == "b")
    }

    @Test func heartRateUsesOneAppAndFillsItsGaps() {
        let day = calendar.startOfDay(for: start)
        func at(_ minutes: Double, _ value: Double) -> TimedValue { TimedValue(date: day + minutes * 60, value: value) }
        let watch = [at(0, 60), at(5, 61), at(10, 62), at(60, 63)], band = [at(5, 90), at(15, 91), at(30, 92)]
        #expect(SourceMerge.heartRate(["watch": watch, "band": band], calendar: calendar)
                == [at(0, 60), at(5, 61), at(10, 62), at(30, 92), at(60, 63)])
    }
}

struct SeparateSleepTests {
    private let calendar = Calendar.current
    private var midnight: Date { calendar.startOfDay(for: .now) }
    private func at(_ hours: Double) -> Date { midnight.addingTimeInterval(hours * 3600) }

    @Test func napStaysOutOfTheNight() {
        let night = SleepPeriod(start: at(-1), end: at(7), stage: .core)
        let nap = SleepPeriod(start: at(14), end: at(14.75), stage: .core)
        #expect(SleepNight.mainSleep([nap, night], start: \.start, end: \.end) == [night])

        let napHRV = TimedValue(date: at(14.5), value: 90)
        let vitals = OvernightVitals.make(hrv: [napHRV], heartRate: [napHRV], sleep: [night, nap], calendar: calendar)
        #expect(vitals == [OvernightVitals(wakeDay: midnight, bedtime: at(-1), wakeTime: at(7))])
    }

    @Test func eveningDozeStaysOutOfTheNight() {
        let doze = SleepPeriod(start: at(-4.5), end: at(-4), stage: nil)
        let night = SleepPeriod(start: at(-1), end: at(7), stage: nil)
        #expect(SleepNight.mainSleep([doze, night], start: \.start, end: \.end) == [night])
    }

    @Test func wakingInTheNightKeepsOneNight() {
        let periods = [SleepPeriod(start: at(-1), end: at(3), stage: .core), SleepPeriod(start: at(3), end: at(4), stage: .awake),
                       SleepPeriod(start: at(5), end: at(7), stage: .rem)]
        #expect(SleepNight.mainSleep(periods, start: \.start, end: \.end) == periods)
    }
}

struct HRVStatusTests {
    /// 20 nights of 58 and 62 ms: ln SD ≈ 0.034, so the 0.05 floor applies and the baseline is the geometric
    /// mean 59.97 × e^±0.025, about 58.49–61.48.
    private let history: [Double?] = (0..<20).map { $0.isMultiple(of: 2) ? 58 : 62 }

    private func status(window: [Double?], history: [Double?]? = nil) -> HRVStatus.Result? {
        let nights = (history ?? self.history) + window
        return HRVStatus.status(nights: nights, endingAt: nights.count - 1)
    }

    @Test func calibratingWithoutTwoWeeksOfBaseline() {
        #expect(status(window: Array(repeating: 60, count: 7), history: Array(repeating: 60, count: 13)) == nil)
    }

    @Test func calibratingWithFewerThanThreeNightsInTheWindow() {
        #expect(status(window: [60, nil, nil, nil, nil, nil, 60]) == nil)
    }

    @Test func averageInsideBaselineIsBalanced() async throws {
        let result = try #require(status(window: Array(repeating: 61, count: 7)))
        #expect(result.state == .balanced)
        #expect(abs(result.baseline.lowerBound - 58.487) < 0.01)
        #expect(abs(result.baseline.upperBound - 61.484) < 0.01)
    }

    @Test func averageAboveOrSlightlyBelowIsUnbalanced() async throws {
        #expect(try #require(status(window: Array(repeating: 66, count: 7))).state == .unbalanced)
        #expect(try #require(status(window: Array(repeating: 57.5, count: 7))).state == .unbalanced)
    }

    /// More than one SD (0.05 in ln terms) below the baseline mean: 54 ms is ln −0.105.
    @Test func averageWellBelowIsLow() async throws {
        #expect(try #require(status(window: Array(repeating: 54, count: 7))).state == .low)
        #expect(try #require(status(window: Array(repeating: 50, count: 7))).state == .low)
    }

    @Test func missingNightsAreSkipped() async throws {
        let result = try #require(status(window: [nil, 61, nil, 61, nil, 61, 61]))
        #expect(abs(result.average - 61) < 1e-9)
    }
}

@MainActor
struct RecoveryTests {
    /// ln SD ≈ 0.035, below the 0.05 floor, so HRV is off below the geometric mean × e^−0.05 ≈ 57.99 ms.
    private let hrvHistory: [Double] = [58, 62, 60, 64, 60, 58, 62, 60, 64, 62]
    /// Mean 54, SD ≈ 0.82 → 3 bpm floor, so resting HR is off above 57.
    private let rhrHistory: [Double] = [54, 55, 53, 54, 55, 53, 54, 54, 55, 53]
    /// Mean 14.5, SD ≈ 0.2 → 1 breath floor, so breathing is off above 15.5.
    private let breathingHistory: [Double] = [14.2, 14.6, 14.4, 14.8, 14.5, 14.3, 14.7, 14.5]

    private func input(hrv: Double? = 61, rhr: Double? = 54, asleep: TimeInterval? = 8 * 3600,
                       breathing: Double? = nil) -> Recovery.Input {
        Recovery.Input(hrv: hrv, hrvHistory: hrv == nil ? [] : hrvHistory, restingHeartRate: rhr,
                       restingHeartRateHistory: rhr == nil ? [] : rhrHistory, asleep: asleep,
                       respiratoryRate: breathing, respiratoryRateHistory: breathing == nil ? [] : breathingHistory)
    }

    @Test func calibratingWithoutEnoughHistory() {
        let input = Recovery.Input(hrv: 60, hrvHistory: [60, 61], restingHeartRate: 54, restingHeartRateHistory: [54], asleep: 8 * 3600)
        #expect(Recovery.status(input) == nil)
    }

    @Test func nothingOffIsGood() async throws {
        let result = try #require(Recovery.status(input(breathing: 14.6)))
        #expect(result == Recovery.Result(rating: .good, measured: 4, off: []))
    }

    /// One night's HRV and resting HR flag a full SD from the baseline, and only in the direction of fatigue.
    @Test func hrvAndRestingHeartRateFlagAtOneSD() async throws {
        #expect(try #require(Recovery.status(input(hrv: 58.1))).rating == .good)
        #expect(try #require(Recovery.status(input(hrv: 59.3))).rating == .good, "Past 0.5 SD but within 1 SD")
        #expect(try #require(Recovery.status(input(hrv: 57.9))).off == [.hrv])
        #expect(try #require(Recovery.status(input(hrv: 80))).rating == .good, "High HRV isn't a fatigue sign")
        #expect(try #require(Recovery.status(input(rhr: 56.9))).rating == .good)
        #expect(try #require(Recovery.status(input(rhr: 57.1))).off == [.restingHeartRate])
        #expect(try #require(Recovery.status(input(rhr: 48))).rating == .good, "Low resting HR isn't a fatigue sign")
    }

    /// The 3 bpm floor, the Resting Heart Rate card's minimum distance: a very steady baseline doesn't flag
    /// a couple of beats.
    @Test func restingHeartRateNeedsThreeBeatsAboveASteadyBaseline() async throws {
        func status(_ rhr: Double) -> Recovery.Result? {
            Recovery.status(Recovery.Input(hrv: nil, hrvHistory: [], restingHeartRate: rhr,
                                           restingHeartRateHistory: Array(repeating: 54, count: 10), asleep: nil))
        }
        #expect(try #require(status(56)).rating == .good)
        #expect(try #require(status(58)).off == [.restingHeartRate])
    }

    /// AASM/SRS: at least 7 hours.
    @Test func sleepUnderSevenHoursIsOff() async throws {
        #expect(try #require(Recovery.status(input(asleep: 7 * 3600))).rating == .good)
        let short = try #require(Recovery.status(input(asleep: 7 * 3600 - 60)))
        #expect(short.rating == .fair)
        #expect(short.off == [.sleep])
    }

    @Test func onlyRaisedBreathingIsOff() async throws {
        #expect(try #require(Recovery.status(input(breathing: 15.4))).rating == .good)
        #expect(try #require(Recovery.status(input(breathing: 12))).rating == .good)
        #expect(try #require(Recovery.status(input(breathing: 15.6))).off == [.breathing])
    }

    @Test func twoOrMoreOffIsPoorAndCounted() async throws {
        let result = try #require(Recovery.status(input(hrv: 50, rhr: 58, asleep: 5 * 3600, breathing: 17)))
        #expect(result == Recovery.Result(rating: .poor, measured: 4, off: [.hrv, .restingHeartRate, .sleep, .breathing]))
        #expect(try #require(Recovery.status(input(hrv: 50, asleep: 6 * 3600))).rating == .poor)
    }

    @Test func missingHRVUsesRestingHeartRateAlone() async throws {
        let result = try #require(Recovery.status(input(hrv: nil, asleep: nil)))
        #expect(result == Recovery.Result(rating: .good, measured: 1, off: []))
    }
}

@MainActor
struct OvernightVitalsTests {
    @Test func usesOnlyReadingsTakenWhileAsleep() async throws {
        let calendar = Calendar.current
        let wakeDay = calendar.startOfDay(for: .now)
        func at(_ hours: Double) -> Date { wakeDay.addingTimeInterval(hours * 3600) }
        let sleep = [
            SleepPeriod(start: at(-1), end: at(3), stage: .core),
            SleepPeriod(start: at(3), end: at(3.5), stage: .awake),
            SleepPeriod(start: at(3.5), end: at(7), stage: .deep),
        ]
        let hrv = [TimedValue(date: at(-3), value: 20), TimedValue(date: at(2), value: 60),
                   TimedValue(date: at(5), value: 70), TimedValue(date: at(12), value: 30)]
        let heartRate = [TimedValue(date: at(1), value: 52), TimedValue(date: at(3.2), value: 45),
                         TimedValue(date: at(5), value: 49), TimedValue(date: at(10), value: 40)]
        let nights = OvernightVitals.make(hrv: hrv, heartRate: heartRate, sleep: sleep, calendar: calendar)
        #expect(nights == [OvernightVitals(wakeDay: wakeDay, hrv: 65, heartRate: 49, bedtime: at(-1), wakeTime: at(7))])
    }

    @Test func eveningSleepCountsTowardNextMorning() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        #expect(SleepNight.wakeDay(forEnd: today.addingTimeInterval(23.5 * 3600), calendar: calendar) == tomorrow)
        #expect(SleepNight.wakeDay(forEnd: today.addingTimeInterval(7 * 3600), calendar: calendar) == today)
        #expect(SleepNight.wakeDay(forEnd: today.addingTimeInterval(14 * 3600), calendar: calendar) == today)
    }

    /// 60 nights, 23:00–07:00. App "a" has HRV and heart rate on 4 of them; app "b" has heart rate on every night.
    private struct TwoApps {
        let calendar = Calendar.current
        let days: [Date]
        let sleep: [SleepPeriod]
        let hrv: [String: [TimedValue]]
        let heartRate: [String: [TimedValue]]
        let all: [TimedValue]

        init() {
            let days = Calendar.current.dayStarts(60, endingOn: .now)
            self.days = days
            sleep = days.map { SleepPeriod(start: $0.addingTimeInterval(-3600), end: $0.addingTimeInterval(7 * 3600), stage: .core) }
            let hrvNights = [10, 30, 50, 58].map { days[$0] }
            hrv = ["a": hrvNights.map { TimedValue(date: $0.addingTimeInterval(2 * 3600), value: 40) }]
            let fromB = days.map { TimedValue(date: $0.addingTimeInterval(3 * 3600), value: 50) }
            let fromA = hrvNights.map { TimedValue(date: $0.addingTimeInterval(4 * 3600), value: 55) }
            heartRate = ["a": fromA, "b": fromB]
            all = (fromA + fromB).sorted { $0.date < $1.date }
        }

        /// Nights from `first` to `last` read at once, keeping only that span as a source's read does.
        func read(_ first: Int, _ last: Int) -> [Date: OvernightVitals] {
            let start = days[first], end = calendar.dayStart(byAdding: 1, to: days[last])
            let window = DateInterval(start: start.addingTimeInterval(-12 * 3600), end: end)
            let coverageStart = min(window.start, calendar.dayStart(byAdding: -SourceMerge.coverageDays, to: start))
            func inWindow(_ values: [TimedValue], from: Date) -> [TimedValue] { values.filter { $0.date >= from && $0.date < window.end } }
            let nights = OvernightVitals.make(hrv: hrv.mapValues { inWindow($0, from: coverageStart) },
                                              heartRate: heartRate.mapValues { inWindow($0, from: window.start) },
                                              allHeartRate: inWindow(all, from: window.start),
                                              sleep: sleep.filter { $0.end > window.start && $0.start < window.end }, calendar: calendar).nights
            return Dictionary(uniqueKeysWithValues: nights.filter { $0.wakeDay >= start && $0.wakeDay < end }.map { ($0.wakeDay, $0) })
        }
    }

    /// An app with HRV on a few nights used to take every night's heart rate with it, leaving the rest without (#261).
    @Test func nightsWithoutTheHRVAppsHeartRateUseEveryApps() {
        let apps = TwoApps()
        let nights = apps.read(0, 59)
        #expect(nights.count == 60)
        #expect(nights.values.allSatisfy { $0.heartRate != nil })
        #expect(nights[apps.days[30]]?.heartRate == 55, "The HRV app's own heart rate on its nights")
        #expect(nights[apps.days[30]]?.hrv == 40)
        #expect(nights[apps.days[31]]?.heartRate == 50)
    }

    /// The history import reads a year at a time and a refresh 3 days; both must store the same night (#261).
    @Test func aNightIsTheSameWhateverTheSpanReadWithIt() {
        let apps = TwoApps()
        let whole = apps.read(0, 59)
        var single: [Date: OvernightVitals] = [:]
        for index in 0..<60 { single.merge(apps.read(index, index)) { first, _ in first } }
        var chunked: [Date: OvernightVitals] = [:]
        for start in stride(from: 0, to: 60, by: 7) { chunked.merge(apps.read(start, min(start + 6, 59))) { first, _ in first } }
        #expect(single == whole)
        #expect(chunked == whole)
    }

    @Test func nightsNameTheHRVAppOnlyForItsOwnValues() {
        let apps = TwoApps()
        let start = apps.days[0], end = apps.calendar.dayStart(byAdding: 1, to: apps.days[59])
        let sources = OvernightVitals.make(hrv: apps.hrv, heartRate: apps.heartRate, allHeartRate: apps.all,
                                           sleep: apps.sleep, calendar: apps.calendar).sources
            .filter { $0.key >= start && $0.key < end }
        #expect(Set(sources.keys) == Set([10, 30, 50, 58].map { apps.days[$0] }))
        #expect(Set(sources.values) == ["a"])
    }
}

@MainActor
struct DayRatingTests {
    @Test func goalMetricsUseSeventyPercentForYellow() {
        #expect(DayRatings.goal(10_000, goal: 10_000) == .good)
        #expect(DayRatings.goal(7_000, goal: 10_000) == .fair)
        #expect(DayRatings.goal(6_999, goal: 10_000) == .poor)
    }

    /// Normal 48–72 (half-width 12): slightly below means less than 6 under the range.
    @Test func higherIsBetterOnlyPenalizesLowValues() {
        #expect(DayRatings.range(90, normal: 48...72, higherIsBetter: true) == .good)
        #expect(DayRatings.range(44, normal: 48...72, higherIsBetter: true) == .fair)
        #expect(DayRatings.range(41, normal: 48...72, higherIsBetter: true) == .poor)
    }

    @Test func lowerIsBetterOnlyPenalizesHighValues() {
        #expect(DayRatings.range(40, normal: 49...55, higherIsBetter: false) == .good)
        #expect(DayRatings.range(56, normal: 49...55, higherIsBetter: false) == .fair)
        #expect(DayRatings.range(57, normal: 49...55, higherIsBetter: false) == .poor)
    }

    @Test func healthStatusCountsVitalsOutOfRange() {
        #expect(DayRatings.healthStatus(outOfRange: 0) == .good)
        #expect(DayRatings.healthStatus(outOfRange: 1) == .fair)
        #expect(DayRatings.healthStatus(outOfRange: 2) == .poor)
    }

    @Test func vitalTilesRateBothDirections() {
        let normal = 49.0...55.0  // slightly off means less than 1.5 outside
        #expect(DayRatings.vital(52, normal: normal) == .good)
        #expect(DayRatings.vital(48, normal: normal) == .fair)
        #expect(DayRatings.vital(56, normal: normal) == .fair)
        #expect(DayRatings.vital(47, normal: normal) == .poor)
        #expect(DayRatings.vital(57, normal: normal) == .poor)
    }

    @Test func daysStayUnratedWhileCalibrating() {
        let start = Calendar.current.startOfDay(for: .now)
        let series = (0..<10).map { DayValue(day: start.addingTimeInterval(Double($0) * 86_400), value: 54) }
        let ratings = DayRatings.rateVital(series, metric: .restingHeartRate, higherIsBetter: false, baselineDays: 30)
        #expect(ratings[series[6].day] == nil)
        #expect(ratings[series[7].day] == .good)
        #expect(ratings.count == 3)
    }
}

struct GoalTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Monday.
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 2))! }

    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: monday)! }

    private func history(_ entries: [GoalEntry]) -> GoalHistory { GoalHistory(entries, calendar: calendar) }

    /// The 7 days before `weekEnding` with these values; nil leaves a day out.
    private func week(ending weekEnding: Int, _ values: [Double?]) -> [Date: Double] {
        var result: [Date: Double] = [:]
        for (index, value) in values.enumerated() { result[day(weekEnding - 7 + index)] = value }
        return result
    }

    private func steps(_ value: Double, from offset: Int, _ reason: GoalEntry.Reason = .preset) -> GoalEntry {
        GoalEntry(metric: .steps, value: value, effectiveFrom: day(offset), reason: reason)
    }

    @Test func pastDaysUseTheGoalInEffectThen() {
        let goals = history([steps(8_000, from: 0), steps(8_500, from: 7, .automatic)])
        #expect(goals.value(.steps, on: day(-1)) == 8_000, "Before the first goal, that goal")
        #expect(goals.value(.steps, on: day(3)) == 8_000)
        #expect(goals.value(.steps, on: day(7)) == 8_500)
    }

    @Test func firstAdjustmentIsTheFirstMondayAtLeastAWeekLater() {
        #expect(Goals.adjustmentDate(after: day(0), calendar: calendar) == day(7))
        #expect(Goals.adjustmentDate(after: day(2), calendar: calendar) == day(14))
    }

    @Test func editedSleepHoldsUntilTheNextAdjustmentThenFollowsSleepNeed() {
        let goals = history([GoalEntry(metric: .sleep, value: 8.5 * 3600, effectiveFrom: day(2), reason: .edit)])
        #expect(goals.value(.sleep, on: day(13)) == 8.5 * 3600)
        #expect(goals.value(.sleep, on: day(14)) == nil)
    }

    @Test func dailyGoalRisesAfterTwoStrongWeeksAndFallsAfterTwoOrFewerHits() {
        let entry = steps(8_000, from: 0)
        let strong: [Double?] = [9_000, 9_000, 9_000, 9_000, 9_000, nil, nil]
        let first = Goals.review(entry, daily: week(ending: 7, strong), today: day(7), calendar: calendar, increaseVeto: false)
        #expect(first.changes.isEmpty)
        #expect(first.latestReview == GoalReview(boundary: day(7), strongWeeks: 1))

        let daily = week(ending: 7, strong).merging(week(ending: 14, strong)) { first, _ in first }
        let up = Goals.review(entry, daily: daily, today: day(14), calendar: calendar, increaseVeto: false)
        #expect(up.changes == [steps(8_250, from: 14, .automatic)])
        #expect(up.latestReview == nil)
        let held = Goals.review(entry, daily: daily, today: day(14), calendar: calendar, increaseVeto: true)
        #expect(held.changes.isEmpty)

        let difficult = week(ending: 7, [9_000, 9_000, 1_000, 1_000, 1_000, 1_000, 1_000])
        let down = Goals.review(entry, daily: difficult, today: day(7), calendar: calendar, increaseVeto: true)
        #expect(down.changes.map(\.value) == [7_500])
    }

    @Test func dailyGoalNeedsFullCoverageToLowerAndASparseWeekBreaksTheStreak() {
        let entry = steps(8_000, from: 0)
        let strong = Array<Double?>(repeating: 9_000, count: 7)
        let sparse: [Double?] = [50_000, 1_000, 1_000, 1_000, 1_000, 1_000, nil]
        let daily = week(ending: 7, strong)
            .merging(week(ending: 14, sparse)) { first, _ in first }
            .merging(week(ending: 21, strong)) { first, _ in first }
        let result = Goals.review(entry, daily: daily, today: day(21), calendar: calendar, increaseVeto: false)
        #expect(result.changes.isEmpty)
        #expect(result.latestReview == GoalReview(boundary: day(21), strongWeeks: 1))
    }

    @Test func editedGoalHoldsAWeekThenAdjustsFromTheUsersValue() {
        let entry = steps(10_000, from: 9, .edit)
        let daily = week(ending: 14, Array(repeating: 1_000, count: 7)).merging(week(ending: 21, Array(repeating: 1_000, count: 7))) { a, _ in a }
        #expect(Goals.review(entry, daily: daily, today: day(14), calendar: calendar, increaseVeto: false).latestReview == nil)
        #expect(Goals.review(entry, daily: daily, today: day(21), calendar: calendar, increaseVeto: false)
            .changes.map(\.value) == [9_500])
    }

    @Test func weeklyGoalUsesTheWeekTotal() {
        let entry = GoalEntry(metric: .intensityMinutes, value: 200, effectiveFrom: day(0), reason: .preset)
        let values: [Double?] = [50, 50, 50, 50, 0, 0, 0]
        let full = week(ending: 7, values).merging(week(ending: 14, values)) { first, _ in first }
        let met = Goals.review(entry, daily: full, today: day(14), calendar: calendar, increaseVeto: false)
        #expect(met.changes.map(\.value) == [210])
        let sparse = week(ending: 7, [50, 50, 50, 50, nil, nil, nil])
        #expect(Goals.review(entry, daily: sparse, today: day(7), calendar: calendar, increaseVeto: false)
            .latestReview?.strongWeeks == 0)
    }

    /// A week with too few measured days doesn't lower a weekly goal; it could be missing data (#157).
    @Test func weeklyGoalIsNotLoweredFromAFewDays() {
        let entry = GoalEntry(metric: .intensityMinutes, value: 200, effectiveFrom: day(0), reason: .preset)
        let daily = week(ending: 7, [20, nil, nil, nil, nil, nil, nil])
        #expect(Goals.review(entry, daily: daily, today: day(7), calendar: calendar, increaseVeto: false).changes.isEmpty)
    }

    @Test func weeklyGoalHoldsAtSeventyPercentThenEasesEachDifficultWeek() {
        let entry = GoalEntry(metric: .intensityMinutes, value: 200, effectiveFrom: day(0), reason: .edit)
        let difficult: [Double?] = [100, 0, 0, 0, 0, 0, 0]
        let daily = week(ending: 7, [140, 0, 0, 0, 0, 0, 0])
            .merging(week(ending: 14, difficult)) { first, _ in first }
            .merging(week(ending: 21, difficult)) { first, _ in first }
        let result = Goals.review(entry, daily: daily, today: day(21), calendar: calendar, increaseVeto: false)
        #expect(result.changes.map(\.effectiveFrom) == [day(14), day(21)])
        #expect(result.changes.map(\.value) == [190, 180])
    }

    @Test func personalIntensityGoalCanDropBelowGuidance() {
        let entry = GoalEntry(metric: .intensityMinutes, value: 60, effectiveFrom: day(0), reason: .preset)
        let daily = week(ending: 7, [0, 0, 0, 0, 0, 0, 0])
        #expect(Goals.review(entry, daily: daily, today: day(7), calendar: calendar, increaseVeto: false)
            .changes.map(\.value) == [55])
        #expect(GoalMetric.intensityMinutes.optionalGuidance == 150)
        #expect(GoalMetric.intensityMinutes.rounded(60) == 60)
    }

    @Test func workoutGoalHoldsWhenAnIncrementWouldBeTooLarge() {
        let entry = GoalEntry(metric: .workouts, value: 2, effectiveFrom: day(0), reason: .preset)
        let strong: [Double?] = [1, 1, 1, 0, 0, 0, 0]
        let daily = week(ending: 7, strong).merging(week(ending: 14, strong)) { first, _ in first }
        let result = Goals.review(entry, daily: daily, today: day(14), calendar: calendar, increaseVeto: false)
        #expect(result.changes.isEmpty)
        #expect(result.latestReview?.strongWeeks == 2)
    }

    @Test func missedMondaysAreCaughtUpButOnlyTheLastFour() {
        var daily: [Date: Double] = [:]
        for offset in 0..<70 { daily[day(offset)] = 0 }
        let result = Goals.review(steps(8_000, from: 0), daily: daily, today: day(70), calendar: calendar, increaseVeto: false)
        #expect(result.changes.map(\.effectiveFrom) == [42, 49, 56, 63, 70].map(day))
    }
}

/// Sleep samples as apps write them, made into sleeps (#339).
struct SleepTimelineTests {
    private let calendar = Calendar.current
    private let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_750_000_000))
    private func period(_ start: Double, _ end: Double, _ stage: SleepStage?) -> SleepPeriod {
        SleepPeriod(start: midnight + start * 3600, end: midnight + end * 3600, stage: stage)
    }

    @Test func overlapInsideOneAppCountsOnce() throws {
        // Written twice with shifted times, over a whole-night sample without stages.
        let periods = [period(-1, 7, nil), period(-1, 3, .core), period(2, 4, .deep), period(2, 4, .deep), period(4, 7, .core)]
        let sleep = try #require(SleepTimeline.recordings(["app": periods], calendar: calendar).first?.recording)
        #expect(sleep.periods == [period(-1, 2, .core), period(2, 4, .deep), period(4, 7, .core)])
        #expect(sleep.night.asleep == 8 * 3600)
    }

    @Test func eachSleepComesFromOneAppAndNapsStaySeparate() {
        let watch = [period(-1, 3, .core), period(3, 7, .deep)]
        let phone = [period(-2, 8, nil), period(13, 14, nil)]
        let sleeps = SleepTimeline.recordings(["watch": watch, "phone": phone], calendar: calendar)
        #expect(sleeps.map(\.app) == ["watch", "phone"], "Stages win the night; only the phone has the nap")
        #expect(SleepTimeline.night(sleeps.map(\.recording))?.periods == watch)
    }
}
