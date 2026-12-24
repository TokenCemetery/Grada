import Foundation
import Testing
@testable import GradaDomain
@testable import GradaPresentation

@MainActor
struct SnapshotBuilderTests {
    @Test func durationFormatting() {
        #expect(DurationText.hoursMinutes(7 * 3600 + 42 * 60) == "7h 42m")
        #expect(DurationText.hoursMinutes(45 * 60) == "45m")
        #expect(SnapshotBuilder.signedMinutes(18 * 60) == "+18m")
        #expect(SnapshotBuilder.signedMinutes(-75 * 60) == "−1h 15m")
    }

    @Test func everyCardBuildsFromSampleData() async throws {
        let builder = SnapshotBuilder(source: SampleDataSource())
        for kind in CardKind.allCases {
            let snapshot = try await builder.snapshot(for: kind)
            #expect(snapshot.value != nil, "\(kind) has no value")
        }
    }

    @Test func hrvStatusShowsAStatusWithEnoughHistory() async throws {
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .hrvStatus)
        #expect(snapshot.value != "Calibrating")
        let comparison = try #require(snapshot.comparison)
        #expect(["Balanced", "Unbalanced", "Low"].contains { comparison.hasPrefix($0) }, "\(comparison)")
    }
}

/// Sample data as it looks just after midnight: nothing recorded yet for the night ending today.
private struct BeforeWakeUpSource: HealthDataSource {
    let base = SampleDataSource()
    let today = Calendar.current.startOfDay(for: .now)

    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        try await base.daily(metric, days: days).map { $0.day == today ? DayValue(day: $0.day, value: nil) : $0 }
    }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] {
        try await base.overnight(days: days).map { $0.wakeDay == today ? OvernightVitals(wakeDay: today) : $0 }
    }
    func sleepNights(days: Int) async throws -> [SleepNight] {
        try await base.sleepNights(days: days).filter { $0.wakeDay != today }
    }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { try await base.highestHeartRate(days: days) }
}

@MainActor
struct AfterMidnightTests {
    private let builder = SnapshotBuilder(source: BeforeWakeUpSource())

    @Test func sleepShowsYesterdaysNight() async throws {
        for kind in [CardKind.sleepDuration, .sleepStages] {
            let snapshot = try await builder.snapshot(for: kind)
            #expect(snapshot.period == "Yesterday")
            #expect(snapshot.value != nil)
        }
    }

    @Test func workoutsCalendarKeepsEverySportOfADay() async throws {
        let snapshot = try await builder.snapshot(for: .last30Days)
        guard case .days(let days) = snapshot.detail else { Issue.record("\(snapshot.detail)"); return }
        let twoSports = try #require(days.first { $0.sports.count == 2 }, "Sample strength days add an evening walk")
        #expect(twoSports.sports.map(\.name) == ["Strength", "Walk"], "Longest first")
        #expect(twoSports.minutes == 80)
    }

    @Test func healthStatusShowsYesterdaysVitals() async throws {
        let snapshot = try await builder.snapshot(for: .healthStatus)
        #expect(snapshot.period == "Yesterday")
        #expect(snapshot.value != nil)
        guard case .vitals(let vitals) = snapshot.detail else { Issue.record("\(snapshot.detail)"); return }
        for vital in vitals {
            let measured = vital.state == .inRange || vital.state == .outOfRange
            #expect((vital.rating != nil) == measured, "\(vital.name): only measured vitals are colored")
            #expect((vital.rating == .good) == (vital.state == .inRange), "\(vital.name): green means in range")
        }
    }

    /// Each vital's tile opens a card the user can add, not a retired one or Health Status itself (#256).
    @Test func healthStatusTilesOpenTheirVitalsCards() async throws {
        let snapshot = try await builder.snapshot(for: .healthStatus)
        guard case .vitals(let vitals) = snapshot.detail else { Issue.record("\(snapshot.detail)"); return }
        #expect(vitals.map(\.card) == [.hrvStatus, .heartRate, .respiratoryRate, .oxygenSaturation, .wristTemperature])
        #expect(vitals.allSatisfy { CardKind.gallery.contains($0.card) })
    }

    @Test func todaysNightWinsOnceRecorded() async throws {
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .sleepStages)
        #expect(snapshot.period == "Last night")
    }
}

/// Sample data with 30 exercise minutes only every `every` days (third by default), counted by date. The other days
/// have steps but no resting heart rate or stand hours, as if the watch was worn only on exercise days (#173); with
/// `wornEveryDay` they keep both, as if Apple Health logged no exercise on worn rest days (#235).
struct SparseExerciseSource: HealthDataSource {
    let base = SampleDataSource()
    var wornEveryDay = false
    var every = 3
    private func onExerciseDays(_ series: [DayValue], value: (DayValue) -> Double?) -> [DayValue] {
        series.map { day in
            let ordinal = Calendar.current.ordinality(of: .day, in: .era, for: day.day) ?? 0
            return DayValue(day: day.day, value: ordinal.isMultiple(of: every) ? value(day) : nil)
        }
    }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        let series = try await base.daily(metric, days: days)
        switch metric {
        case .exerciseMinutes: return onExerciseDays(series) { _ in 30 }
        case .restingHeartRate where !wornEveryDay: return onExerciseDays(series, value: \.value)
        default: return series
        }
    }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func standHours(days: Int) async throws -> [DayValue] {
        let series = try await base.standHours(days: days)
        return wornEveryDay ? series : onExerciseDays(series, value: \.value)
    }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { try await base.highestHeartRate(days: days) }
}

/// Sample data with steady steps (8,000) and exercise (30 minutes) each day, except 100 steps and 1 minute on the
/// last day asked for, like a morning.
private struct MorningSource: HealthDataSource {
    let base = SampleDataSource()
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        let series = try await base.daily(metric, days: days)
        let (steady, last): (Double, Double)
        switch metric {
        case .steps: (steady, last) = (8_000, 100)
        case .exerciseMinutes: (steady, last) = (30, 1)
        default: return series
        }
        return series.enumerated().map { DayValue(day: $0.element.day, value: $0.offset == days - 1 ? last : steady) }
    }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { try await base.highestHeartRate(days: days) }
}

@MainActor
struct SleepNeedTests {
    /// AASM/SRS (Watson et al. 2015): adults need at least 7 hours.
    @Test func needIsTheSevenHourGuideline() {
        #expect(SleepNeed.baseline == 7 * 3600)
        #expect(Recovery.minimumSleep == SleepNeed.baseline)
    }

    @Test func shortfallCountsOnlyNightsBelowTheirNeed() {
        let shortfalls = SleepNeed.shortfalls(asleep: [6 * 3600, nil, 7 * 3600, 9 * 3600, 7.5 * 3600],
                                              need: [7 * 3600, 7 * 3600, 7 * 3600, 7 * 3600, 8 * 3600])
        #expect(shortfalls.map { $0 / 3600 } == [1, 0, 0, 0, 0.5])
    }

    /// Van Dongen et al. 2003: deficits build over 14 nights. Long nights don't pay it back early.
    @Test func debtSumsTheLastFourteenNights() {
        let shortfalls: [TimeInterval] = [3600] + Array(repeating: 0, count: 13) + [1800, 0]
        let debt = SleepNeed.debt(shortfalls: shortfalls)
        #expect(debt[0] == 3600)
        #expect(debt[13] == 3600, "Still inside the 14-night window")
        #expect(debt[14] == 1800, "The first night has dropped out")
        #expect(debt[15] == 1800)
    }

    @Test func cardShowsNeedDebtAndAWeekOfShortfalls() async throws {
        let builder = SnapshotBuilder(source: SampleDataSource())
        let snapshot = try await builder.snapshot(for: .sleepNeed)
        let need = try await builder.scores.personalSleepNeed()
        #expect(SleepNeed.range(age: nil).contains(need) && need > SleepNeed.baseline, "Learned from the sample's weekend nights")
        #expect(snapshot.value == DurationText.hoursMinutes(need))
        guard case .bars(let shortfalls, _, _) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
        #expect(shortfalls.count == 7)
    }
}

@MainActor
struct SleepConsistencyTests {
    /// Noon; nights are placed in hours after it, so 11 is 23:00 and 19 is 07:00 the next morning.
    private let noon = Date(timeIntervalSince1970: 1_700_000_000)

    private func night(_ day: Int, from start: Double, to end: Double, stage: SleepStage? = .core) -> SleepPeriod {
        SleepPeriod(start: noon.addingTimeInterval((Double(day) * 24 + start) * 3600),
                    end: noon.addingTimeInterval((Double(day) * 24 + end) * 3600), stage: stage)
    }

    @Test func identicalDaysScore100() async throws {
        let sleep = (0..<7).map { night($0, from: 11, to: 19) }
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: noon)) == 100)
    }

    /// Phillips et al. 2017: 200 × P − 100. Alternating 23:00–07:00 and 01:00–09:00 nights differ in 4 of every
    /// 24 hours, so P = 20/24 and the index is 200 × 20/24 − 100 ≈ 66.7.
    @Test func twoHourShiftEveryOtherNightMatchesTheFormula() async throws {
        let sleep = (0..<7).map { $0.isMultiple(of: 2) ? night($0, from: 11, to: 19) : night($0, from: 13, to: 21) }
        let index = try #require(SleepConsistency.index(sleep: sleep, start: noon))
        #expect(abs(index - (200 * 20 / 24 - 100)) < 0.01)
    }

    /// Random states agree half the time: 200 × 0.5 − 100 = 0. Sleeping exactly the opposite half of each
    /// consecutive day gives −100.
    @Test func oppositeDaysScoreMinus100() async throws {
        let sleep = (0..<7).map { $0.isMultiple(of: 2) ? night($0, from: 0, to: 12) : night($0, from: 12, to: 24) }
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: noon)) == -100)
    }

    @Test func daysWithoutARecordAreLeftOutAndTooFewGiveNothing() async throws {
        let missingOne = (0..<7).filter { $0 != 3 }.map { night($0, from: 11, to: 19) }
        #expect(try #require(SleepConsistency.index(sleep: missingOne, start: noon)) == 100, "Pairs with day 3 are skipped")
        let fourDays = (0..<4).map { night($0, from: 11, to: 19) }
        #expect(SleepConsistency.index(sleep: fourDays, start: noon) == nil)
    }

    @Test func awakeInBedCountsAsAwake() async throws {
        var sleep = (0..<7).map { night($0, from: 11, to: 19) }
        sleep.append(night(3, from: 14, to: 16, stage: .awake))
        // Day 3 is still asleep 01:00–03:00 in its core period, so the awake entry changes nothing.
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: noon)) == 100)
    }

    /// UK Biobank (Windred et al. 2024): median 81.0, lower quartile 73.8.
    @Test func ratedAgainstUKBiobankAdults() {
        #expect(SleepConsistency.rating(81) == .good)
        #expect(SleepConsistency.rating(80.9) == .fair)
        #expect(SleepConsistency.rating(73.8) == .fair)
        #expect(SleepConsistency.rating(73.7) == .poor)
    }

    @Test func cardShowsTheIndexAndAWeek() async throws {
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .sleepConsistency)
        #expect(snapshot.value != nil && snapshot.value != "Calibrating")
        #expect(snapshot.rating != nil)
        guard case .bars(let days, 100, _) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
        #expect(days.count == 7)
    }
}

@MainActor
struct HealthAgeTests {
    /// Exercise per week comes from the days with data, not all 30: 30 minutes on each worn day is 210 a week (#173).
    @Test func exerciseCountsOnlyDaysWithData() async throws {
        let inputs = try await SnapshotBuilder(source: SparseExerciseSource()).healthAgeInputs(age: 40, count: 1)
        #expect(inputs.last?.input.exerciseMinutesPerWeek == 210)
    }

    /// Apple Health has no exercise samples on a worn day without exercise; it counts as 0, so 30 minutes every
    /// third day is 70 a week, not 210 (#235).
    @Test func wornDaysWithoutExerciseCountAsZero() async throws {
        let inputs = try await SnapshotBuilder(source: SparseExerciseSource(wornEveryDay: true)).healthAgeInputs(age: 40, count: 1)
        #expect(inputs.last?.input.exerciseMinutesPerWeek == 70)
    }

    /// A resting heart rate or a stand hour shows the watch was worn; steps don't, and 0 stand hours (Apple Health
    /// fills them for unworn days) don't either (#173, #235).
    @Test func exerciseDaysFillOnlyWornDays() {
        let days = (0..<5).map { Date(timeIntervalSince1970: Double($0) * 86_400) }
        let exercise = [DayValue(day: days[0], value: 25)] + days.dropFirst().map { DayValue(day: $0, value: nil) }
        let resting = days.map { DayValue(day: $0, value: $0 == days[1] ? 55 : nil) }
        let stand = days.map { DayValue(day: $0, value: $0 == days[2] ? 3 : $0 == days[3] ? 0 : nil) }
        let filled = HealthAge.exerciseDays(exercise, restingHeartRate: resting, standHours: stand)
        #expect(filled == [
            DayValue(day: days[0], value: 25), DayValue(day: days[1], value: 0), DayValue(day: days[2], value: 0),
            DayValue(day: days[3], value: nil), DayValue(day: days[4], value: nil),
        ])
    }

    /// While today is under way, its near-empty steps and exercise are left out and the window ends yesterday;
    /// a finished past day still counts its own totals (#240).
    @Test func todaysUnfinishedTotalsAreLeftOut() async throws {
        let morning = try await SnapshotBuilder(source: MorningSource()).healthAgeInputs(age: 40, count: 1)
        #expect(morning.last?.input.dailySteps == 8_000)
        #expect(morning.last?.input.exerciseMinutesPerWeek == 210)

        var past = SnapshotBuilder(source: MorningSource())
        past.now = Calendar.current.date(byAdding: .day, value: -3, to: .now)!
        let finished = try await past.healthAgeInputs(age: 40, count: 1)
        let steps: Double = 29 * 8_000 + 100, minutes: Double = 29 * 30 + 1
        #expect(finished.last?.input.dailySteps == steps / 30)
        #expect(finished.last?.input.exerciseMinutesPerWeek == minutes / 30 * 7)
    }

    @Test func fitHabitsLowerHealthAge() async throws {
        let fit = HealthAge.Input(age: 40, sex: .male, sleepHours: 7.5, dailySteps: 11_000, restingHeartRate: 50,
                                  vo2Max: 50, exerciseMinutesPerWeek: 250)
        let unfit = HealthAge.Input(age: 40, sex: .male, sleepHours: 5.5, dailySteps: 3_000, restingHeartRate: 75,
                                    vo2Max: 30, exerciseMinutesPerWeek: 20)
        #expect(try #require(HealthAge.age(fit)) < 35)
        #expect(try #require(HealthAge.age(unfit)) > 50)
    }

    /// A typical adult who meets the guidelines is their own age.
    @Test func typicalAdultIsTheirOwnAge() async throws {
        let typical = HealthAge.Input(age: 45, sex: .female, sleepHours: 7.5, dailySteps: 7_803, restingHeartRate: 71,
                                      vo2Max: 26.7, exerciseMinutesPerWeek: 150)
        #expect(abs(try #require(HealthAge.age(typical)) - 45) < 0.001)
    }

    /// FRIEND registry medians: a 45-year-old woman at 26.7 is average, while a man at 26.7 is 11.1 below his.
    @Test func vo2MaxIsComparedWithTheNormForAgeAndSex() async throws {
        func vo2Years(_ sex: BiologicalSex?) -> Double? {
            HealthAge.impacts(HealthAge.Input(age: 45, sex: sex, vo2Max: 26.7)).first { $0.kind == .vo2Max }?.years
        }
        #expect(vo2Years(.female) == 0)
        #expect(try #require(vo2Years(.male)) > 4)
        #expect(vo2Years(nil) == nil, "Without sex there is no norm to compare with")
        #expect(HealthAge.expectedVO2Max(age: 18, sex: .male) == 48.0)
        #expect(HealthAge.expectedVO2Max(age: 85, sex: .female) == 18.3)
    }

    @Test func needsThreeInputs() {
        #expect(HealthAge.age(HealthAge.Input(age: 40, dailySteps: 8_000, restingHeartRate: 60)) == nil)
    }
}

@MainActor
struct RacePredictorTests {
    /// Jack Daniels' published VDOT tables: VDOT 50 runs 5K in 19:57 and a marathon in 3:10:49.
    @Test func matchesDanielsTables() throws {
        let fiveK = try #require(RacePredictor.time(meters: 5_000, vo2Max: 50))
        let marathon = try #require(RacePredictor.time(meters: 42_195, vo2Max: 50))
        #expect(abs(fiveK - (19 * 60 + 57)) < 5)
        #expect(abs(marathon - (3 * 3600 + 10 * 60 + 49)) < 30)
    }

    @Test func formatsRaceTimes() {
        #expect(SnapshotBuilder.raceTime(19 * 60 + 57) == "19:57")
        #expect(SnapshotBuilder.raceTime(3 * 3600 + 10 * 60 + 49) == "3:10:49")
    }
}

@MainActor
struct HealthProfileTests {
    @Test func maxHeartRateComesFromAgeWhenKnown() async throws {
        let profile = try await HealthProfile.load(from: RecordedMaxSource(highest: 170))
        #expect(profile.age == 35)
        #expect(profile.maxHeartRate == 183.5)
        #expect(profile.maxHeartRateSource == .age)
        #expect(profile.restingHeartRate != nil)
    }

    /// Sample data's 184 is above 208 − 0.7 × 35 = 183.5, so it raises the maximum (#241).
    @Test func higherRecordedMaxHeartRateIsUsed() async throws {
        let profile = try await HealthProfile.load(from: SampleDataSource())
        #expect(profile.maxHeartRate == 184)
        #expect(profile.maxHeartRateSource == .highestRecorded)
    }
}

/// Sample data (age 35) with a given highest recorded heart rate.
private struct RecordedMaxSource: HealthDataSource {
    let base = SampleDataSource()
    let highest: Double?
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { try await base.daily(metric, days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { highest }
}

struct GoalCardTests {
    @Test func goalMetricsCompareWithTheGoalAndShowProgress() async throws {
        var builder = SnapshotBuilder(source: SampleDataSource())
        let today = Calendar.current.startOfDay(for: .now)
        builder.goals = GoalHistory([GoalEntry(metric: .steps, value: 1_000_000, effectiveFrom: today, reason: .edit)])
        let snapshot = try await builder.snapshot(for: .steps)
        let goalText = 1_000_000.0.formatted(.number.precision(.fractionLength(0)))
        #expect(snapshot.comparison?.hasSuffix("to go · goal \(goalText)") == true, "\(snapshot.comparison ?? "")")
        guard case .progress(_, let goal, _) = snapshot.chart else {
            Issue.record("Expected a progress bar")
            return
        }
        #expect(goal == 1_000_000)
    }

    @Test func sleepComparesWithItsGoal() async throws {
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .sleepDuration)
        #expect(snapshot.comparison?.hasSuffix("goal") == true, "\(snapshot.comparison ?? "")")
    }
}

struct WorkoutDetailTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func minutes(_ values: [Double]) -> [TimedValue] {
        values.enumerated().map { TimedValue(date: start.addingTimeInterval(Double($0.offset) * 60), value: $0.element) }
    }

    @Test func zonesFollowShareOfMaxHeartRate() {
        #expect(HeartRateZones.zone(90, maxHeartRate: 200) == nil)
        #expect(HeartRateZones.zone(100, maxHeartRate: 200) == 1)
        #expect(HeartRateZones.zone(150, maxHeartRate: 200) == 3)
        #expect(HeartRateZones.zone(199, maxHeartRate: 200) == 5)
    }

    @Test func timeInZonesCountsUntilTheNextReadingAndCapsGaps() {
        // 1 minute in zone 3, then a reading in zone 5 followed by a 20-minute gap to the end.
        let readings = minutes([150, 185])
        let seconds = HeartRateZones.time(readings, end: start.addingTimeInterval(21 * 60), maxHeartRate: 200)
        #expect(seconds == [0, 0, 60, 0, HeartRateZones.maxGap])
    }

    @Test func trainingLoadSplitsByZone() {
        #expect(TrainingLoad.edwardsTRIMP(timeInZones: [0, 0, 0, 0, 0]) == 0)
        #expect(TrainingLoad.edwardsTRIMPByZone(timeInZones: [600, 0, 1200, 0, 300]) == [10, 0, 60, 0, 25])
    }

    @Test func splitsInterpolateEachKilometer() {
        // 250 m a minute for 9 minutes: two full kilometers in 4 minutes each, then 250 m.
        let track = (1...9).map { TimedValue(date: start.addingTimeInterval(Double($0) * 60), value: Double($0) * 250) }
        let splits = Splits.make(track: track, heartRate: minutes(Array(repeating: 140, count: 10)), start: start)
        #expect(splits.map(\.meters) == [1000, 1000, 250])
        #expect(splits.map(\.duration) == [240, 240, 60])
        #expect(splits.first?.averageHeartRate == 140)
    }

    @Test func shortLastStretchIsDropped() {
        let track = [TimedValue(date: start.addingTimeInterval(300), value: 1050)]
        #expect(Splits.make(track: track, heartRate: [], start: start).map(\.meters) == [1000])
    }

    @Test func sampleRunHasEverySection() async throws {
        let run = try #require(try await SampleDataSource().workouts(days: 7).first { $0.name == "Run" })
        let detail = try await SampleDataSource().workoutDetail(run)
        #expect(detail.heartRate.count > 30)
        #expect((detail.distance ?? 0) > 5000)
        #expect(detail.route.count > 1)
        #expect(Splits.make(track: detail.distanceTrack, heartRate: detail.heartRate, start: run.start).count > 4)
    }

    @Test func swimsSplitAndPacePer100() {
        let metric = DistanceUnits(symbol: "figure.pool.swim", isUS: false)
        #expect(metric.splitMeters == 100)
        #expect(metric.splitName == "100 m")
        #expect(metric.distance(1500) == "\(1500.formatted()) m")
        #expect(metric.paceOrSpeed(meters: 1000, seconds: 1200).value == "2:00 /100m")
        #expect(metric.pace(meters: 100, seconds: 110) == "1:50")

        let us = DistanceUnits(symbol: "figure.pool.swim", isUS: true)
        #expect(us.splitName == "100 yd")
        #expect(us.distance(914.4) == "\(1000.formatted()) yd")
        #expect(us.paceOrSpeed(meters: 914.4, seconds: 1200).value == "2:00 /100yd")
    }

    @Test func runsSplitPerKilometerOrMile() {
        #expect(DistanceUnits(symbol: "figure.run", isUS: false).paceOrSpeed(meters: 5000, seconds: 1500).value == "5:00 /km")
        #expect(DistanceUnits(symbol: "figure.run", isUS: true).splitMeters == 1_609.344)
    }
}

/// Calculations checked against the numbers published in the papers and tables they come from.
struct PublishedReferenceTests {
    /// Tanaka, Monahan & Seals 2001 (JACC 37:153): 208 − 0.7 × age; the paper's example is 166 bpm at 60.
    /// Cross-checked with maximal treadmill tests in the FRIEND registry (Kaminsky et al. 2015, Mayo Clin Proc
    /// 90:1515, Table 2): the prediction at each decade's midpoint is within one SD of the measured mean.
    @Test func maxHeartRateMatchesTanakaAndMeasuredFRIENDValues() throws {
        #expect(Resources.maxHeartRate(age: 60, highestRecorded: nil) == 166)
        // Decade → measured HRmax mean and SD for men, then women.
        let measured: [(age: Int, men: (Double, Double), women: (Double, Double))] = [
            (25, (190, 11), (189, 12)), (35, (185, 11), (184, 11)), (45, (176, 14), (176, 14)),
            (55, (168, 14), (167, 15)), (65, (158, 17), (157, 17)), (75, (147, 20), (147, 21)),
        ]
        for decade in measured {
            let predicted = try #require(Resources.maxHeartRate(age: decade.age, highestRecorded: nil))
            #expect(abs(predicted - decade.men.0) <= decade.men.1, "Men at \(decade.age)")
            #expect(abs(predicted - decade.women.0) <= decade.women.1, "Women at \(decade.age)")
        }
    }

    /// FRIEND registry 50th percentiles of measured treadmill VO₂ max (Kaminsky et al. 2015, Table 3).
    @Test func vo2MaxNormIsTheFRIENDMedian() {
        let men = [48.0, 42.4, 37.8, 32.6, 28.2, 24.4]
        let women = [37.6, 30.2, 26.7, 23.4, 20.0, 18.3]
        for (index, age) in [25, 35, 45, 55, 65, 75].enumerated() {
            #expect(HealthAge.expectedVO2Max(age: age, sex: .male) == men[index], "Men at \(age)")
            #expect(HealthAge.expectedVO2Max(age: age, sex: .female) == women[index], "Women at \(age)")
        }
    }

    /// Between decade midpoints the median is interpolated, with the ends held flat, so it doesn't drop on a
    /// decade birthday.
    @Test func vo2MaxNormChangesSmoothlyWithAge() async throws {
        for sex in [BiologicalSex.male, .female] {
            let twenties = HealthAge.expectedVO2Max(age: 25, sex: sex)
            let thirties = HealthAge.expectedVO2Max(age: 35, sex: sex)
            let seventies = HealthAge.expectedVO2Max(age: 75, sex: sex)
            #expect(HealthAge.expectedVO2Max(age: 18, sex: sex) == twenties)
            #expect(HealthAge.expectedVO2Max(age: 85, sex: sex) == seventies)
            #expect(abs(HealthAge.expectedVO2Max(age: 30, sex: sex) - (twenties + thirties) / 2) < 1e-9)
            for age in 18..<90 {
                func vo2Years(_ age: Int) throws -> Double {
                    let input = HealthAge.Input(age: age, sex: sex, vo2Max: 35)
                    return try #require(HealthAge.impacts(input).first { $0.kind == .vo2Max }?.years)
                }
                let step = try vo2Years(age + 1) - vo2Years(age)
                #expect(abs(step) < 0.5, "\(sex) from \(age) to \(age + 1)")
            }
        }
    }

    /// Gompertz: adult mortality doubles about every 8 years (Finch et al. 1990), so a risk ratio of 2 is 8 years.
    @Test func riskRatiosTurnIntoYearsByTheMortalityDoublingTime() {
        #expect(HealthAge.years(riskRatio: 2) == 8)
        #expect(HealthAge.years(riskRatio: 1) == 0)
        #expect(HealthAge.years(riskRatio: 0.5) == -8)
    }

    /// Kodama et al. 2009: RR 0.87 per MET (3.5 ml/kg·min). Zhang et al. 2016: RR 1.09 per 10 bpm. Both against
    /// the norm for age and sex (FRIEND median VO₂ max, NHANES median resting pulse).
    @Test func healthAgeFitnessFollowsKodamaAndZhang() throws {
        func years(_ input: HealthAge.Input, _ kind: HealthAge.Impact.Kind) -> Double? {
            HealthAge.impacts(input).first { $0.kind == kind }?.years
        }
        let fitter = try #require(years(HealthAge.Input(age: 35, sex: .male, vo2Max: 42.4 + 3.5), .vo2Max))
        #expect(abs(fitter - 8 * log2(0.87)) < 1e-9)
        #expect(HealthAge.expectedRestingHeartRate(age: 35, sex: .male) == 69)
        #expect(HealthAge.expectedRestingHeartRate(age: 65, sex: .female) == 70)
        let faster = try #require(years(HealthAge.Input(age: 35, sex: .male, restingHeartRate: 79), .restingHeartRate))
        #expect(abs(faster - 8 * log2(1.09)) < 1e-9)
    }

    /// Paluch et al. 2022: quartile medians 3553, 5801, 7842 and 10 901 steps, HRs 1, 0.60, 0.55 and 0.47.
    @Test func stepsRiskFollowsPaluchQuartiles() {
        #expect(HealthAge.stepsRisk(3_553) == 1)
        #expect(abs(HealthAge.stepsRisk(5_801) - 0.60) < 1e-9)
        #expect(abs(HealthAge.stepsRisk(7_842) - 0.55) < 1e-9)
        #expect(abs(HealthAge.stepsRisk(10_901) - 0.47) < 1e-9)
        #expect(HealthAge.stepsRisk(1_000) == 1, "Flat below the lowest median")
        #expect(HealthAge.stepsRisk(20_000) == 0.47, "Flat above the highest median")
        let between = HealthAge.stepsRisk((5_801 + 7_842) / 2)
        #expect(between < 0.60 && between > 0.55)
    }

    /// Cappuccio et al. 2010: short sleep RR 1.12, long sleep RR 1.30. Nothing inside Sleep Need's range; the
    /// log-risk ramps over the hour past each end.
    @Test func sleepRiskFollowsCappuccio() {
        for hours in [7.0, 8.0, 8.25, 9.0] {
            #expect(HealthAge.sleepRisk(hours, age: 40) == 1, "\(hours) hours")
        }
        #expect(abs(HealthAge.sleepRisk(6.5, age: 40) - 1.12.squareRoot()) < 1e-9, "Halfway in log-risk")
        #expect(abs(HealthAge.sleepRisk(6, age: 40) - 1.12) < 1e-9)
        #expect(abs(HealthAge.sleepRisk(5, age: 40) - 1.12) < 1e-9)
        #expect(abs(HealthAge.sleepRisk(9.5, age: 40) - 1.30.squareRoot()) < 1e-9, "Halfway in log-risk")
        #expect(abs(HealthAge.sleepRisk(10, age: 40) - 1.30) < 1e-9)
        #expect(abs(HealthAge.sleepRisk(11, age: 40) - 1.30) < 1e-9)
    }

    /// From 65 the range tops out at 8 hours, so the long-sleep ramp runs 8 to 9.
    @Test func sleepRiskLongRampFollowsAge() {
        #expect(HealthAge.sleepRisk(8, age: 70) == 1)
        #expect(abs(HealthAge.sleepRisk(8.5, age: 70) - 1.30.squareRoot()) < 1e-9)
        #expect(abs(HealthAge.sleepRisk(9, age: 70) - 1.30) < 1e-9)
    }

    /// A minute across either end of the range barely moves the risk.
    @Test func sleepRiskHasNoStep() {
        #expect(abs(HealthAge.sleepRisk(6.99, age: 40) - HealthAge.sleepRisk(7, age: 40)) < 0.002)
        #expect(abs(HealthAge.sleepRisk(9.01, age: 40) - HealthAge.sleepRisk(9, age: 40)) < 0.003)
    }

    /// Arem et al. 2015, with each category's HR at its middle and the log-risk interpolated between them (#251):
    /// 150 minutes sits halfway between 75 (0.80) and 225 (0.69), so the guideline's risk is √(0.80 × 0.69).
    @Test func exerciseRiskFollowsArem() {
        let guideline = (0.80 * 0.69).squareRoot()
        #expect(abs(HealthAge.exerciseRisk(0) - 1 / guideline) < 1e-9)
        #expect(abs(HealthAge.exerciseRisk(100) - 0.80 * pow(0.69 / 0.80, 25.0 / 150) / guideline) < 1e-9)
        #expect(HealthAge.exerciseRisk(150) == 1)
        #expect(abs(HealthAge.exerciseRisk(299) - 0.69 * pow(0.63 / 0.69, 74.0 / 150) / guideline) < 1e-9)
        #expect(abs(HealthAge.exerciseRisk(400) - 0.63 * pow(0.61 / 0.63, 25.0 / 600) / guideline) < 1e-9)
    }

    /// FRIEND registry (Kaminsky et al. 2015, Table 3): the 25th, 50th, 75th and 90th percentiles of measured
    /// treadmill VO₂ max start Fair, Good, Excellent and Superior, for each decade from 20–29 to 70–79.
    @Test func vo2MaxZonesMatchFRIENDTable3() {
        let men: [[Double]] = [
            [40.1, 48.0, 55.2, 61.8], [35.9, 42.4, 49.2, 56.5], [31.9, 37.8, 45.0, 52.1],
            [27.1, 32.6, 39.7, 45.6], [23.7, 28.2, 34.5, 40.3], [20.4, 24.4, 30.4, 36.6],
        ]
        let women: [[Double]] = [
            [30.5, 37.6, 44.7, 51.3], [25.3, 30.2, 36.1, 41.4], [22.1, 26.7, 32.4, 38.4],
            [19.9, 23.4, 27.6, 32.0], [17.2, 20.0, 23.8, 27.0], [15.6, 18.3, 20.8, 23.1],
        ]
        for (index, age) in [25, 35, 45, 55, 65, 75].enumerated() {
            #expect(VO2MaxZones.bounds(age: age, sex: .male) == men[index], "Men at \(age)")
            #expect(VO2MaxZones.bounds(age: age, sex: .female) == women[index], "Women at \(age)")
        }
    }

    /// Daniels & Gilbert (1979) equivalent race times for VDOT 30–70 (5K, 10K, half marathon, marathon), as the
    /// published equations give them in VDOT calculators. The printed tables in Daniels' Running Formula round
    /// a few seconds differently (`matchesDanielsTables` checks those).
    @Test func raceTimesMatchTheDanielsTable() throws {
        let table: [(vdot: Double, times: [TimeInterval])] = [
            (30, [30 * 60 + 41, 3600 + 3 * 60 + 49, 2 * 3600 + 21 * 60 + 17, 4 * 3600 + 49 * 60 + 49]),
            (40, [24 * 60 + 6, 50 * 60 + 1, 3600 + 50 * 60 + 54, 3 * 3600 + 49 * 60 + 37]),
            (50, [19 * 60 + 56, 41 * 60 + 20, 3600 + 31 * 60 + 31, 3 * 3600 + 10 * 60 + 40]),
            (60, [17 * 60 + 3, 35 * 60 + 22, 3600 + 18 * 60 + 9, 2 * 3600 + 43 * 60 + 22]),
            (70, [14 * 60 + 56, 31 * 60 + 1, 3600 + 8 * 60 + 23, 2 * 3600 + 23 * 60 + 13]),
        ]
        for row in table {
            for (distance, published) in zip(RacePredictor.distances, row.times) {
                let time = try #require(RacePredictor.time(meters: distance.meters, vo2Max: row.vdot))
                #expect(abs(time - published) <= 1, "VDOT \(row.vdot) \(distance.name)")
            }
        }
    }

    /// Edwards (1993): zones at 50, 60, 70, 80 and 90% of max heart rate, weighted 1–5.
    @Test func zonesAndTRIMPFollowEdwards() {
        #expect(HeartRateZones.zone(99.9, maxHeartRate: 200) == nil)
        for (zone, share) in [0.5, 0.6, 0.7, 0.8, 0.9].enumerated() {
            #expect(HeartRateZones.zone(200 * share, maxHeartRate: 200) == zone + 1)
        }
        // 10 minutes in each zone: 10 × (1 + 2 + 3 + 4 + 5).
        #expect(TrainingLoad.edwardsTRIMP(timeInZones: Array(repeating: 600, count: 5)) == 150)
        #expect(TrainingLoad.edwardsTRIMP(timeInZones: [0, 0, 45 * 60, 0, 0]) == 135)
    }

    /// ACSM (Garber et al. 2011, Table 1): very light below 30% of heart rate reserve, light 30–39%, moderate
    /// 40–59%, vigorous 60–89% (near-maximal 90%+ is folded into vigorous).
    @Test func dayIntensityBandsFollowACSM() {
        // Resting 50, max 190: reserve 140, so light from 92 bpm, moderate from 106 and vigorous from 134.
        let expected: [(Double, DayIntensity.Band)] = [
            (91.9, .veryLight), (92, .light), (105.9, .light), (106, .moderate),
            (133.9, .moderate), (134, .vigorous), (190, .vigorous),
        ]
        for (heartRate, band) in expected {
            #expect(DayIntensity.band(heartRate, restingHeartRate: 50, maxHeartRate: 190) == band, "\(heartRate) bpm")
        }
    }

    /// ACSM (Garber et al. 2011, Med Sci Sports Exerc 43:1334, Table 1): moderate is 40–59% of heart rate reserve,
    /// vigorous 60–89%. WHO 2020 (Bull et al., Br J Sports Med 54:1451): 150 minutes of moderate activity a week,
    /// or 75 of vigorous, so a vigorous minute counts as two.
    @Test func intensityMinutesFollowACSMAndWHO() {
        // Resting 50, max 190: reserve 140, so moderate from 106 bpm and vigorous from 134.
        func minutes(_ heartRate: Double, bins: Int = 1) -> Double {
            let values = (0..<bins).map { TimedValue(date: Date(timeIntervalSince1970: Double($0) * 300), value: heartRate) }
            return IntensityMinutes.total(heartRate: values, restingHeartRate: 50, maxHeartRate: 190)
        }
        #expect(minutes(105.9) == 0)
        #expect(minutes(106) == 5)
        #expect(minutes(133.9) == 5)
        #expect(minutes(134) == 10)
        // 75 vigorous minutes meet the weekly target, as do 150 moderate ones.
        #expect(minutes(150, bins: 15) == IntensityMinutes.weeklyTarget)
        #expect(minutes(120, bins: 30) == IntensityMinutes.weeklyTarget)
    }
}

struct DayIntensityTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// One reading every 5 minutes from `start`.
    private func readings(_ heartRates: [Double]) -> [TimedValue] {
        heartRates.enumerated().map { TimedValue(date: start.addingTimeInterval(Double($0.offset) * 300), value: $0.element) }
    }

    @Test func countsFiveMinutesPerReadingByBand() {
        let seconds = DayIntensity.time(heartRate: readings([60, 95, 95, 120, 150]), sleep: [], workouts: [],
                                        restingHeartRate: 50, maxHeartRate: 190)
        #expect(seconds == [.veryLight: 300, .light: 600, .moderate: 300, .vigorous: 300])
    }

    @Test func skipsSleepAndWorkoutsButNotAwakeInBed() {
        let sleep = [SleepPeriod(start: start, end: start.addingTimeInterval(600), stage: .core),
                     SleepPeriod(start: start.addingTimeInterval(600), end: start.addingTimeInterval(900), stage: .awake)]
        let workout = DateInterval(start: start.addingTimeInterval(900), duration: 600)
        let seconds = DayIntensity.time(heartRate: readings([55, 55, 60, 150, 150, 95]), sleep: sleep, workouts: [workout],
                                        restingHeartRate: 50, maxHeartRate: 190)
        #expect(seconds == [.veryLight: 300, .light: 300])
    }

    @MainActor
    @Test func cardShowsTodayAndAWeekOfBands() async throws {
        #expect(CardKind.gallery.contains(.dayIntensity))
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .dayIntensity, variant: .week)
        #expect(snapshot.value != nil)
        #expect(snapshot.comparison?.hasSuffix("very light") == true)
        guard case .intensity(let days) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
        #expect(days.count == 7)
    }
}

/// Heart rate for Strain (#279): each day an hour at `bpm(daysAgo)` from 00:01, then rest; age 40, so max 180 bpm.
/// Tests read it at 20:00, so today's hour is always over whenever they run.
private struct StrainHistorySource: HealthDataSource {
    let base = SampleDataSource()
    /// Days ago (0 is today) to the hour's heart rate; nil leaves the day without heart rate.
    let bpm: @Sendable (Int) -> Double?

    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        var readings: [TimedValue] = []
        var day = calendar.startOfDay(for: interval.start)
        while day <= today {
            let daysAgo = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            if let bpm = bpm(daysAgo) {
                let start = day.addingTimeInterval(60)
                readings.append(TimedValue(date: start, value: bpm))
                readings.append(TimedValue(date: start.addingTimeInterval(3600), value: 60))
            }
            day = calendar.dayStart(byAdding: 1, to: day)
        }
        return readings.filter { interval.contains($0.date) }
    }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { try await base.daily(metric, days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { 40 }
    func biologicalSex() async throws -> BiologicalSex? { nil }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
}

@MainActor
struct StrainCardTests {
    private func builder(_ source: StrainHistorySource) -> SnapshotBuilder {
        var builder = SnapshotBuilder(source: source)
        builder.now = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: .now)!
        return builder
    }

    /// A hard last week over three easy ones: the ratio ending yesterday is very high, while today's hour is easy.
    /// The ratio's red belongs to its line; today's number stays uncoloured (#279).
    @Test func highRatioColoursItsLineNotTodaysLoad() async throws {
        let source = StrainHistorySource { daysAgo in daysAgo == 0 ? 100 : (daysAgo <= 7 ? 170 : 110) }
        let snapshot = try await builder(source).snapshot(for: .strain)
        #expect(snapshot.period == "Today · so far")
        #expect(snapshot.value != nil)
        #expect(snapshot.rating == nil)
        #expect(snapshot.valueStyle(for: .strain) == .plain)
        #expect(snapshot.comparisonRating == .poor)
        #expect(snapshot.comparisonWarns(for: .strain))
        let comparison = try #require(snapshot.comparison)
        #expect(comparison.hasPrefix("7 vs 28 days to yesterday: Very high · "), "\(comparison)")
    }

    /// Fewer than 21 days with heart rate: today's load shows, and the line says what the ratio needs.
    @Test func ratioWithoutEnoughHistory() async throws {
        let source = StrainHistorySource { daysAgo in daysAgo <= 10 ? 150 : nil }
        let snapshot = try await builder(source).snapshot(for: .strain)
        #expect(snapshot.value != nil)
        #expect(snapshot.comparison == "Ratio needs 21 days")
        #expect(snapshot.comparisonRating == nil && snapshot.rating == nil)
        #expect(!snapshot.comparisonWarns(for: .strain))
    }
}

/// Vitals for Health Status (#281): `value(metric, daysAgo)` per day, 0 being last night; HRV is read per night.
private struct VitalsSource: HealthDataSource {
    let base = SampleDataSource()
    let value: @Sendable (QuantityMetric, Int) -> Double?

    private func series(_ metric: QuantityMetric, days: Int) -> [DayValue] {
        let today = Calendar.current.startOfDay(for: .now)
        return (0..<days).map { index in
            let daysAgo = days - 1 - index
            return DayValue(day: Calendar.current.dayStart(byAdding: -daysAgo, to: today), value: value(metric, daysAgo))
        }
    }

    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { series(metric, days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] {
        series(.hrv, days: days).map { OvernightVitals(wakeDay: $0.day, hrv: $0.value) }
    }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { try await base.highestHeartRate(days: days) }
}

@MainActor
struct HealthStatusCountTests {
    /// Resting heart rate with 30 steady nights; breathing with only 2 before last night; the rest missing.
    private func source(restingHeartRate tonight: Double = 55, breathingHistory: Int = 2) -> VitalsSource {
        VitalsSource { metric, daysAgo in
            switch metric {
            case .restingHeartRate: daysAgo == 0 ? tonight : 55
            case .respiratoryRate: daysAgo <= breathingHistory ? 14 : nil
            default: nil
            }
        }
    }

    private func healthStatus(_ source: VitalsSource) async throws -> (CardSnapshot, [VitalStatus]) {
        let snapshot = try await SnapshotBuilder(source: source).snapshot(for: .healthStatus)
        guard case .vitals(let vitals) = snapshot.detail else {
            Issue.record("\(snapshot.detail)")
            return (snapshot, [])
        }
        return (snapshot, vitals)
    }

    /// One vital evaluated, one calibrating: the total counts only the first, and the second is named apart.
    @Test func calibratingVitalIsLeftOutOfTheTotal() async throws {
        let (snapshot, vitals) = try await healthStatus(source())
        #expect(snapshot.value == "All in range")
        #expect(snapshot.comparison == "1 of 1 vitals normal · 1 calibrating")
        #expect(vitals.first { $0.name == "Resp" }?.state == .calibrating)
        #expect(vitals.filter { $0.state == .noData }.count == 3)
    }

    @Test func outOfRangeWithACalibratingVital() async throws {
        let (snapshot, _) = try await healthStatus(source(restingHeartRate: 70))
        #expect(snapshot.value == "1 vital out of range")
        #expect(snapshot.comparison == "0 of 1 vitals normal · 1 calibrating")
    }

    @Test func everyMeasuredVitalCalibrating() async throws {
        let source = VitalsSource { metric, daysAgo in metric == .respiratoryRate && daysAgo <= 2 ? 14 : nil }
        let (snapshot, _) = try await healthStatus(source)
        #expect(snapshot.value == "Calibrating")
        #expect(snapshot.comparison == "Needs 7 nights of data")
    }

    /// Missing vitals count nowhere; with every measured one evaluated there's nothing to add.
    @Test func missingVitalsAreLeftOut() async throws {
        let (snapshot, _) = try await healthStatus(source(breathingHistory: 30))
        #expect(snapshot.value == "All in range")
        #expect(snapshot.comparison == "2 of 2 vitals normal")
        let empty = try await SnapshotBuilder(source: VitalsSource { _, _ in nil }).snapshot(for: .healthStatus)
        #expect(empty.value == nil, "No vitals at all is No data, not 0 of 0")
    }
}
