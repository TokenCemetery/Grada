import Foundation

/// How much sleep the user needs, and the debt from nights short of it. The need is the user's sleep goal, or
/// what they sleep on free nights, kept within the NSF's adult range (Hirshkowitz et al. 2015). Until there
/// are enough free nights it is the AASM/SRS adult minimum of 7 hours (Watson et al. 2015). The need itself
/// stays the same each night; debt only moves tonight's bedtime earlier, through `payback`.
public nonisolated enum SleepNeed {
    public static let baseline: TimeInterval = 7 * 3600
    /// Days looked back on for free nights: 4 weeks hold 8. Grada's choice.
    public static let learningDays = 28
    /// Free nights needed before they replace the baseline. Grada's choice.
    public static let minimumFreeNights = 4

    /// The NSF's recommended sleep for adults: 7–9 hours, 7–8 from 65.
    static func range(age: Int?) -> ClosedRange<TimeInterval> {
        baseline...TimeInterval((age ?? 0) >= 65 ? 8 * 3600 : 9 * 3600)
    }

    /// The median sleep of free nights, those before a weekend day, when no alarm cuts sleep short; the MCTQ
    /// reads free days the same way (Roenneberg et al. 2003). They also hold catch-up sleep, so the estimate
    /// can run high; the NSF range caps it.
    /// `fallback` is used until there are enough free nights.
    public static func personal(freeNights: [TimeInterval], age: Int?, fallback: TimeInterval = baseline) -> TimeInterval {
        guard freeNights.count >= minimumFreeNights, let median = Bedtime.median(freeNights) else { return fallback }
        let range = range(age: age)
        return min(max(median, range.lowerBound), range.upperBound)
    }
    /// Van Dongen et al. 2003 saw deficits keep building over 14 nights of short sleep.
    public static let debtNights = 14
    /// Debt below this is neither shown nor paid back. Grada's choice.
    public static let minimumDebt: TimeInterval = 5 * 60
    /// The most extra sleep planned for one night. Grada's choice; no study sets a payback rate.
    static let maximumNightlyPayback: TimeInterval = 3600

    /// Extra sleep tonight toward the debt: at most `maximumNightlyPayback`, and never past the top of the NSF range.
    /// Kitamura et al. 2016 needed about four nights of longer sleep to recover an hour of debt, and Banks et al. 2010
    /// found one long night too little, so it's spread over nights. It comes from going to bed earlier, since
    /// sleeping in at weekends didn't undo the harm of short weeknights (Depner et al. 2019).
    public static func payback(debt: TimeInterval, need: TimeInterval, age: Int?) -> TimeInterval {
        guard debt >= minimumDebt else { return 0 }
        return max(0, min(debt, maximumNightlyPayback, range(age: age).upperBound - need))
    }

    /// How far each night fell short of its need, oldest first; nights without data count nothing.
    public static func shortfalls(asleep: [TimeInterval?], need: [TimeInterval]) -> [TimeInterval] {
        zip(asleep, need).map { night, need in night.map { max(need - $0, 0) } ?? 0 }
    }

    /// Debt after each night, oldest first: the shortfalls of the last `debtNights` nights. A long night doesn't
    /// cancel earlier ones: no paper gives a payback rate, and Kitamura et al. 2016 found an hour of debt took
    /// four days of extended sleep to recover.
    public static func debt(shortfalls: [TimeInterval]) -> [TimeInterval] {
        shortfalls.indices.map { shortfalls[max($0 - debtNights + 1, 0)...$0].reduce(0, +) }
    }
}

/// The Sleep Regularity Index (Phillips et al. 2017, Sci Rep 7:3216): the chance of being in the same state,
/// asleep or awake, at two moments 24 hours apart, scaled so identical days score 100 and random ones 0 (it can
/// fall below 0). Only pairs where both moments have data count. In UK Biobank, more regular sleepers had 20–48%
/// lower all-cause mortality than the least regular fifth (Windred et al. 2024, Sleep 47:zsad253).
public nonisolated enum SleepConsistency {
    /// One week, as Windred et al. scored it; Phillips et al. also used whole weeks.
    public static let days = 7
    /// Days with a sleep record needed in the week. Grada's own data-sufficiency rule; the papers don't give one.
    public static let minimumDays = 5
    /// UK Biobank (Windred et al. 2024): median 81.0, interquartile range 73.8–86.3.
    public static let populationMedian = 81.0
    public static let populationLowerQuartile = 73.8

    private static let minutesPerDay = 24 * 60

    /// The index over `days` 24-hour blocks from `start`, from minute-by-minute sleep state. A block without any
    /// sleep record is missing (the watch was off), as is every minute from `until` on. Nil with too few days.
    public static func index(sleep: [SleepPeriod], start: Date, days: Int = days, until: Date = .distantFuture) -> Double? {
        let total = days * minutesPerDay
        var asleep = [Bool](repeating: false, count: total)
        var measured = [Bool](repeating: false, count: days)
        for period in sleep where period.stage != .awake {
            let first = max(Int((period.start.timeIntervalSince(start) / 60).rounded(.down)), 0)
            let last = min(Int((period.end.timeIntervalSince(start) / 60).rounded(.up)), total)
            guard first < last else { continue }
            for minute in first..<last { asleep[minute] = true }
            for block in (first / minutesPerDay)...((last - 1) / minutesPerDay) { measured[block] = true }
        }
        guard measured.filter({ $0 }).count >= minimumDays else { return nil }

        let available = min(total, max(Int(until.timeIntervalSince(start) / 60), 0))
        var same = 0, pairs = 0
        for minute in 0..<max(available - minutesPerDay, 0) {
            let block = minute / minutesPerDay
            guard measured[block], measured[block + 1] else { continue }
            pairs += 1
            if asleep[minute] == asleep[minute + minutesPerDay] { same += 1 }
        }
        guard pairs > 0 else { return nil }
        return 200 * Double(same) / Double(pairs) - 100
    }

    /// Against UK Biobank adults: Good from the median, Fair from the lower quartile, Poor below it.
    public static func rating(_ index: Double) -> DayRating {
        if index >= populationMedian { return .good }
        return index >= populationLowerQuartile ? .fair : .poor
    }
}

/// A 0–100 sleep score in three parts with the weights Apple publishes for its own: 50 points for duration, 30 for
/// falling asleep on time and 20 for time awake (Apple Watch User Guide). Every part follows one rule: full points up to
/// the limit a study calls good, none from the limit it calls not good, and a straight line between, which is Grada's
/// choice. Duration: the National Sleep Foundation (Hirshkowitz et al. 2015, Sleep Health 1:233, Fig. 1). Time awake:
/// the same foundation (Ohayon et al. 2017, Sleep Health 3:6, Fig. 4). No study has tested the total (#344).
/// Left out: sleep stages, where the panel agreed on few limits and watches differ; awakenings, which mostly repeat time
/// awake; latency, as Apple Health doesn't reliably record time in bed before sleep; and efficiency, which without
/// latency only restates time awake (#234).
public nonisolated enum SleepScore {
    /// One night's continuity, from its first to its last minute asleep.
    public struct Quality: Equatable, Sendable {
        let asleep: TimeInterval
        /// Time awake between falling asleep and the final wake-up (WASO), gaps in the record included.
        let wakeAfterOnset: TimeInterval
    }

    /// What cost points.
    public enum Loss: Sendable { case shortSleep, longSleep, lateBedtime, timeAwake }

    public struct Result: Equatable, Sendable {
        public let score: Int
        /// What cost the most points; nil at 100.
        public let mainLoss: Loss?

        /// The levels Apple publishes for its own sleep score: High from 81 and OK from 61.
        public var rating: DayRating {
            if score >= 81 { return .good }
            return score >= 61 ? .fair : .poor
        }
    }

    private static let durationWeight = 50.0, bedtimeWeight = 30.0, timeAwakeWeight = 20.0

    /// Days whose sleep starts make the usual one: Apple's 13.
    public static let bedtimeDays = 13
    /// Nights needed among them; with fewer, the other parts count for the whole score. Grada's choice.
    static let minimumBedtimes = 5

    /// The share of points kept: all at `good`, none at `notGood`.
    private static func share(_ value: Double, good: Double, notGood: Double) -> Double {
        min(max((notGood - value) / (notGood - good), 0), 1)
    }

    /// 7–9 hours are recommended, and under 6 or over 10 aren't. To 25 the upper limit is 11; from 65, 7–8 hours are
    /// recommended, and under 5 or over 9 aren't. These are adults' hours; the report's longer ones for children and
    /// teenagers aren't used.
    static func durationShare(_ asleep: TimeInterval, age: Int?) -> Double {
        let hours = asleep / 3600, age = age ?? 40
        let (good, limits): (ClosedRange<Double>, ClosedRange<Double>) =
            age >= 65 ? (7...8, 5...9) : (7...9, 6...(age <= 25 ? 11 : 10))
        return hours < good.lowerBound ? share(hours, good: good.lowerBound, notGood: limits.lowerBound)
            : share(hours, good: good.upperBound, notGood: limits.upperBound)
    }

    /// Up to 30 minutes later than usual is on time, and 90 or more isn't; earlier costs nothing. The limits are those of
    /// Huang et al. 2020 (J Am Coll Cardiol) for the standard deviation of the start of sleep over a week. Using them for
    /// one night, and only for late ones, is Grada's choice.
    static func bedtimeShare(delay: TimeInterval) -> Double {
        share(delay / 60, good: 30, notGood: 90)
    }

    /// Up to 20 minutes awake is good and 41 or more isn't. From 65 up to 30 is good and the panel agreed on no upper
    /// limit, so half the points stay; reaching half at 60 minutes is Grada's choice.
    static func timeAwakeShare(_ awake: TimeInterval, age: Int?) -> Double {
        let minutes = awake / 60
        guard (age ?? 0) >= 65 else { return share(minutes, good: 20, notGood: 41) }
        return max(share(minutes, good: 30, notGood: 90), 0.5)
    }

    /// How much later than usual sleep started; negative when earlier. `start` and `previous`, the starts on the last
    /// `bedtimeDays` days, count from their wake day's midnight. The usual start is the median, so one odd night doesn't
    /// move it. Nil with too few nights.
    static func bedtimeDelay(start: TimeInterval, previous: [TimeInterval]) -> TimeInterval? {
        guard previous.count >= minimumBedtimes, let usual = Bedtime.median(previous) else { return nil }
        return start - usual
    }

    /// Continuity of one night from its periods. Nil without stage detail: sources that record only "asleep"
    /// don't record waking either, so the night would look unbroken. In a night with staged sleep, unstaged
    /// periods count as asleep too (#245).
    public static func quality(_ periods: [SleepPeriod]) -> Quality? {
        guard periods.contains(where: { $0.stage != .awake && $0.stage != nil }) else { return nil }
        let asleep = periods.filter { $0.stage != .awake }.sorted { $0.start < $1.start }
        // Merge overlapping stretches so a gap between them is time awake or off the wrist.
        var merged: [(start: Date, end: Date)] = []
        for period in asleep {
            if let last = merged.last, period.start <= last.end {
                merged[merged.count - 1].end = max(last.end, period.end)
            } else {
                merged.append((period.start, period.end))
            }
        }
        let gaps = zip(merged, merged.dropFirst()).map { $1.start.timeIntervalSince($0.end) }
        return Quality(asleep: merged.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) },
                       wakeAfterOnset: gaps.reduce(0, +))
    }

    /// Continuity from a night's stage totals, for sources with no stage timeline, such as Garmin's API (#100):
    /// its awake total is the time awake after onset. Nil without stages, as for periods; with them, unspecified
    /// sleep counts as asleep too, so asleep is the night's `asleep` (#245).
    public static func quality(_ night: SleepNight) -> Quality? {
        let staged = [SleepStage.deep, .core, .rem].reduce(0) { $0 + (night.stages[$1] ?? 0) }
        guard staged > 0 else { return nil }
        return Quality(asleep: night.asleep, wakeAfterOnset: night.stages[.awake] ?? 0)
    }

    /// Nil without stage detail. Without a usual bedtime yet, the other two parts are scaled to 100.
    static func score(quality: Quality?, bedtimeDelay: TimeInterval?, age: Int?) -> Result? {
        guard let quality else { return nil }
        var parts: [(weight: Double, share: Double, loss: Loss)] = [
            (durationWeight, durationShare(quality.asleep, age: age), quality.asleep < SleepNeed.baseline ? .shortSleep : .longSleep),
        ]
        if let bedtimeDelay { parts.append((bedtimeWeight, bedtimeShare(delay: bedtimeDelay), .lateBedtime)) }
        parts.append((timeAwakeWeight, timeAwakeShare(quality.wakeAfterOnset, age: age), .timeAwake))

        let points = parts.reduce(0) { $0 + $1.weight * $1.share }, possible = parts.reduce(0) { $0 + $1.weight }
        let score = Int((100 * points / possible).rounded())
        var worst = parts[0]
        for part in parts where part.weight * (1 - part.share) > worst.weight * (1 - worst.share) { worst = part }
        return Result(score: score, mainLoss: score == 100 ? nil : worst.loss)
    }
}
