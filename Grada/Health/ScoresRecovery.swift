import Foundation

/// Morning recovery: each overnight input is checked against a published threshold, and the status counts
/// how many crossed it, like Health Status. No study has validated a formula that weighs these inputs into one
/// number (WHOOP's isn't published), so none is made up here.
nonisolated enum Recovery {
    struct Input {
        /// Overnight HRV (ms).
        var hrv: Double?
        /// Earlier nights, used as the baseline.
        var hrvHistory: [Double]
        /// Lowest heart rate while asleep, or Garmin's resting heart rate for its nights (`OvernightVitals.heartRate`).
        var restingHeartRate: Double?
        var restingHeartRateHistory: [Double]
        var asleep: TimeInterval?
        /// Sleeping respiratory rate; a rise above normal is an early sign of illness or fatigue.
        var respiratoryRate: Double? = nil
        var respiratoryRateHistory: [Double] = []
    }

    struct Result: Equatable {
        /// Good with no input off, Fair with one, Poor with two or more.
        let rating: DayRating
        /// Inputs measured with enough history to judge, and how many of them were within their threshold.
        let measured: Int
        let inRange: Int
        /// The first input that's off, e.g. "HRV below baseline", or "Close to your normal".
        let reason: String
    }

    /// How far one night must be from the baseline to count as off: a full SD. Le Meur et al. 2013's 0.5 × CV
    /// (reviewed by Buchheit 2014, which notes no fraction has been validated) applies to a 7-day average, as
    /// HRVStatus uses it; one night is noisier, and about 31% of ordinary nights fall past 0.5 SD by chance, against
    /// about 16% past 1 SD. Using 1 SD for a single night is Grada's choice. Recovery only flags the direction that
    /// signals fatigue.
    static let singleNightThresholdInSD = 1.0
    /// AASM/SRS consensus: adults up to 60 need at least 7 hours (Watson et al. 2015), and the NSF's 7–8 hours
    /// from 65 keeps the same minimum for older adults (Hirshkowitz et al. 2015, Sleep Health 1:40).
    static let minimumSleep = SleepNeed.baseline
    /// HRV is compared on a log scale, as in HRV research, because its spread grows with its size.
    /// 0.05 in log terms is about ±3 ms at 60 ms, the same floor as the HRV normal range.
    static let minimumLogHRVSD = 0.05

    /// One input against its threshold, for the detail screen.
    struct Check: Equatable {
        enum Kind { case hrv, restingHeartRate, sleep, breathing }

        let kind: Kind
        let value: Double
        /// The threshold: the lowest healthy value when `higherIsBetter`, otherwise the highest.
        let limit: Double
        let higherIsBetter: Bool
        /// How it's described when off, e.g. "HRV below baseline". "Baseline", not "normal": Health Status's normal range
        /// is wider and two-sided, so a reading can be in range there and still off here (#278).
        let reason: String

        var isOff: Bool { higherIsBetter ? value < limit : value > limit }

        var name: String {
            switch kind {
            case .hrv: String(localized: "HRV")
            case .restingHeartRate: String(localized: "Resting HR")
            case .sleep: String(localized: "Sleep")
            case .breathing: String(localized: "Breathing")
            }
        }
    }

    /// Each measured input against its threshold, in the order they're named. Nil while HRV and resting heart
    /// rate are both missing or still calibrating. A value of 0 or below is a source's "no reading", not a
    /// measurement: it's left out of the HRV, resting heart rate and breathing histories, and tonight's adds no
    /// check (#246).
    static func checks(_ input: Input) -> [Check]? {
        var checks: [Check] = []
        // A z-score of −1 on the log scale, back in ms.
        if let hrv = input.hrv, hrv > 0,
           let spread = Baseline.spread(history: input.hrvHistory.filter { $0 > 0 }.map(log), minimumSD: minimumLogHRVSD) {
            checks.append(Check(kind: .hrv, value: hrv, limit: exp(spread.mean - singleNightThresholdInSD * spread.sd),
                                higherIsBetter: true, reason: String(localized: "HRV below baseline")))
        }
        // The SD floor is 3 bpm, so a night must be at least 3 bpm above the mean to count: the same minimum
        // distance the Resting Heart Rate card's normal range uses.
        if let rhr = input.restingHeartRate, rhr > 0,
           let spread = Baseline.spread(history: input.restingHeartRateHistory.filter { $0 > 0 },
                                        minimumSD: QuantityMetric.restingHeartRate.minimumHalfWidth) {
            checks.append(Check(kind: .restingHeartRate, value: rhr, limit: spread.mean + singleNightThresholdInSD * spread.sd,
                                higherIsBetter: false, reason: String(localized: "Resting HR above baseline")))
        }
        guard !checks.isEmpty else { return nil }
        if let asleep = input.asleep {
            checks.append(Check(kind: .sleep, value: asleep, limit: minimumSleep, higherIsBetter: true, reason: String(localized: "Short sleep")))
        }
        // Breathing uses the same ±2 SD normal range as the Respiratory Rate card; only a rise counts.
        if let rate = input.respiratoryRate, rate > 0,
           let normal = Baseline.normalRange(history: input.respiratoryRateHistory.filter { $0 > 0 },
                                             minimumHalfWidth: QuantityMetric.respiratoryRate.minimumHalfWidth) {
            checks.append(Check(kind: .breathing, value: rate, limit: normal.upperBound, higherIsBetter: false,
                                reason: String(localized: "Breathing rate up")))
        }
        return checks
    }

    /// "2 more factors": inputs off besides the one named, with each language's plural (#287). Recovery's detail
    /// screen lists them all.
    static func moreFactors(_ count: Int) -> String {
        String(localized: "\(count) more factors", comment: "Recovery or Training Readiness: inputs off besides the one named, e.g. Short sleep · 2 more factors")
    }

    /// Nil while HRV and resting heart rate are both missing or still calibrating.
    static func status(_ input: Input) -> Result? {
        guard let checks = checks(input) else { return nil }
        let off = checks.filter(\.isOff)
        let reason = switch off.count {
        case 0: String(localized: "Close to your normal")
        case 1: off[0].reason
        // Says what the count is, so it doesn't read as a change to the score (#287).
        default: String(localized: "\(off[0].reason) · \(Recovery.moreFactors(off.count - 1))")
        }
        return Result(rating: DayRatings.healthStatus(outOfRange: off.count),
                      measured: checks.count, inRange: checks.count - off.count, reason: reason)
    }
}

/// The personal values scores are built on, as Settings shows them.
nonisolated struct HealthProfile: Equatable {
    enum MaxHeartRateSource: Equatable { case age, highestRecorded }

    var age: Int?
    var sex: BiologicalSex?
    var maxHeartRate: Double?
    var maxHeartRateSource: MaxHeartRateSource?
    /// 7-day average, the same one Resources uses.
    var restingHeartRate: Double?
    /// Without a sleep goal; the same one Sleep Need uses.
    var sleepNeed: TimeInterval?

    static func load(from source: HealthDataSource) async throws -> HealthProfile {
        let age = try await source.age()
        let highest = try await source.highestHeartRate(days: 365)
        let maxHeartRate = Resources.maxHeartRate(age: age, highestRecorded: highest)
        // With an age, the recorded value is the source only when it raised the formula's value (#241).
        let fromFormula = Resources.maxHeartRate(age: age, highestRecorded: nil)
        return HealthProfile(
            age: age,
            sex: try await source.biologicalSex(),
            maxHeartRate: maxHeartRate,
            maxHeartRateSource: maxHeartRate == nil ? nil : (maxHeartRate == fromFormula ? .age : .highestRecorded),
            restingHeartRate: Baseline.average(try await source.daily(.restingHeartRate, days: 8).compactMap(\.value)),
            sleepNeed: try await SnapshotBuilder(source: source).personalSleepNeed()
        )
    }
}

/// Estimated energy through the day, 0–100, from heart rate: sleep and rest charge it,
/// raised heart rate and workouts drain it. Garmin and Suunto use beat-to-beat HRV for this,
/// which iOS doesn't record all day, so this is an estimate.
nonisolated enum Resources {
    static let step: TimeInterval = 5 * 60

    // Every rate below is Grada's own estimate with no published basis (#69), chosen so that an ordinary
    // day balances: a full night charges about what 16 hours awake drain (#243).

    /// Charge per 5 minutes asleep, by stage. Nil is asleep without stage detail.
    private static func sleepCharge(_ stage: SleepStage?) -> Double {
        switch stage {
        case .deep: 1.3
        case .core, nil: 0.9
        case .rem: 0.7
        case .awake: 0
        }
    }

    /// Average charge per 5 minutes over `duration` of sleep without stage detail, from the night's stage totals:
    /// Garmin gives a night as one bed-to-wake period, though its stage totals are known. Awake time charges nothing.
    static func sleepCharge(_ night: SleepNight, over duration: TimeInterval) -> Double {
        guard duration > 0 else { return sleepCharge(nil) }
        let charge = night.stages.reduce(night.unspecified * sleepCharge(nil)) { $0 + $1.value * sleepCharge($1.key) }
        return min(charge / duration, sleepCharge(.deep))
    }

    /// Drain per 5 minutes awake: the normal cost of being up and about, about 4 an hour.
    private static let calmDrain = 0.33
    /// Charge per 5 minutes of calm daytime rest, like Garmin, with heart rate within `restShare` of heart rate
    /// reserve above resting. From `restShare` to `calmShare` the change moves linearly from this charge to
    /// `calmDrain`, so one beat per minute never flips rest into being awake (#247). The ramp is centred on the
    /// former 5% edge, so an ordinary day's balance (#243) is unchanged.
    private static let restCharge = 0.1
    private static let restShare = 0.02
    /// From this share of heart rate reserve being awake drains the full `calmDrain` (#247).
    private static let calmShare = 0.08
    /// From this share of heart rate reserve, while not in a workout, counts as stress or activity: where
    /// `DayIntensity` starts light, so ordinary sitting and standing stay calm.
    private static let raisedShare = DayIntensity.lowerBounds[0]
    /// Extra drain per 5 minutes for each unit of reserve share above `raisedShare`.
    private static let raisedDrain = 2.0
    /// Sleep charge factor by heart rate above resting: 1.2 at or below resting, down to 1 at resting + 5,
    /// 1 up to resting + 10, down to 0.5 at resting + 20 and 0.5 above. Linear between the points, so one
    /// beat per minute never jumps the charge (#247).
    private static func sleepHeartRateFactor(_ aboveResting: Double) -> Double {
        switch aboveResting {
        case ...0: 1.2
        case ..<5: 1.2 - 0.2 * aboveResting / 5
        case ...10: 1
        case ..<20: 1 - 0.5 * (aboveResting - 10) / 10
        default: 0.5
        }
    }
    /// Below this level every drain eases in proportion, so the level approaches 0 instead of sitting on it.
    private static let easingLevel = 20.0
    /// Heart rate is carried forward over gaps up to this long (watches sample every few minutes).
    private static let heartRateCarry: TimeInterval = 15 * 60

    /// What charged or drained the level during a step.
    enum Cause: CaseIterable {
        case sleep, rest, awake, raisedHeartRate, workout

        var title: String {
            switch self {
            case .sleep: String(localized: "Sleep")
            case .rest: String(localized: "Calm rest")
            case .awake: String(localized: "Being awake")
            case .raisedHeartRate: String(localized: "Raised heart rate")
            case .workout: String(localized: "Workouts")
            }
        }
    }

    /// One 5-minute step: the level at its start, and what changed it by the next step.
    struct Step: Equatable {
        let date: Date
        let level: Double
        let cause: Cause
        /// The change actually applied, after the level is held within 0–100.
        let change: Double
    }

    /// The level at the start of every 5-minute step from `interval.start` to `interval.end`,
    /// starting at `startLevel`. Start a few days back so the starting guess no longer matters.
    /// `unstagedCharges` gives, by period start, the charge per step of sleep without stage detail whose
    /// stage totals are known (`sleepCharge(_:over:)`); other such sleep charges the flat rate.
    static func timeline(
        interval: DateInterval,
        heartRate: [TimedValue],
        sleep: [SleepPeriod],
        unstagedCharges: [Date: Double] = [:],
        workouts: [DateInterval],
        restingHeartRate: Double,
        maxHeartRate: Double,
        startLevel: Double = 50
    ) -> [TimedValue] {
        steps(interval: interval, heartRate: heartRate, sleep: sleep, unstagedCharges: unstagedCharges, workouts: workouts,
              restingHeartRate: restingHeartRate, maxHeartRate: maxHeartRate, startLevel: startLevel)
            .map { TimedValue(date: $0.date, value: $0.level) }
    }

    /// How much each cause moved the level from `start` to the last step of `steps`. The amounts add up
    /// to the change between the two levels.
    static func contributions(_ steps: [Step], from start: Date) -> [Cause: Double] {
        var amounts: [Cause: Double] = [:]
        for step in steps.dropLast() where step.date >= start {
            amounts[step.cause, default: 0] += step.change
        }
        return amounts
    }

    /// The simulation behind `timeline`, step by step. Heart rate may come in any order (#248).
    /// Where sleep periods overlap, as merged sources give, the one deciding a step doesn't depend on their order
    /// (#248). Grada's choice: a period with a stage wins over one without, then the one that started latest, then,
    /// if they started together, the one that charges less.
    /// `startLevel` is held within 0–100 before the first step (#249). When max heart rate isn't above resting
    /// (0 being a source's "no data"), heart rate can't be placed on the reserve, so every step counts as one
    /// without a heart rate reading (#249).
    static func steps(
        interval: DateInterval,
        heartRate: [TimedValue],
        sleep: [SleepPeriod],
        unstagedCharges: [Date: Double] = [:],
        workouts: [DateInterval],
        restingHeartRate: Double,
        maxHeartRate: Double,
        startLevel: Double = 50
    ) -> [Step] {
        let heartRate = HeartRateZones.oldestFirst(heartRate)
        let hasReserve = maxHeartRate > restingHeartRate
        let reserve = max(maxHeartRate - restingHeartRate, 1)
        func periodCharge(_ period: SleepPeriod) -> Double {
            period.stage == nil ? unstagedCharges[period.start] ?? sleepCharge(nil) : sleepCharge(period.stage)
        }
        /// Whether `period` wins over `other` where they overlap (#248).
        func wins(_ period: SleepPeriod, over other: SleepPeriod) -> Bool {
            if (period.stage == nil) != (other.stage == nil) { return period.stage != nil }
            if period.start != other.start { return period.start > other.start }
            return periodCharge(period) < periodCharge(other)
        }
        var level = min(max(startLevel, 0), 100)
        var result: [Step] = []
        var heartRateIndex = 0
        var lastHeartRate: TimedValue?
        var time = interval.start

        while time <= interval.end {
            while heartRateIndex < heartRate.count, heartRate[heartRateIndex].date < time + step {
                lastHeartRate = heartRate[heartRateIndex]
                heartRateIndex += 1
            }
            let hr = lastHeartRate.flatMap { hasReserve && time.timeIntervalSince($0.date) <= heartRateCarry ? $0.value : nil }
            let middle = time + step / 2
            // One pass over the periods, as before (#248).
            var period: SleepPeriod?
            for candidate in sleep where candidate.start <= middle && middle < candidate.end {
                if period.map({ wins(candidate, over: $0) }) ?? true { period = candidate }
            }

            var change: Double
            let cause: Cause
            if let period {
                var charge = periodCharge(period)
                if let hr { charge *= sleepHeartRateFactor(hr - restingHeartRate) }
                (change, cause) = (charge, .sleep)
            } else if workouts.contains(where: { $0.contains(middle) }) {
                // Without heart rate, assume moderate effort.
                let intensity = hr.map { min(max(($0 - restingHeartRate) / reserve, 0), 1) } ?? 0.5
                (change, cause) = (-(calmDrain + 3 * pow(intensity, 1.5)), .workout)
            } else if let hr, (hr - restingHeartRate) / reserve >= raisedShare {
                // Continuous with the calm drain at `raisedShare`.
                let share = min((hr - restingHeartRate) / reserve, 1)
                (change, cause) = (-(calmDrain + raisedDrain * (share - raisedShare)), .raisedHeartRate)
            } else if let hr, (hr - restingHeartRate) / reserve < calmShare {
                // From the rest charge at `restShare` to the calm drain at `calmShare` (#247).
                let blend = min(max(((hr - restingHeartRate) / reserve - restShare) / (calmShare - restShare), 0), 1)
                change = restCharge - blend * (restCharge + calmDrain)
                cause = change > 0 ? .rest : .awake
            } else {
                (change, cause) = (-calmDrain, .awake)
            }
            if change < 0 { change *= min(1, level / easingLevel) }
            let next = min(max(level + change, 0), 100)
            result.append(Step(date: time, level: level, cause: cause, change: next - level))
            level = next
            time += step
        }
        return result
    }

    /// WHOOP's recovery bands (green from 67, yellow from 34), with no published basis; see #69.
    static func rating(_ level: Int) -> DayRating {
        switch level {
        case 67...: .good
        case 34...: .fair
        default: .poor
        }
    }

    /// How far a recorded maximum may raise the formula's value. Grada's choice: the formula misses some people
    /// by 10 bpm or more, but a wrist reading far above it is more likely an artefact, such as the watch locking
    /// onto running cadence, than a real maximum (#241).
    static let recordedAboveFormulaCap = 20.0

    /// 208 − 0.7 × age (Tanaka, Monahan & Seals 2001, a meta-analysis of 351 studies; 220 − age has no
    /// study behind it and underestimates older adults), raised to the highest heart rate on record when that
    /// is higher, by at most `recordedAboveFormulaCap` (#241). Without an age, the highest on record. A recorded
    /// value of 0 or below is a source's "no data", not a measurement, and counts as none (#249).
    static func maxHeartRate(age: Int?, highestRecorded: Double?) -> Double? {
        let highestRecorded = highestRecorded.flatMap { $0 > 0 ? $0 : nil }
        guard let age else { return highestRecorded }
        let formula = 208 - 0.7 * Double(age)
        guard let highestRecorded else { return formula }
        return min(max(formula, highestRecorded), formula + recordedAboveFormulaCap)
    }
}

/// Like Garmin HRV Status: the average overnight HRV of the last 7 nights against a personal baseline
/// from the nights before them.
nonisolated enum HRVStatus {
    enum State: Equatable {
        case balanced, unbalanced, low

        var word: String {
            switch self {
            case .balanced: String(localized: "hrv.balanced", defaultValue: "Balanced", comment: "HRV status: within the usual range")
            case .unbalanced: String(localized: "Unbalanced")
            case .low: String(localized: "Low")
            }
        }

        var rating: DayRating {
            switch self {
            case .balanced: .good
            case .unbalanced: .fair
            case .low: .poor
            }
        }
    }

    struct Result: Equatable {
        let average: Double
        let baseline: ClosedRange<Double>
        let state: State
    }

    static let window = 7
    /// Nights before the window that the baseline is built from.
    static let baselineNights = 60
    /// Garmin also needs about 3 weeks: 14 baseline nights plus a 7-night window.
    static let minimumBaselineNights = 14
    static let minimumWindowNights = 3
    /// The HRV-guided training method: the 7-day rolling average of ln(HRV) (Plews et al. 2012, Eur J Appl Physiol
    /// 112:3729) against the baseline mean ± a fraction of its spread. On the log scale one SD is about the
    /// coefficient of variation, so this is Le Meur et al. 2013's 0.5 × CV (Med Sci Sports Exerc 45:2061), and Low,
    /// a full SD below, is Plews et al.'s 1 × CV. Buchheit 2014 (Front Physiol 5:73) reviews both and notes no
    /// fraction has been validated.
    private static let smallestWorthwhileChangeInSD = 0.5
    private static let lowInSD = 1.0

    /// Status for the window ending at `end`, from overnight HRV per night (nil without a reading),
    /// oldest first. Nil while calibrating. `average` and `baseline` are in ms, back from the log scale.
    static func status(nights: [Double?], endingAt end: Int) -> Result? {
        let windowStart = end - window + 1
        guard windowStart >= 0, end < nights.count else { return nil }
        let recent = nights[windowStart...end].compactMap { $0 }.filter { $0 > 0 }.map(log)
        let history = nights[max(windowStart - baselineNights, 0)..<windowStart].compactMap { $0 }.filter { $0 > 0 }.map(log)
        guard recent.count >= minimumWindowNights, history.count >= minimumBaselineNights,
              let average = Baseline.average(recent), let mean = Baseline.average(history)
        else { return nil }

        let variance = history.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(history.count - 1)
        // Keeps a very steady history from flagging tiny changes; the same floor Recovery uses.
        let sd = max(variance.squareRoot(), Recovery.minimumLogHRVSD)
        let change = smallestWorthwhileChangeInSD * sd
        let state: State = if abs(average - mean) <= change {
            .balanced
        } else if average < mean - lowInSD * sd {
            .low
        } else {
            .unbalanced
        }
        return Result(average: exp(average), baseline: exp(mean - change)...exp(mean + change), state: state)
    }
}
