import Foundation
import SwiftData
import Testing
@testable import Grada

// Edge cases for Health Age, journal tag comparison and Month Summary (#244). Expectations come from the cited
// sources (Gompertz, Kodama, Zhang, Paluch, Cappuccio, Arem, FRIEND, NHANES, Student's t) or from what a reader of
// the card needs: finite values, no jumps for one more unit, no change shown as 0, order and side don't matter.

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

private func dayKey(_ date: Date, _ calendar: Calendar) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
}

/// The first 2026 daylight-saving change in `calendar`'s zone that moves clocks `forward` (or back), read from the
/// system time zone database and required to fall at midnight: 00:00 → 01:00 forward, 24:00 → 23:00 back (#254).
private func midnightChange(_ calendar: Calendar, forward: Bool) throws -> Date {
    let zone = calendar.timeZone
    var after = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
    var change: Date?
    while change == nil, let next = zone.nextDaylightSavingTimeTransition(after: after), calendar.component(.year, from: next) == 2026 {
        let gained = zone.daylightSavingTimeOffset(for: next) > zone.daylightSavingTimeOffset(for: next.addingTimeInterval(-1))
        if gained == forward { change = next }
        after = next
    }
    let found = try #require(change, "No 2026 change \(forward ? "forward" : "back") in \(zone.identifier)")
    let before = calendar.dateComponents([.day, .hour, .minute], from: found.addingTimeInterval(-60))
    let at = calendar.dateComponents([.day, .hour, .minute], from: found)
    try #require(before.hour == 23 && before.minute == 59, "\(before)")
    try #require(forward ? at.hour == 1 && at.minute == 0 && at.day != before.day : at.hour == 23 && at.minute == 0 && at.day == before.day,
                 "\(at)")
    return found
}

/// Noon on the day a `midnightChange` happens: the day that starts at 01:00, or the day with 23:00 twice.
private func midnightChangeDayNoon(_ calendar: Calendar, forward: Bool) throws -> Date {
    calendar.date(bySettingHour: 12, minute: 0, second: 0, of: try midnightChange(calendar, forward: forward))!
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
        #expect(HealthAge.impacts(noSex).map(\.name) == ["Steps"])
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
        #expect(impacts.map(\.name) == ["VO₂ Max", "Resting HR", "Steps", "Sleep", "Exercise"])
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

// MARK: - Tag effect and shared statistics

struct TagEffectEdgeTests {
    /// Student's t, two-sided 95%, for 1 to 120 degrees of freedom, to 4 decimals (as in published tables, e.g.
    /// t(31) = 2.0395, t(35) = 2.0301, t(40) = 2.0211, t(60) = 2.0003, t(120) = 1.9799).
    static let publishedT: [Double] = [
        12.7062, 4.3027, 3.1824, 2.7764, 2.5706, 2.4469, 2.3646, 2.3060, 2.2622, 2.2281,
        2.2010, 2.1788, 2.1604, 2.1448, 2.1314, 2.1199, 2.1098, 2.1009, 2.0930, 2.0860,
        2.0796, 2.0739, 2.0687, 2.0639, 2.0595, 2.0555, 2.0518, 2.0484, 2.0452, 2.0423,
        2.0395, 2.0369, 2.0345, 2.0322, 2.0301, 2.0281, 2.0262, 2.0244, 2.0227, 2.0211,
        2.0195, 2.0181, 2.0167, 2.0154, 2.0141, 2.0129, 2.0117, 2.0106, 2.0096, 2.0086,
        2.0076, 2.0066, 2.0057, 2.0049, 2.0040, 2.0032, 2.0025, 2.0017, 2.0010, 2.0003,
        1.9996, 1.9990, 1.9983, 1.9977, 1.9971, 1.9966, 1.9960, 1.9955, 1.9949, 1.9944,
        1.9939, 1.9935, 1.9930, 1.9925, 1.9921, 1.9917, 1.9913, 1.9908, 1.9905, 1.9901,
        1.9897, 1.9893, 1.9890, 1.9886, 1.9883, 1.9879, 1.9876, 1.9873, 1.9870, 1.9867,
        1.9864, 1.9861, 1.9858, 1.9855, 1.9853, 1.9850, 1.9847, 1.9845, 1.9842, 1.9840,
        1.9837, 1.9835, 1.9833, 1.9830, 1.9828, 1.9826, 1.9824, 1.9822, 1.9820, 1.9818,
        1.9816, 1.9814, 1.9812, 1.9810, 1.9808, 1.9806, 1.9804, 1.9803, 1.9801, 1.9799,
    ]

    @Test func standardDeviationNeedsTwoValuesAndConstantsHaveNone() throws {
        #expect(MonthSummary.standardDeviation([]) == nil)
        #expect(MonthSummary.standardDeviation([7, 7, 7, 7]) == 0)
        #expect(try #require(MonthSummary.standardDeviation(Array(repeating: 50.4, count: 5))) < 1e-12)
    }

    @Test(arguments: Array(zip(1...120, TagEffectEdgeTests.publishedT)))
    func criticalTMatchesPublishedTable(degrees: Int, published: Double) {
        #expect(abs(TagEffect.criticalT(Double(degrees)) - published) <= 0.002, "t(\(degrees))")
    }

    /// Fractional Welch degrees land between the neighbouring whole ones.
    @Test(arguments: [1.5, 8.9, 29.5, 30.5, 59.9])
    func fractionalDegreesLieBetweenTheirNeighbours(degrees: Double) {
        let t = TagEffect.criticalT(degrees)
        #expect(t <= TagEffect.criticalT(degrees.rounded(.down)) && t >= TagEffect.criticalT(degrees.rounded(.up)))
        #expect(t >= Self.publishedT[Int(degrees)] - 0.002, "At least t of the next whole degree")
    }

    /// Never produced by Welch's formula, but the value must still be usable.
    @Test(arguments: [0, 0.3, -5, -1e19, .infinity, .nan])
    func degenerateDegreesGiveAUsableValue(degrees: Double) {
        let t = TagEffect.criticalT(degrees)
        #expect(t.isFinite && t >= 1.95)
    }

    /// Past `Int.max` the whole-degree conversion would trap; such degrees use the normal value (#252).
    @Test func degreesBeyondIntMaxUseTheNormalValue() {
        #expect(TagEffect.criticalT(1e19) == 1.96)
    }

    @Test func criticalTNeverRises() {
        let values = stride(from: 1.0, through: 200, by: 0.25).map(TagEffect.criticalT)
        #expect(zip(values, values.dropFirst()).allSatisfy { $1 <= $0 })
    }

    @Test func welchNeedsTwoValuesASide() {
        #expect(TagEffect.welchHalfWidth([5], [1, 2, 3]) == nil)
        #expect(TagEffect.welchHalfWidth([1, 2, 3], [5]) == nil)
        #expect(TagEffect.welchHalfWidth([4, 4], [9, 9, 9]) == 0)
    }

    /// Each side's variance is 2.5, over 5 values 0.5, so the standard error is 1; Welch's degrees are
    /// 1² / (0.25/4 + 0.25/4) = 8, and t(8) = 2.306.
    @Test func welchOnTwoEquallySpreadSamples() throws {
        let halfWidth = try #require(TagEffect.welchHalfWidth([10, 11, 12, 13, 14], [30, 31, 32, 33, 34]))
        #expect(abs(halfWidth - 2.306) < 0.001)
    }

    /// With one side constant, Welch's degrees are the other side's count − 1: 4, t(4) = 2.776, standard error √0.5.
    @Test func welchWithOneConstantSide() throws {
        let halfWidth = try #require(TagEffect.welchHalfWidth([10, 11, 12, 13, 14], [5, 5, 5, 5, 5]))
        #expect(abs(halfWidth - 2.7764 * 0.5.squareRoot()) < 0.002)
    }

    private func sample(_ generator: inout SeededGenerator, count: ClosedRange<Int> = 2...40) -> [Double] {
        let mean = Double.random(in: 20...100, using: &generator), spread = Double.random(in: 0...20, using: &generator)
        return (0..<Int.random(in: count, using: &generator)).map { _ in mean + Double.random(in: -spread...spread, using: &generator) }
    }

    /// The half-width is a width: never negative, the same whichever sample comes first, and unchanged when both move.
    @Test func welchIsNonNegativeSymmetricAndShiftInvariant() throws {
        var generator = SeededGenerator(state: 161)
        for _ in 0..<500 {
            let (a, b) = (sample(&generator), sample(&generator))
            let width = try #require(TagEffect.welchHalfWidth(a, b))
            #expect(width >= 0)
            #expect(TagEffect.welchHalfWidth(b, a) == width)
            let shifted = try #require(TagEffect.welchHalfWidth(a.map { $0 + 1_000 }, b.map { $0 + 1_000 }))
            #expect(abs(shifted - width) <= 1e-6 * max(1, width), "\(a) \(b)")
        }
    }

    @Test func fourNightsAgainstFiveIsNotEnough() {
        let row = TagEffect.row(.hrv, with: [40, 41, 42, 43], without: [60, 61, 62, 63, 64])
        #expect(row == TagEffect.Row(metric: .hrv, with: nil, without: nil, nightsWith: 4, nightsWithout: 5, change: .notEnough))
        #expect(TagEffect.row(.hrv, with: [40, 41, 42, 43, 44], without: [60, 61, 62, 63, 64]).change == .changed(-20))
    }

    @Test func constantSamples() {
        #expect(TagEffect.row(.sleepingHeartRate, with: Array(repeating: 52, count: 5), without: Array(repeating: 52, count: 6)).change
            == .withinVariation)
        #expect(TagEffect.row(.hrv, with: Array(repeating: 45, count: 5), without: Array(repeating: 50, count: 5)).change
            == .changed(-5))
    }

    /// Samples without spread that differ by less than the card can show (under half of 1 ms, 1 bpm or 1 minute, which
    /// rounds to 0) aren't a change.
    @Test(arguments: [(TagEffect.Metric.hrv, 50.4, 50.0), (.sleepingHeartRate, 52.3, 52), (.sleep, 25_220, 25_200),
                      (.awake, 1_800, 1_820)])
    func differenceBelowTheResolutionIsNotAChange(metric: TagEffect.Metric, with: Double, without: Double) {
        let row = TagEffect.row(metric, with: Array(repeating: with, count: 5), without: Array(repeating: without, count: 5))
        #expect(row.change == .withinVariation)
    }

    /// Constant samples half a display unit apart show as 1 ms, 1 bpm or 1m and change; just under half they don't (#253).
    @Test(arguments: [(TagEffect.Metric.hrv, 50.0, 50.5, 50.49, "HRV ↑ 1 ms"), (.sleepingHeartRate, 52, 52.5, 52.49, "Sleeping HR ↑ 1 bpm"),
                      (.sleep, 25_200, 25_230, 25_229, "Sleep ↑ 1m"), (.awake, 1_800, 1_770, 1_771, "Awake ↓ 1m")])
    func smallestShownDifference(metric: TagEffect.Metric, without: Double, shown: Double, underHalf: Double, caption: String) {
        let untagged = Array(repeating: without, count: 5)
        let row = TagEffect.row(metric, with: Array(repeating: shown, count: 5), without: untagged)
        #expect(row.change == .changed(shown - without))
        #expect(TagEffect.caption([row]) == "Night after: \(caption)")
        #expect(TagEffect.row(metric, with: Array(repeating: underHalf, count: 5), without: untagged).change == .withinVariation)
    }

    /// Whole-bpm sleeping heart rates: 5 of 12 tagged nights at 51 and the rest at 50, against 40 nights at 50. The
    /// difference, 0.42 bpm, is past Welch's 2.201 × 0.149 = 0.33, but the card would show "↑ 0 bpm".
    @Test func changeShownAsZeroIsNotReported() {
        let row = TagEffect.row(.sleepingHeartRate, with: Array(repeating: 51, count: 5) + Array(repeating: 50, count: 7),
                                without: Array(repeating: 50, count: 40))
        let caption = TagEffect.caption([row])
        #expect(!caption.contains(" 0 bpm"), "\(caption)")
        let hrv = TagEffect.caption([TagEffect.row(.hrv, with: Array(repeating: 50.4, count: 5), without: Array(repeating: 50, count: 5))])
        #expect(!hrv.contains(" 0 ms"), "\(hrv)")
    }

    /// Swapping the sides only flips the sign: same verdict, same size.
    @Test func swappingSidesFlipsOnlyTheSign() {
        var generator = SeededGenerator(state: 103)
        for _ in 0..<500 {
            let (a, b) = (sample(&generator, count: 3...30), sample(&generator, count: 3...30))
            let (forward, backward) = (TagEffect.row(.hrv, with: a, without: b), TagEffect.row(.hrv, with: b, without: a))
            #expect(forward.with == backward.without && forward.without == backward.with)
            #expect(forward.nightsWith == backward.nightsWithout && forward.nightsWithout == backward.nightsWith)
            switch (forward.change, backward.change) {
            case (.changed(let there), .changed(let back)): #expect(there == -back)
            default: #expect(forward.change == backward.change, "\(a) \(b)")
            }
        }
    }

    // effects

    private let calendar = gregorian("America/New_York")
    /// 2026-06-15 12:00 in New York.
    private let now = Date(timeIntervalSinceReferenceDate: 803_232_000)
    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }
    private func key(_ offset: Int) -> String { dayKey(day(offset), calendar) }
    private func effects(_ logged: [String: Set<JournalTag>], _ nights: [Date: [TagEffect.Metric: Double]]) -> [JournalTag: [TagEffect.Row]] {
        TagEffect.effects(logged: logged, nights: nights, calendar: calendar, now: now)
    }
    private func hrvRow(_ logged: [String: Set<JournalTag>], _ nights: [Date: [TagEffect.Metric: Double]]) throws -> TagEffect.Row {
        try #require(effects(logged, nights)[.alcohol]?.first { $0.metric == .hrv })
    }

    /// A tag on day D is followed by the night that ends on D + 1: yesterday's tag by last night, today's by a
    /// night that hasn't happened.
    @Test func tagPairsWithTheNightAfter() throws {
        #expect(try hrvRow([key(-1): [.alcohol]], [day(0): [.hrv: 40]]).nightsWith == 1)
        #expect(try hrvRow([key(-1): [.alcohol]], [day(-1): [.hrv: 40]]).nightsWith == 0, "Not the night before")
        #expect(try hrvRow([key(0): [.alcohol]], [day(1): [.hrv: 40], day(0): [.hrv: 40]]).nightsWith == 0)
    }

    @Test func windowIsNinetyDays() throws {
        #expect(try hrvRow([key(-90): [.alcohol]], [day(-89): [.hrv: 40]]).nightsWith == 1)
        #expect(try hrvRow([key(-91): [.alcohol]], [day(-90): [.hrv: 40]]).nightsWith == 0)
    }

    @Test(arguments: [JournalTag.illness, .nightShift])
    func excludedTagLeavesTheDayOutOfBothSides(excluded: JournalTag) throws {
        let row = try hrvRow([key(-2): [.alcohol, excluded], key(-3): [excluded]], [day(-1): [.hrv: 40], day(-2): [.hrv: 60]])
        #expect(row.nightsWith == 0 && row.nightsWithout == 0)
    }

    @Test func journalingDecidesTheSide() throws {
        let nights: [Date: [TagEffect.Metric: Double]] = [day(0): [.hrv: 40], day(-1): [.hrv: 60]]
        let row = try hrvRow([key(-1): []], nights)
        #expect(row.nightsWith == 0 && row.nightsWithout == 1, "Journaled without tags counts as without; unjournaled on neither")
    }

    @Test func missingMetricDropsOnlyThatMetric() throws {
        let rows = try #require(effects([key(-1): [], key(-2): []], [day(0): [.hrv: 50], day(-1): [.hrv: 52, .sleepingHeartRate: 55]])[.alcohol])
        #expect(rows.map(\.nightsWithout) == [2, 1, 0, 0])
    }

    @Test func everyComparedTagHasItsRowsInOrder() {
        let result = effects([:], [:])
        #expect(Set(result.keys) == [.alcohol, .caffeine])
        #expect(result[.alcohol]?.map(\.metric) == [.hrv, .sleepingHeartRate, .sleep, .rem])
        #expect(result[.caffeine]?.map(\.metric) == [.sleep, .deep, .awake])
        #expect(result.values.joined().allSatisfy { $0.change == .notEnough && $0.nightsWith == 0 && $0.nightsWithout == 0 })
    }

    /// Twelve days from `firstNoon` (local noon): the first 6 journaled without alcohol (nights 60/61), the last 6
    /// with (nights 40/41), the last of them yesterday. Nights are keyed by the start of each calendar day.
    private func pairsAcrossTheChange(_ calendar: Calendar, firstNoon: Date) throws -> TagEffect.Row {
        var logged: [String: Set<JournalTag>] = [:]
        var nights: [Date: [TagEffect.Metric: Double]] = [:]
        for index in 0..<12 {
            let noon = firstNoon.addingTimeInterval(Double(index) * 86_400)
            let nightAfter = calendar.startOfDay(for: noon.addingTimeInterval(86_400))
            logged[dayKey(noon, calendar)] = index >= 6 ? [.alcohol] : []
            nights[nightAfter] = [.hrv: (index >= 6 ? 40 : 60) + Double(index % 2)]
        }
        let now = firstNoon.addingTimeInterval(12 * 86_400)
        return try #require(TagEffect.effects(logged: logged, nights: nights, calendar: calendar, now: now)[.alcohol]?.first)
    }

    /// New York: clocks forward on 2026-03-08 and back on 2026-11-01. Santiago: forward at midnight on 2026-09-06,
    /// so that day starts at 01:00.
    @Test(arguments: [("America/New_York", 793_731_600.0), ("America/New_York", 814_377_600), ("America/Santiago", 809_539_200)])
    func daysPairWithNightsAcrossDaylightSaving(zone: String, firstNoon: Double) throws {
        let row = try pairsAcrossTheChange(gregorian(zone), firstNoon: Date(timeIntervalSinceReferenceDate: firstNoon))
        #expect(row.nightsWith == 6, "\(row.nightsWith) nights with")
        #expect(row.nightsWithout == 6)
        #expect(row.with == 40.5, "\(String(describing: row.with))")
        #expect(row.without == 60.5)
    }

    /// Santiago's two 2026 changes, both at midnight: forward on 6 September (that day starts at 01:00), back at the
    /// end of 4 April (23:00 comes twice). Opened on the day of the change and the 3 days after, every day still
    /// pairs with its night (#254).
    @Test(arguments: [true, false])
    func daysPairWithNightsWhenOpenedAroundAMidnightChange(forward: Bool) throws {
        let calendar = gregorian("America/Santiago")
        let changeDayNoon = try midnightChangeDayNoon(calendar, forward: forward)
        for daysAfter in 0...3 {
            let firstNoon = changeDayNoon.addingTimeInterval(Double(daysAfter - 12) * 86_400)
            let row = try pairsAcrossTheChange(calendar, firstNoon: firstNoon)
            #expect(row.nightsWith == 6 && row.nightsWithout == 6, "\(daysAfter) days after: \(row.nightsWith) with, \(row.nightsWithout) without")
            #expect(row.with == 40.5 && row.without == 60.5, "\(daysAfter) days after")
        }
    }

    /// Swapping which journaled days have the tag swaps the sides and flips only the sign.
    @Test func swappingTaggedDaysFlipsOnlyTheSign() throws {
        var generator = SeededGenerator(state: 239)
        for _ in 0..<50 {
            var logged: [String: Set<JournalTag>] = [:], swapped: [String: Set<JournalTag>] = [:]
            var nights: [Date: [TagEffect.Metric: Double]] = [:]
            for offset in 1...60 {
                let drank = Bool.random(using: &generator)
                logged[key(-offset)] = drank ? [.alcohol] : []
                swapped[key(-offset)] = drank ? [] : [.alcohol]
                nights[day(-offset + 1)] = [.hrv: Double.random(in: 30...70, using: &generator) + (drank ? -8 : 0),
                                            .sleepingHeartRate: Double.random(in: 48...60, using: &generator)]
            }
            let forward = try #require(effects(logged, nights)[.alcohol]), backward = try #require(effects(swapped, nights)[.alcohol])
            for (there, back) in zip(forward, backward) {
                #expect(there.nightsWith == back.nightsWithout && there.with == back.without)
                switch (there.change, back.change) {
                case (.changed(let a), .changed(let b)): #expect(a == -b)
                default: #expect(there.change == back.change)
                }
            }
        }
    }

    // caption

    private func row(_ metric: TagEffect.Metric, _ change: TagEffect.Change, with: Int = 8, without: Int = 20) -> TagEffect.Row {
        TagEffect.Row(metric: metric, with: nil, without: nil, nightsWith: with, nightsWithout: without, change: change)
    }

    @Test func captionCountsLoggedDays() {
        #expect(TagEffect.caption([]) == "Night after: 0 of 5 days logged")
        #expect(TagEffect.caption([row(.hrv, .notEnough, with: 3), row(.rem, .notEnough, with: 1)]) == "Night after: 3 of 5 days logged")
        #expect(TagEffect.caption([row(.hrv, .notEnough, with: 5, without: 2)]) == "Night after: needs more nights to compare")
    }

    @Test func captionWithoutChanges() {
        #expect(TagEffect.caption([row(.hrv, .withinVariation), row(.sleep, .withinVariation), row(.rem, .notEnough)])
            == "Night after: no clear change")
    }

    @Test func captionListsChangesInOrderWithUnits() {
        let rows = [row(.sleepingHeartRate, .changed(2.6)), row(.sleep, .changed(3_900)), row(.deep, .changed(-2_700)),
                    row(.awake, .changed(600))]
        #expect(TagEffect.caption(rows) == "Night after: Sleeping HR ↑ 3 bpm · Sleep ↑ 1h 05m · Deep sleep ↓ 45m · Awake ↑ 10m")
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

// MARK: - Days stepped across a midnight daylight-saving change

/// Same defect as #254 outside the journal (#255): day lists, day loops, stored heart rate by day and goal weeks that
/// step from a day start that is 01:00.
struct MidnightDaylightSavingTests {
    /// A week of steps above the goal, ending the day before Santiago's change, raises the goal from the next week
    /// start. The calendar's week starts on the day the change starts (forward) or ends (back).
    @Test(arguments: [true, false])
    func goalWeekBeforeAMidnightChangeIsMeasured(forward: Bool) throws {
        var calendar = gregorian("America/Santiago")
        let change = try midnightChange(calendar, forward: forward)
        let boundary = calendar.startOfDay(for: change.addingTimeInterval(3_600))
        calendar.firstWeekday = calendar.component(.weekday, from: boundary)
        let boundaryNoon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: boundary)!
        let dayStart = { (offset: Int) in calendar.startOfDay(for: calendar.date(byAdding: .day, value: offset, to: boundaryNoon)!) }
        let history = GoalHistory([GoalEntry(metric: .steps, value: 8_000, effectiveFrom: dayStart(-7), reason: .preset)], calendar: calendar)
        let daily = Dictionary(uniqueKeysWithValues: (1...7).map { (dayStart(-$0), 9_000.0) })
        let adjustments = Goals.adjustments(.steps, history: history, daily: daily, today: boundaryNoon, calendar: calendar)
        #expect(adjustments == [GoalEntry(metric: .steps, value: 8_500, effectiveFrom: boundary, reason: .automatic)])
    }

    /// Lists of the last days, as the cards, stored data and trends build them, opened at the start, at noon and at
    /// the end of Santiago's change day and the 3 days after: each entry is its day's start, ending on the open day.
    @Test(arguments: [true, false])
    func lastDaysStartEachDayAroundAMidnightChange(forward: Bool) throws {
        let calendar = gregorian("America/Santiago")
        let changeDayNoon = try midnightChangeDayNoon(calendar, forward: forward)
        for daysAfter in 0...3 {
            let noon = changeDayNoon.addingTimeInterval(Double(daysAfter) * 86_400)
            let expected = (0..<10).reversed().map { dayStartFromNoon(-$0, noon, calendar) }
            for now in [calendar.startOfDay(for: noon), noon, dayStartFromNoon(1, noon, calendar).addingTimeInterval(-1)] {
                #expect(calendar.dayStarts(10, endingOn: now) == expected, "\(daysAfter) days after, at \(now)")
                var builder = SnapshotBuilder(source: SampleDataSource())
                builder.calendar = calendar
                builder.now = now
                #expect(builder.lastDays(10) == expected, "\(daysAfter) days after, at \(now)")
            }
        }
    }

    /// A past day's cards and trends end at the start of the next day: Santiago's forward change day runs 23 hours,
    /// its change back 25. Its distance from today counts every day, though from 01:00 each later midnight is less
    /// than whole days away, so the past day's series end on it rather than the day after.
    @Test(arguments: [true, false])
    func pastChangeDayEndsAtTheNextDayStart(forward: Bool) throws {
        let calendar = gregorian("America/Santiago")
        let changeDayNoon = try midnightChangeDayNoon(calendar, forward: forward)
        let start = calendar.startOfDay(for: changeDayNoon), end = dayStartFromNoon(1, changeDayNoon, calendar)
        #expect(end.timeIntervalSince(start) == (forward ? 23 : 25) * 3_600)
        for offset in -3...3 {
            #expect(calendar.days(from: start, to: dayStartFromNoon(offset, changeDayNoon, calendar)) == offset, "\(offset) days on")
            #expect(calendar.days(from: dayStartFromNoon(offset, changeDayNoon, calendar), to: start) == -offset, "\(offset) days on")
        }
        let todayNoon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
        let daysAgo = Int((todayNoon.timeIntervalSince(changeDayNoon) / 86_400).rounded())
        let past = try #require(PastDaySource.asOf(changeDayNoon, base: SampleDataSource(), calendar: calendar) as? PastDaySource)
        #expect(past.daysAgo == daysAgo)
        #expect(past.dayEnd == end)
        #expect(SnapshotBuilder.forDay(changeDayNoon, source: SampleDataSource(), calendar: calendar).now == end.addingTimeInterval(-1))
    }

    /// Heart rate by day across the change: the first source has the 2 days before it, the second every day. Each
    /// later day still comes from the second source instead of being dropped.
    @Test(arguments: [true, false])
    func storedHeartRateKeepsEachDayAroundAMidnightChange(forward: Bool) async throws {
        let calendar = gregorian("America/Santiago")
        let changeDayNoon = try midnightChangeDayNoon(calendar, forward: forward)
        let days = (-2...2).map { dayStartFromNoon($0, changeDayNoon, calendar) }
        let interval = DateInterval(start: days[0], end: dayStartFromNoon(3, changeDayNoon, calendar))
        #expect(calendar.dayStarts(in: interval) == days)

        let first = HeartRateSource(id: "first"), second = HeartRateSource(id: "second")
        first.values = days.prefix(2).map { TimedValue(date: $0.addingTimeInterval(10 * 3_600), value: 1) }
        second.values = days.map { TimedValue(date: $0.addingTimeInterval(10 * 3_600), value: 2) }
        let container = try ModelContainer(for: HomeCard.self, DaySummary.self, WorkoutRecord.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        var stored = StoredHealthData(container: container, sources: [first, second])
        stored.calendar = calendar
        let values = try await stored.heartRate(in: interval)
        #expect(values.map(\.value) == [1, 1, 2, 2, 2])
        #expect(values.map { calendar.startOfDay(for: $0.date) } == days)
    }

    /// Goals adjust on week starts. Set from the day before the week the change starts (forward) or ends (back)
    /// through 3 days after, a goal next adjusts on the first week start a full week on; with every day far above
    /// the goal, it rises on each week start before and after the change, whichever of the next 4 days it's opened.
    @Test(arguments: [true, false])
    func goalAdjustmentsStayOnWeekStartsAroundAMidnightChange(forward: Bool) throws {
        var calendar = gregorian("America/Santiago")
        let change = try midnightChange(calendar, forward: forward)
        let boundary = calendar.startOfDay(for: change.addingTimeInterval(3_600))
        calendar.firstWeekday = calendar.component(.weekday, from: boundary)
        let boundaryNoon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: boundary)!
        let day = { (offset: Int) in dayStartFromNoon(offset, boundaryNoon, calendar) }
        for offset in -1...3 {
            #expect(Goals.adjustmentDate(after: day(offset), calendar: calendar) == day(offset <= 0 ? 7 : 14), "set \(offset) days on")
        }

        let history = GoalHistory([GoalEntry(metric: .steps, value: 8_000, effectiveFrom: day(-14), reason: .preset)], calendar: calendar)
        let daily = Dictionary(uniqueKeysWithValues: (-21...17).map { (day($0), 50_000.0) })
        for daysAfter in 0...3 {
            let adjustments = Goals.adjustments(.steps, history: history, daily: daily, today: day(14 + daysAfter), calendar: calendar)
            #expect(adjustments.map(\.effectiveFrom) == [-7, 0, 7, 14].map(day), "opened \(daysAfter) days after")
        }
    }
}

/// Start of the day `offset` days from `noon`'s, found by elapsed time rather than calendar steps: noon plus whole
/// days of seconds stays within an hour of noon whatever the clock changes in between.
private func dayStartFromNoon(_ offset: Int, _ noon: Date, _ calendar: Calendar) -> Date {
    calendar.startOfDay(for: noon.addingTimeInterval(Double(offset) * 86_400))
}

/// A live source with fixed heart rate, to see which source each day's heart rate comes from.
private final class HeartRateSource: HealthSource {
    let id: String
    var values: [TimedValue] = []
    init(id: String) { self.id = id }
    var name: String { id }
    var isAvailable: Bool { true }
    func requestAuthorization() async throws {}
    func earliestSampleDate() async throws -> Date? { nil }
    func batch(for days: DateInterval) async throws -> HealthBatch { HealthBatch(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { values.filter { interval.contains($0.date) } }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { [] }
    func hourly(_ metric: QuantityMetric, in interval: DateInterval) async throws -> [TimedValue] { [] }
    func workoutDetail(_ summary: WorkoutSummary) async throws -> WorkoutDetail { WorkoutDetail() }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
    func age() -> Int? { nil }
    func biologicalSex() -> BiologicalSex? { nil }
}
