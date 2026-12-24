import Foundation

/// Health age: the user's age plus, for each input, the years of aging that carry the same all-cause mortality
/// risk. Each input's risk ratio comes from a meta-analysis or pooled cohort, against a published reference for
/// the user's age and sex, and turns into years through the Gompertz law: adult mortality doubles about every
/// 8 years (Finch et al. 1990), so years = 8 × log₂(risk ratio). The studies adjusted for different things and the
/// inputs overlap (fit people also walk more), so the sum somewhat overstates the total.
public nonisolated enum HealthAge {
    public struct Input: Sendable {
        var age: Int
        /// Needed for the VO₂ max and resting heart rate norms; without it those two are left out.
        var sex: BiologicalSex? = nil
        var sleepHours: Double?
        var dailySteps: Double?
        var restingHeartRate: Double?
        var vo2Max: Double?
        /// Apple exercise minutes: moderate effort or more.
        var exerciseMinutesPerWeek: Double?

        public init(age: Int, sex: BiologicalSex? = nil, sleepHours: Double? = nil, dailySteps: Double? = nil,
                    restingHeartRate: Double? = nil, vo2Max: Double? = nil, exerciseMinutesPerWeek: Double? = nil) {
            self.age = age
            self.sex = sex
            self.sleepHours = sleepHours
            self.dailySteps = dailySteps
            self.restingHeartRate = restingHeartRate
            self.vo2Max = vo2Max
            self.exerciseMinutesPerWeek = exerciseMinutesPerWeek
        }
    }

    public struct Impact: Equatable, Sendable {
        public enum Kind: Sendable { case vo2Max, restingHeartRate, steps, sleep, exercise }

        public let kind: Kind
        /// Positive adds years, negative takes them away.
        public let years: Double
    }

    /// Fewer inputs than this and the age would rest on too little.
    public static let minimumInputs = 3
    /// Each input is averaged over the last 30 days.
    public static let windowDays = 30
    /// Gompertz mortality doubling time for adults (Finch et al. 1990).
    static let mortalityDoublingYears = 8.0

    /// Years of aging with the same change in mortality risk.
    static func years(riskRatio: Double) -> Double {
        mortalityDoublingYears * log2(riskRatio)
    }

    public static func impacts(_ input: Input) -> [Impact] {
        var impacts: [Impact] = []
        if let vo2 = input.vo2Max, let sex = input.sex {
            // Kodama et al. 2009 (JAMA 301:2024): RR 0.87 per 1 MET (3.5 ml/kg·min) higher fitness.
            let mets = (vo2 - expectedVO2Max(age: input.age, sex: sex)) / 3.5
            impacts.append(Impact(kind: .vo2Max, years: mets * years(riskRatio: 0.87)))
        }
        if let rhr = input.restingHeartRate, let sex = input.sex {
            // Zhang et al. 2016 (CMAJ 188:E53): RR 1.09 per 10 bpm higher.
            let tens = (rhr - expectedRestingHeartRate(age: input.age, sex: sex)) / 10
            impacts.append(Impact(kind: .restingHeartRate, years: tens * years(riskRatio: 1.09)))
        }
        if let steps = input.dailySteps {
            let ratio = stepsRisk(steps) / referenceStepsRisk(age: input.age)
            impacts.append(Impact(kind: .steps, years: years(riskRatio: ratio)))
        }
        if let hours = input.sleepHours {
            impacts.append(Impact(kind: .sleep, years: years(riskRatio: sleepRisk(hours, age: input.age))))
        }
        if let minutes = input.exerciseMinutesPerWeek {
            impacts.append(Impact(kind: .exercise, years: years(riskRatio: exerciseRisk(minutes))))
        }
        return impacts
    }

    public static func age(_ input: Input) -> Double? {
        let impacts = impacts(input)
        guard impacts.count >= minimumInputs else { return nil }
        return Double(input.age) + impacts.reduce(0) { $0 + $1.years }
    }

    /// Exercise minutes per day, with 0 on a day the watch was worn but logged none: Apple Health keeps no exercise
    /// samples then, so the day reads as missing (#235). Worn means a resting heart rate above 0 or at least one
    /// stand hour, which only a worn watch records; a resting heart rate of 0 is a source's "no data" (#249). Steps
    /// don't count, as the iPhone records them on its own. Other days stay nil: a day without the watch isn't a day
    /// without exercise (#173).
    public static func exerciseDays(_ exercise: [DayValue], restingHeartRate: [DayValue], standHours: [DayValue]) -> [DayValue] {
        let worn = Set(restingHeartRate.filter { ($0.value ?? 0) > 0 }.map(\.day) + standHours.filter { ($0.value ?? 0) > 0 }.map(\.day))
        return exercise.map { DayValue(day: $0.day, value: $0.value ?? (worn.contains($0.day) ? 0 : nil)) }
    }

    /// Median measured VO₂ max (ml/kg·min) for the age and sex: the 50th percentiles of the FRIEND registry's
    /// treadmill tests (Kaminsky et al. 2015, Mayo Clin Proc 90:1515, Table 3). Each decade's median is placed at
    /// its midpoint (25, 35, … 75) and interpolated linearly between them, Grada's choice so the reference doesn't
    /// drop in one step on a decade birthday; under 25 uses the 20s, 75 and over the 70s.
    static func expectedVO2Max(age: Int, sex: BiologicalSex) -> Double {
        let clamped = min(max(age, 25), 75)
        let lower = (clamped - 5) / 10 * 10 + 5
        let upper = min(lower + 10, 75)
        let low = VO2MaxZones.bounds(age: lower, sex: sex)[1]
        let high = VO2MaxZones.bounds(age: upper, sex: sex)[1]
        return low + (high - low) * Double(clamped - lower) / 10
    }

    /// Median resting pulse for the age and sex in NHANES 1999–2008 (Ostchega et al. 2011, NHSR 41, Tables 2 and 3):
    /// ages 20–39, 40–59, 60–79 and 80+. That pulse was taken seated after 4 minutes' rest; Apple's resting heart
    /// rate is usually a little lower, which errs toward a younger health age.
    static func expectedRestingHeartRate(age: Int, sex: BiologicalSex) -> Double {
        let row = min(max(age / 20 - 1, 0), 3)
        return sex == .male ? [69.0, 68, 67, 68][row] : [74.0, 71, 70, 71][row]
    }

    /// Mortality risk against the lowest quartile, from Paluch et al. 2022 (Lancet Public Health 7:e219): quartile
    /// medians of 3553, 5801, 7842 and 10 901 steps had HRs of 1, 0.60, 0.55 and 0.47. Between medians the
    /// log-risk is interpolated; beyond them it stays flat. The reference is `referenceStepsRisk(age:)`.
    static func stepsRisk(_ steps: Double) -> Double {
        interpolatedRisk(steps, [(3_553, 1), (5_801, 0.60), (7_842, 0.55), (10_901, 0.47)])
    }

    /// Risk of the reference steps for the age. Paluch et al. 2022 report the median of the cohorts' median steps
    /// for under-60s (7803) and 60 and over (5649). Grada's choice: the reference's log-risk moves linearly in age
    /// from 7803 steps' at 55 to 5649 steps' at 65, so no birthday changes it in one step (#251).
    static func referenceStepsRisk(age: Int) -> Double {
        let (younger, older) = (stepsRisk(7_803), stepsRisk(5_649))
        guard age > 55 else { return younger }
        guard age < 65 else { return older }
        return exp(log(younger) + Double(age - 55) / 10 * (log(older) - log(younger)))
    }

    /// Cappuccio et al. 2010 (Sleep 33:585): RR 1.12 for short and 1.30 for long sleep against the studies'
    /// reference, mostly 7 or 7–8 hours. The meta-analysis gives one pooled ratio per side, and its studies drew the
    /// lines differently (short from ≤4 to <7 hours, long mostly ≥9), from self-report, which runs longer than
    /// tracked sleep. So sleep inside `sleepRange(age:)` adds nothing; the log-risk ramps over the hour past each
    /// end, then stays flat, Grada's choice so a minute across a boundary doesn't move the result by years.
    static func sleepRisk(_ hours: Double, age: Int) -> Double {
        let range = sleepRange(age: age)
        let (low, high) = (range.lowerBound / 3600, range.upperBound / 3600)
        let (outside, risk) = hours < low ? (low - hours, 1.12) : (max(hours - high, 0), 1.30)
        return exp(min(outside, 1) * log(risk))
    }

    /// Sleep that adds nothing to Health Age: the NSF's 7–9 hours, 7–8 from 65 (Hirshkowitz et al. 2015). Grada's
    /// choice: the top falls linearly from 9 hours at 60 to 8 at 70, centred on the NSF's 65, so the 65th birthday
    /// doesn't turn a night into long sleep in one step (#251). `SleepNeed.range` keeps the NSF's step.
    static func sleepRange(age: Int) -> ClosedRange<TimeInterval> {
        SleepNeed.baseline...(9 - Double(min(max(age, 60), 70) - 60) / 10) * 3600
    }

    /// Arem et al. 2015 (JAMA Intern Med 175:959), as multiples of the 150-minute guideline against none:
    /// below it HR 0.80, 1–2× 0.69, 2–3× 0.63, 3–5× 0.61, 5–10× 0.61. Each HR sits at the middle of its category
    /// (75, 225, 375 and 975 minutes a week) and the log-risk is interpolated between them, Grada's choice so one
    /// more minute doesn't move the result by years (#251). The study's top category, 10× and up (HR 0.69), had few
    /// people and a wide interval and showed no harm, so Grada's choice is to keep 0.61 from 975 minutes on rather
    /// than read more exercise as older. Returned against the interpolated risk at 150 minutes, so meeting the
    /// guideline adds nothing. Exercise minutes stand in for the study's moderate-intensity minutes.
    static func exerciseRisk(_ minutesPerWeek: Double) -> Double {
        let points: [(amount: Double, risk: Double)] = [(0, 1), (75, 0.80), (225, 0.69), (375, 0.63), (975, 0.61)]
        return interpolatedRisk(minutesPerWeek, points) / interpolatedRisk(150, points)
    }

    /// Risk whose log is interpolated linearly between points sorted by amount, flat beyond the first and last.
    private static func interpolatedRisk(_ amount: Double, _ points: [(amount: Double, risk: Double)]) -> Double {
        guard amount > points[0].amount else { return points[0].risk }
        guard let upper = points.firstIndex(where: { $0.amount >= amount }) else { return points[points.count - 1].risk }
        let (low, high) = (points[upper - 1], points[upper])
        let share = (amount - low.amount) / (high.amount - low.amount)
        return exp(log(low.risk) + share * (log(high.risk) - log(low.risk)))
    }
}
