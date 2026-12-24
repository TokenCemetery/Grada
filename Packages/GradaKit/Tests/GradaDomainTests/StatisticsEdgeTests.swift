import Foundation
import Testing
@testable import GradaDomain

// Edge cases for Health Age and Month Summary (#244). Expectations come from the cited sources (Gompertz, Kodama,
// Zhang, Paluch, Cappuccio, Arem, FRIEND, NHANES) or from what a reader of the card needs: finite values, no jumps
// for one more unit, no change shown as 0, order and side don't matter.

/// Deterministic generator for property checks (PCG multiplier), so failures reproduce.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}

/// A Gregorian calendar in a fixed time zone.
private func gregorian(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

// MARK: - Health Age

struct HealthAgeEdgeTests {
    private func input(age: Int = 40, sex: BiologicalSex? = .male, sleep: Double? = 8, steps: Double? = 8_000,
                       restingHeartRate: Double? = 60, vo2Max: Double? = 42, exercise: Double? = 200) -> HealthAge.Input {
        HealthAge.Input(age: age, sex: sex, sleepHours: sleep, dailySteps: steps, restingHeartRate: restingHeartRate,
                        vo2Max: vo2Max, exerciseMinutesPerWeek: exercise)
    }

    /// Gompertz: mortality doubles every 8 years, so 4× the risk is two doublings.
    @Test func fourTimesTheRiskIsSixteenYears() {
        #expect(HealthAge.years(riskRatio: 4) == 16)
    }

    @Test func twoInputsAreTooFewAndThreeAreEnough() {
        #expect(HealthAge.age(input(sex: nil, restingHeartRate: nil, vo2Max: nil, exercise: nil)) == nil)
        #expect(HealthAge.age(input(sex: nil, restingHeartRate: nil, vo2Max: nil)) != nil)
    }

    /// The VO₂ max and resting heart rate norms are by sex; without it only steps count, one input.
    @Test func fitnessInputsNeedSex() {
        let noSex = input(sex: nil, sleep: nil, exercise: nil)
        #expect(HealthAge.impacts(noSex).map(\.kind) == [.steps])
        #expect(HealthAge.age(noSex) == nil)
    }

    /// Every input at its published reference adds nothing: VO₂ max at the FRIEND median, resting HR at the NHANES
    /// median, Paluch's reference steps (7803 up to 55, 5649 from 65), 8 hours inside the NSF range, and the
    /// 150-minute guideline.
    @Test(arguments: [40, 55, 65, 80], [BiologicalSex.male, .female])
    func everyInputAtItsReferenceIsTheAge(age: Int, sex: BiologicalSex) {
        let reference = input(age: age, sex: sex, sleep: 8, steps: age <= 55 ? 7_803 : 5_649,
                              restingHeartRate: HealthAge.expectedRestingHeartRate(age: age, sex: sex),
                              vo2Max: HealthAge.expectedVO2Max(age: age, sex: sex), exercise: 150)
        #expect(HealthAge.age(reference) == Double(age))
    }

    /// Kodama: RR 0.87 per MET (3.5 ml/kg·min) above the norm; Zhang: RR 1.09 per 10 bpm. Shown in input order.
    @Test func impactsFollowKodamaAndZhangInOrder() throws {
        let vo2 = HealthAge.expectedVO2Max(age: 50, sex: .female) + 3.5
        let rhr = HealthAge.expectedRestingHeartRate(age: 50, sex: .female) + 10
        let impacts = HealthAge.impacts(input(age: 50, sex: .female, restingHeartRate: rhr, vo2Max: vo2))
        #expect(impacts.map(\.kind) == [.vo2Max, .restingHeartRate, .steps, .sleep, .exercise])
        #expect(abs(impacts[0].years - 8 * log2(0.87)) < 1e-9)
        #expect(abs(impacts[1].years - 8 * log2(1.09)) < 1e-9)
    }

    /// Whatever the readings, including zeros a source stores for "no data", the result is a number.
    @Test func resultIsAlwaysFinite() throws {
        var generator = SeededGenerator(state: 244)
        var cases = [input(sleep: 0, steps: 0, restingHeartRate: 0, vo2Max: 0, exercise: 0),
                     input(age: 0, sleep: 24, steps: 100_000, restingHeartRate: 220, vo2Max: 90, exercise: 10_000),
                     input(age: 120, sex: .female)]
        for _ in 0..<2_000 {
            cases.append(input(age: Int.random(in: 0...120, using: &generator),
                               sex: Bool.random(using: &generator) ? .male : .female,
                               sleep: Double.random(in: 0...24, using: &generator),
                               steps: Double.random(in: 0...60_000, using: &generator),
                               restingHeartRate: Double.random(in: 0...200, using: &generator),
                               vo2Max: Double.random(in: 0...90, using: &generator),
                               exercise: Double.random(in: 0...5_000, using: &generator)))
        }
        for input in cases {
            let age = try #require(HealthAge.age(input))
            #expect(age.isFinite, "\(input)")
        }
    }

    /// Steps of `change` that move Health Age by more than 0.25 years, as "from → to".
    private func jumps(_ values: [Double], limit: Double = 0.25, _ make: (Double) -> HealthAge.Input) -> [String] {
        zip(values, values.dropFirst()).compactMap { from, to in
            guard let before = HealthAge.age(make(from)), let after = HealthAge.age(make(to)) else { return "\(from)→\(to): nil" }
            return abs(after - before) > limit ? "\(from)→\(to): \(after - before)" : nil
        }
    }

    /// One more exercise minute a week is never worth a quarter of a year.
    @Test func oneMoreExerciseMinuteMovesLittle() {
        let found = jumps((0...2_000).map(Double.init)) { input(exercise: $0) }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func oneMoreStepMovesLittle() {
        let found = jumps((0...30_000).map(Double.init)) { input(steps: $0) }
        #expect(found.isEmpty, "\(found)")
    }

    @Test(arguments: [40, 64, 65, 80])
    func oneMoreMinuteOfSleepMovesLittle(age: Int) {
        let found = jumps((0...(24 * 60)).map { Double($0) / 60 }) { input(age: age, sleep: $0) }
        #expect(found.isEmpty, "\(found)")
    }

    /// A birthday adds one year; the references moving with it shouldn't add much more or take much away. Half a year
    /// either way leaves room for the norms' own slope: the FRIEND medians fall fastest from the 20s to the 30s,
    /// which takes about a third of a year off each birthday there.
    @Test(arguments: [BiologicalSex.male, .female])
    func oneYearOfAgeMovesLittle(sex: BiologicalSex) {
        var found: [String] = []
        for age in 18..<100 {
            let make = { (age: Int) in self.input(age: age, sex: sex, sleep: 8.5, steps: 7_000, restingHeartRate: 65, vo2Max: 35) }
            guard let before = HealthAge.age(make(age)), let after = HealthAge.age(make(age + 1)) else { continue }
            if abs(after - before - 1) > 0.5 { found.append("\(age)→\(age + 1): \(after - before)") }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func moreStepsNeverMakeYouOlder() {
        let ages = stride(from: 0.0, through: 30_000, by: 10).compactMap { HealthAge.age(input(steps: $0)) }
        #expect(zip(ages, ages.dropFirst()).allSatisfy { $1 <= $0 })
    }

    /// Up to Arem's highest category, 10× the guideline.
    @Test func moreExerciseNeverMakesYouOlder() {
        let ages = (0..<1_500).compactMap { HealthAge.age(input(exercise: Double($0))) }
        #expect(zip(ages, ages.dropFirst()).allSatisfy { $1 <= $0 })
    }

    @Test(arguments: [BiologicalSex.male, .female])
    func higherVO2MaxNeverMakesYouOlder(sex: BiologicalSex) {
        let ages = stride(from: 0.0, through: 90, by: 0.1).compactMap { HealthAge.age(input(sex: sex, vo2Max: $0)) }
        #expect(zip(ages, ages.dropFirst()).allSatisfy { $1 <= $0 })
    }

    @Test(arguments: [BiologicalSex.male, .female])
    func higherRestingHeartRateNeverMakesYouYounger(sex: BiologicalSex) {
        let ages = stride(from: 30.0, through: 120, by: 0.5).compactMap { HealthAge.age(input(sex: sex, restingHeartRate: $0)) }
        #expect(zip(ages, ages.dropFirst()).allSatisfy { $1 >= $0 })
    }

    /// Arem et al. 2015's category HRs against none, at the middle of each category: none 1, under the guideline
    /// (75 min) 0.80, 1–2× (225) 0.69, 2–3× (375) 0.63, 3–10× (975) 0.61; returned against the guideline, which
    /// sits halfway in log-risk between 75 and 225 minutes: √(0.80 × 0.69) (#251).
    @Test(arguments: [(0.0, 1.0), (75, 0.80), (225, 0.69), (375, 0.63), (975, 0.61)])
    func exerciseRiskMatchesAremAtCategoryMiddles(minutes: Double, hazard: Double) {
        #expect(abs(HealthAge.exerciseRisk(minutes) - hazard / (0.80 * 0.69).squareRoot()) < 1e-9)
    }

    /// Meeting the guideline adds nothing; below none counts as none; past 975 minutes the benefit stays at 0.61
    /// rather than Arem's top category, so more exercise never reads as older (#251).
    @Test func exerciseRiskIsOneAtTheGuidelineAndFlatBeyondTheEnds() {
        #expect(HealthAge.exerciseRisk(150) == 1)
        #expect(HealthAge.exerciseRisk(-30) == HealthAge.exerciseRisk(0))
        #expect(HealthAge.exerciseRisk(1_500) == HealthAge.exerciseRisk(975))
        #expect(HealthAge.exerciseRisk(10_000) == HealthAge.exerciseRisk(975))
    }

    /// Paluch's two cohort references, 7803 steps under 60 and 5649 from 60: their risks hold up to 55 and from 65,
    /// with the geometric mean at 60, and the reference risk never rises with age (#251).
    @Test func referenceStepsRiskMovesFromPaluchsYoungerToOlderGroup() {
        let (younger, older) = (HealthAge.stepsRisk(7_803), HealthAge.stepsRisk(5_649))
        #expect(HealthAge.referenceStepsRisk(age: 18) == younger)
        #expect(HealthAge.referenceStepsRisk(age: 55) == younger)
        #expect(abs(HealthAge.referenceStepsRisk(age: 60) - (younger * older).squareRoot()) < 1e-12)
        #expect(HealthAge.referenceStepsRisk(age: 65) == older)
        #expect(HealthAge.referenceStepsRisk(age: 99) == older)
        let risks = (0...120).map { HealthAge.referenceStepsRisk(age: $0) }
        #expect(zip(risks, risks.dropFirst()).allSatisfy { $1 >= $0 })
    }

    /// Paluch's lowest quartile median is 3553 steps; fewer steps can't be safer, and more than the top
    /// quartile's 10 901 can't be riskier than its 0.47.
    @Test func stepsRiskBeyondThePaluchQuartiles() {
        for steps in [0.0, 1, 3_000, -100] {
            let risk = HealthAge.stepsRisk(steps)
            #expect(risk.isFinite && risk >= 1, "\(steps) steps")
        }
        for steps in [11_000.0, 50_000] {
            let risk = HealthAge.stepsRisk(steps)
            #expect(risk > 0 && risk <= 0.47, "\(steps) steps")
        }
    }

    /// Inside the NSF range (7–9 hours, 7–8 from 65) Cappuccio's reference applies: no added risk. For Health Age
    /// the top falls from 9 hours at 60 to 8 at 70, so it's 8.5 at 65 (#251).
    @Test(arguments: [(7.0, 40), (8, 40), (9, 40), (9, 60), (8.5, 64), (7, 65), (8, 65), (8.5, 65), (8, 70), (8, 80)])
    func sleepInsideTheNSFRangeAddsNothing(hours: Double, age: Int) {
        #expect(HealthAge.sleepRisk(hours, age: age) == 1)
    }

    /// Just past the top for the age, long sleep starts counting (#251).
    @Test(arguments: [(9.1, 60), (8.7, 64), (8.6, 65), (8.1, 70)])
    func sleepJustPastTheTopForTheAgeAddsRisk(hours: Double, age: Int) {
        #expect(HealthAge.sleepRisk(hours, age: age) > 1)
    }

    /// Well outside the range, Cappuccio's pooled ratios: 1.12 for short and 1.30 for long sleep.
    @Test(arguments: [(0.0, 40, 1.12), (4, 40, 1.12), (4, 70, 1.12), (14, 40, 1.30), (24, 40, 1.30), (10, 65, 1.30)])
    func sleepWellOutsideTheRangeHasCappucciosRatio(hours: Double, age: Int, ratio: Double) {
        #expect(abs(HealthAge.sleepRisk(hours, age: age) - ratio) < 1e-9)
    }

    /// Between the range and "well outside" the risk stays between 1 and Cappuccio's ratio, rising away from the range.
    @Test(arguments: [40, 64, 65, 70])
    func sleepRiskRisesAwayFromTheRange(age: Int) {
        let range = HealthAge.sleepRange(age: age)
        let minutes = (0...(24 * 60)).map { Double($0) / 60 }
        for (shorter, longer) in zip(minutes, minutes.dropFirst()) {
            let (a, b) = (HealthAge.sleepRisk(shorter, age: age), HealthAge.sleepRisk(longer, age: age))
            #expect(a >= 1 && a <= 1.30 + 1e-12)
            if longer * 3600 <= range.lowerBound { #expect(b <= a, "\(shorter)→\(longer) h") }
            if shorter * 3600 >= range.upperBound { #expect(b >= a, "\(shorter)→\(longer) h") }
        }
    }

    /// Off the FRIEND table's ages the norm stays inside the table's own values.
    @Test(arguments: [BiologicalSex.male, .female], [0, -5, 120])
    func vo2MaxNormOffTheTableStaysInRange(sex: BiologicalSex, age: Int) {
        let norm = HealthAge.expectedVO2Max(age: age, sex: sex)
        let medians = [25, 35, 45, 55, 65, 75].map { HealthAge.expectedVO2Max(age: $0, sex: sex) }
        #expect(norm.isFinite && norm >= medians.min()! && norm <= medians.max()!)
    }

    /// FRIEND medians fall with each decade; the norm never rises with age, and no birthday moves it by more than a
    /// tenth of the largest drop between neighbouring decades (men 48.0 → 42.4, women 37.6 → 30.2).
    @Test(arguments: [(BiologicalSex.male, 5.6), (.female, 7.4)])
    func vo2MaxNormFallsSmoothly(sex: BiologicalSex, largestGap: Double) {
        for age in 18..<90 {
            let step = HealthAge.expectedVO2Max(age: age + 1, sex: sex) - HealthAge.expectedVO2Max(age: age, sex: sex)
            #expect(step <= 0 && -step <= largestGap / 10 + 1e-9, "\(sex) \(age)→\(age + 1)")
        }
        let forty = HealthAge.expectedVO2Max(age: 40, sex: sex)
        #expect(forty < HealthAge.expectedVO2Max(age: 35, sex: sex) && forty > HealthAge.expectedVO2Max(age: 45, sex: sex))
    }

    /// NHANES 1999–2008 median resting pulse (Ostchega et al. 2011): 20–39, 40–59, 60–79, 80+.
    @Test(arguments: [(20, 69.0, 74.0), (39, 69, 74), (40, 68, 71), (59, 68, 71), (60, 67, 70), (79, 67, 70),
                      (80, 68, 71), (110, 68, 71)])
    func restingHeartRateNormIsNHANES(age: Int, men: Double, women: Double) {
        #expect(HealthAge.expectedRestingHeartRate(age: age, sex: .male) == men)
        #expect(HealthAge.expectedRestingHeartRate(age: age, sex: .female) == women)
    }

    private let days = (0..<6).map { Date(timeIntervalSinceReferenceDate: 800_000_000 + Double($0) * 86_400) }

    /// A logged amount is a measurement; a worn day without exercise is 0; an unworn day is unknown.
    @Test func exerciseDaysKeepMeasurementsAndFillWornDays() {
        let exercise = [DayValue(day: days[0], value: 25), DayValue(day: days[1], value: 0), DayValue(day: days[2], value: nil),
                        DayValue(day: days[3], value: nil)]
        let resting = [DayValue(day: days[1], value: 58), DayValue(day: days[2], value: 60)]
        let stand = [DayValue(day: days[3], value: 2)]
        #expect(HealthAge.exerciseDays(exercise, restingHeartRate: resting, standHours: stand) == [
            DayValue(day: days[0], value: 25), DayValue(day: days[1], value: 0), DayValue(day: days[2], value: 0),
            DayValue(day: days[3], value: 0),
        ])
    }

    /// No sign of wear: stand hours of 0 (Apple Health's filler), nil, no entry, or a resting HR entry without a value.
    @Test func daysWithoutSignsOfWearStayUnknown() {
        let exercise = (0..<4).map { DayValue(day: days[$0], value: nil) }
        let resting = [DayValue(day: days[3], value: nil)]
        let stand = [DayValue(day: days[0], value: 0), DayValue(day: days[1], value: nil)]
        #expect(HealthAge.exerciseDays(exercise, restingHeartRate: resting, standHours: stand).map(\.value) == [nil, nil, nil, nil])
    }

    /// A resting heart rate of 0 is what a source stores for "no data", so it doesn't show the watch was worn.
    @Test func restingHeartRateOfZeroIsNotAWornDay() {
        let exercise = [DayValue(day: days[1], value: nil)]
        let resting = [DayValue(day: days[1], value: 0)]
        let filled = HealthAge.exerciseDays(exercise, restingHeartRate: resting, standHours: [])
        #expect(filled[0].value == nil)
    }

    @Test func exerciseDaysReturnTheDaysAskedFor() {
        let exercise = [DayValue(day: days[0], value: nil)]
        let resting = [DayValue(day: days[0], value: 55), DayValue(day: days[1], value: 55)]
        #expect(HealthAge.exerciseDays(exercise, restingHeartRate: resting, standHours: []) == [DayValue(day: days[0], value: 0)])
        #expect(HealthAge.exerciseDays([], restingHeartRate: resting, standHours: []).isEmpty)
    }
}

// MARK: - Month summary

/// Daily values set per metric by date, for the `days` days ending on `now`'s day in `calendar`.
private struct FixedMonthSource: HealthDataSource {
    let calendar: Calendar
    let now: Date
    let value: @Sendable (QuantityMetric, DateComponents) -> Double?

    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        let today = calendar.startOfDay(for: now)
        return (0..<max(days, 0)).reversed().map { back in
            let day = calendar.date(byAdding: .day, value: -back, to: today)!
            return DayValue(day: day, value: value(metric, calendar.dateComponents([.year, .month, .day], from: day)))
        }
    }
    func standHours(days: Int) async throws -> [DayValue] { [] }
    func overnight(days: Int) async throws -> [OvernightVitals] { [] }
    func sleepNights(days: Int) async throws -> [SleepNight] { [] }
    func workouts(days: Int) async throws -> [WorkoutSummary] { [] }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { [] }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { [] }
    func age() async throws -> Int? { nil }
    func biologicalSex() async throws -> BiologicalSex? { nil }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
}

struct MonthSummaryEdgeTests {
    private func alternating(_ mean: Double, swing: Double, count: Int) -> [Double] {
        (0..<count).map { mean + ($0.isMultiple(of: 2) ? swing : -swing) }
    }

    @Test func stepsNeedFourteenDays() {
        let previous = alternating(8_000, swing: 500, count: 30)
        #expect(MonthSummary.row(.steps, current: alternating(9_000, swing: 500, count: 13), previous: previous).average == nil)
        #expect(MonthSummary.row(.steps, current: alternating(9_000, swing: 500, count: 14), previous: previous).average == 9_000)
    }

    @Test func vo2MaxNeedsTwoReadings() {
        let one = MonthSummary.row(.vo2Max, current: [45], previous: [40, 41])
        #expect(one.average == nil && one.days == 1 && one.change == .unknown)
        #expect(MonthSummary.row(.vo2Max, current: [45, 46], previous: [40, 41]).average == 45.5)
    }

    /// A first month of use: this month's average still shows, the change is unknown.
    @Test func previousMonthWithTooFewDays() {
        let row = MonthSummary.row(.restingHeartRate, current: alternating(55, swing: 2, count: 20), previous: alternating(58, swing: 2, count: 13))
        #expect(row == MonthSummary.Row(metric: .restingHeartRate, average: 55, previous: nil, days: 20, change: .unknown))
    }

    /// Two readings a month: each month's variance is 0.5, over 2 values 0.25, standard error √0.5; Welch's degrees
    /// 0.5² / (0.25²/1 + 0.25²/1) = 2, t(2) = 4.303, half-width 3.04. 5 is past it, 2 isn't.
    @Test func vo2MaxWithTwoReadingsAMonth() {
        #expect(MonthSummary.row(.vo2Max, current: [45, 46], previous: [40, 41]).change == .changed(5))
        #expect(MonthSummary.row(.vo2Max, current: [42, 43], previous: [40, 41]).change == .steady)
    }

    @Test func differentConstantMonthsChange() {
        let row = MonthSummary.row(.restingHeartRate, current: Array(repeating: 52, count: 14), previous: Array(repeating: 55, count: 20))
        #expect(row.change == .changed(-3))
    }

    /// Constant months whose difference the card shows as 0 (0.0 bpm with its extra decimal, 0m of sleep).
    @Test(arguments: [(MonthSummary.Metric.restingHeartRate, 55.04, 55.0), (.sleep, 25_220, 25_200), (.hrv, 40.03, 40)])
    func changeShownAsZeroIsSteady(metric: MonthSummary.Metric, current: Double, previous: Double) {
        let row = MonthSummary.row(metric, current: Array(repeating: current, count: 20), previous: Array(repeating: previous, count: 20))
        #expect(row.change == .steady)
    }

    /// Constant months whose difference shows as the smallest non-zero value (0.1 with the extra decimal, 0.01 for
    /// VO₂ max, 1 minute of sleep, per week for exercise) change; just under half of it they're steady (#253).
    @Test(arguments: [(MonthSummary.Metric.steps, 8_000.0, 8_000.06, 8_000.049), (.exercise, 30, 30.01, 30.007),
                      (.restingHeartRate, 55, 55.06, 55.049), (.hrv, 40, 40.06, 40.049), (.sleep, 25_200, 25_230, 25_229),
                      (.vo2Max, 45, 45.006, 45.0049)])
    func smallestShownChange(metric: MonthSummary.Metric, previous: Double, shown: Double, underHalf: Double) {
        let before = Array(repeating: previous, count: 20)
        let row = MonthSummary.row(metric, current: Array(repeating: shown, count: 20), previous: before)
        guard case .changed(let difference) = row.change else {
            Issue.record("\(metric) \(shown) against \(previous) should change, got \(row.change)")
            return
        }
        #expect((difference / metric.resolution).rounded() == 1)
        #expect(MonthSummary.row(metric, current: Array(repeating: underHalf, count: 20), previous: before).change == .steady)
    }

    private func month(_ generator: inout SeededGenerator, mean: Double, spread: Double) -> [Double] {
        (0..<Int.random(in: 14...31, using: &generator)).map { _ in mean + Double.random(in: -spread...spread, using: &generator) }
    }

    @Test(arguments: MonthSummary.Metric.allCases)
    func identicalMonthsAreSteady(metric: MonthSummary.Metric) {
        var generator = SeededGenerator(state: 238)
        for _ in 0..<100 {
            let values = month(&generator, mean: Double.random(in: 10...10_000, using: &generator), spread: Double.random(in: 0...500, using: &generator))
            #expect(MonthSummary.row(metric, current: values, previous: values).change == .steady)
        }
    }

    /// Swapping the months flips only the sign, and the order of the daily values doesn't matter.
    @Test func swappedAndShuffledMonthsAgree() {
        var generator = SeededGenerator(state: 163)
        for _ in 0..<500 {
            let mean = Double.random(in: 5_000...10_000, using: &generator)
            let current = month(&generator, mean: mean + Double.random(in: -1_500...1_500, using: &generator), spread: 1_500)
            let previous = month(&generator, mean: mean, spread: 1_500)
            let row = MonthSummary.row(.steps, current: current, previous: previous)
            let swapped = MonthSummary.row(.steps, current: previous, previous: current)
            let shuffled = MonthSummary.row(.steps, current: current.shuffled(using: &generator), previous: previous.shuffled(using: &generator))
            switch (row.change, swapped.change, shuffled.change) {
            case (.changed(let a), .changed(let b), .changed(let c)):
                #expect(a == -b)
                #expect(abs(a - c) < 1e-6)
            default:
                #expect(row.change == .steady && swapped.change == .steady && shuffled.change == .steady, "\(current) \(previous)")
            }
        }
    }

    @Test(arguments: [(MonthSummary.Metric.steps, true as Bool?, 14), (.exercise, true, 14), (.restingHeartRate, false, 14), (.hrv, true, 14),
                      (.sleep, nil, 14), (.vo2Max, true, 2)])
    func metricDirectionAndMinimum(metric: MonthSummary.Metric, higherIsBetter: Bool?, minimumDays: Int) {
        #expect(metric.higherIsBetter == higherIsBetter)
        #expect(metric.minimumDays == minimumDays)
    }

    // load

    private let calendar = gregorian("America/New_York")

    private func load(month: Date, now: Date, _ value: @escaping @Sendable (QuantityMetric, DateComponents) -> Double?) async throws -> MonthSummary {
        try await MonthSummary.load(month: month, source: FixedMonthSource(calendar: calendar, now: now, value: value), calendar: calendar, now: now)
    }
    private func start(_ year: Int, _ month: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: 1))! }
    private func row(_ summary: MonthSummary, _ metric: MonthSummary.Metric) throws -> MonthSummary.Row {
        try #require(summary.rows.first { $0.metric == metric })
    }

    /// January 2027 against December 2026. Now is 2027-01-20 12:00, so 19 finished step days and 20 resting HR days.
    @Test func januaryComparesWithTheDecemberBefore() async throws {
        let now = Date(timeIntervalSinceReferenceDate: 822_157_200)
        let summary = try await load(month: now, now: now) { metric, day in
            switch metric {
            case .steps: day.month == 1 ? 10_000 : day.month == 12 && day.year == 2026 ? 8_000 : 1
            case .restingHeartRate: 55
            default: nil
            }
        }
        #expect(summary.month == start(2027, 1))
        let steps = try row(summary, .steps)
        #expect(steps.average == 10_000 && steps.previous == 8_000 && steps.days == 19 && steps.change == .changed(2_000))
        #expect(try row(summary, .restingHeartRate).days == 20)
    }

    /// On the 1st, today's steps and exercise are still adding up; today's resting heart rate is final.
    @Test func onTheFirstTodaysTotalsAreLeftOut() async throws {
        let now = Date(timeIntervalSinceReferenceDate: 823_179_600) // 2027-02-01 08:00
        let summary = try await load(month: now, now: now) { metric, _ in
            switch metric {
            case .steps: 9_000
            case .exerciseMinutes: 30
            case .restingHeartRate: 55
            default: nil
            }
        }
        #expect(try row(summary, .steps).days == 0)
        #expect(try row(summary, .steps).previous == 9_000)
        #expect(try row(summary, .exercise).days == 0)
        #expect(try row(summary, .exercise).previous == 210)
        #expect(try row(summary, .restingHeartRate).days == 1)
    }

    /// January viewed on 2027-02-10: February's values, the 1st included, aren't January's.
    @Test func nextMonthsFirstIsNotInTheMonth() async throws {
        let now = Date(timeIntervalSinceReferenceDate: 823_971_600)
        let summary = try await load(month: start(2027, 1), now: now) { metric, day in
            switch metric {
            case .restingHeartRate: day.month == 1 ? 60 : day.month == 2 ? 90 : 61
            case .steps: day.month == 2 && day.day == 1 ? 99_999 : 10_000
            default: nil
            }
        }
        let resting = try row(summary, .restingHeartRate)
        #expect(resting.average == 60 && resting.previous == 61 && resting.days == 31)
        let steps = try row(summary, .steps)
        #expect(steps.average == 10_000 && steps.days == 31)
    }

    @Test func monthsAfterNowHaveNoDays() async throws {
        let now = Date(timeIntervalSinceReferenceDate: 822_157_200) // 2027-01-20
        for month in [start(2027, 2), start(2027, 3), start(2028, 1)] {
            let summary = try await load(month: month, now: now) { _, _ in 50 }
            #expect(summary.month == month)
            #expect(summary.rows.allSatisfy { $0.days == 0 && $0.average == nil })
        }
    }

    @Test func februaryInALeapYearHasTwentyNineDays() async throws {
        let now = Date(timeIntervalSinceReferenceDate: 857_581_200) // 2028-03-05
        let summary = try await load(month: start(2028, 2), now: now) { metric, _ in
            metric == .restingHeartRate || metric == .steps ? 50 : nil
        }
        #expect(try row(summary, .restingHeartRate).days == 29)
        #expect(try row(summary, .steps).days == 29)
        #expect(try row(summary, .steps).previous == 50)
    }
}
