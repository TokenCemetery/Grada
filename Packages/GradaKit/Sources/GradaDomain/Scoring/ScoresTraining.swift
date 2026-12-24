import Foundation

/// VO₂ max fitness zones by age and sex, from the FRIEND registry's measured treadmill VO₂ max (Kaminsky et al.
/// 2015, Mayo Clin Proc 90:1515, Table 3): Poor below the 25th percentile, Fair from it, Good from the 50th,
/// Excellent from the 75th and Superior from the 90th.
public nonisolated enum VO2MaxZones {
    public enum Zone: Int, CaseIterable, Sendable {
        case poor, fair, good, excellent, superior

        public var rating: DayRating {
            switch self {
            case .poor: .poor
            case .fair: .fair
            case .good, .excellent, .superior: .good
            }
        }
    }

    /// Lower bounds of Fair, Good, Excellent and Superior in ml/kg·min: the 25th, 50th, 75th and 90th percentiles.
    /// FRIEND covers ages 20–79, so younger adults use the 20s and older ones the 70s.
    public static func bounds(age: Int, sex: BiologicalSex) -> [Double] {
        let row = min(max(age / 10 - 2, 0), 5)
        return sex == .male ? men[row] : women[row]
    }

    public static func zone(_ value: Double, bounds: [Double]) -> Zone {
        Zone(rawValue: bounds.filter { value >= $0 }.count) ?? .superior
    }

    private static let men: [[Double]] = [
        [40.1, 48.0, 55.2, 61.8], [35.9, 42.4, 49.2, 56.5], [31.9, 37.8, 45.0, 52.1],
        [27.1, 32.6, 39.7, 45.6], [23.7, 28.2, 34.5, 40.3], [20.4, 24.4, 30.4, 36.6],
    ]
    private static let women: [[Double]] = [
        [30.5, 37.6, 44.7, 51.3], [25.3, 30.2, 36.1, 41.4], [22.1, 26.7, 32.4, 38.4],
        [19.9, 23.4, 27.6, 32.0], [17.2, 20.0, 23.8, 27.0], [15.6, 18.3, 20.8, 23.1],
    ]
}

/// Race times from VO₂ max with Jack Daniels' running formula, as Garmin's race predictor does
/// from its own VO₂ max. Assumes training for the distance; real results vary with it.
public nonisolated enum RacePredictor {
    public enum Distance: CaseIterable, Sendable {
        case fiveK, tenK, half, marathon

        public var meters: Double {
            switch self {
            case .fiveK: 5_000
            case .tenK: 10_000
            case .half: 21_097.5
            case .marathon: 42_195
            }
        }
    }

    public enum Trend: Sendable { case improving, steady, declining }

    public static let distances = Distance.allCases

    /// Direction of the race times from a VO₂ max change. Watches estimate VO₂ max to about ±0.5, so
    /// smaller changes count as steady.
    public static func trend(from earlier: Double, to latest: Double) -> Trend {
        let change = latest - earlier
        if change >= 0.5 { return .improving }
        if change <= -0.5 { return .declining }
        return .steady
    }

    /// Seconds to run `meters` at the given VO₂ max. Nil for a VO₂ max of 0 or below, a source's "no data", or a
    /// distance of 0 or below (#249).
    public static func time(meters: Double, vo2Max: Double) -> TimeInterval? {
        guard vo2Max > 0, meters > 0 else { return nil }
        // Oxygen cost of running at v m/min, and the share of VO₂ max sustainable for t minutes.
        func cost(_ velocity: Double) -> Double { -4.60 + 0.182258 * velocity + 0.000104 * velocity * velocity }
        func sustainable(_ minutes: Double) -> Double {
            0.8 + 0.1894393 * exp(-0.012778 * minutes) + 0.2989558 * exp(-0.1932605 * minutes)
        }
        // Faster times cost more than can be sustained; binary search for where they meet.
        var low = 1.0, high = 1_000.0
        for _ in 0..<60 {
            let minutes = (low + high) / 2
            if cost(meters / minutes) > vo2Max * sustainable(minutes) { low = minutes } else { high = minutes }
        }
        return high * 60
    }
}

/// Five heart rate zones as a share of max heart rate, as Garmin and Whoop use them.
public nonisolated enum HeartRateZones {
    /// Lower bounds of zones 1–5.
    public static let lowerBounds = [0.5, 0.6, 0.7, 0.8, 0.9]
    /// A reading counts until the next one, but not across a gap longer than this (watch off the wrist).
    static let maxGap: TimeInterval = 5 * 60

    /// Zone 1–5, or nil below zone 1. Nil for a max heart rate of 0 or below, a source's "no data" (#249).
    static func zone(_ heartRate: Double, maxHeartRate: Double) -> Int? {
        guard maxHeartRate > 0 else { return nil }
        let share = heartRate / maxHeartRate
        return lowerBounds.lastIndex { share >= $0 }.map { $0 + 1 }
    }

    /// `readings` oldest first, so the order records arrive in doesn't change a result (#248). Sorts only when
    /// they're out of order: a day of readings is checked on every refresh and usually already is.
    static func oldestFirst(_ readings: [TimedValue]) -> [TimedValue] {
        let inOrder = zip(readings, readings.dropFirst()).allSatisfy { $0.date <= $1.date }
        return inOrder ? readings : readings.sorted { $0.date < $1.date }
    }

    /// Seconds in zones 1–5. Readings may come in any order (#248); the last one lasts until `end`. All zeros for
    /// a max heart rate of 0 or below, a source's "no data", as `zone` then gives none (#249).
    public static func time(_ heartRate: [TimedValue], end: Date, maxHeartRate: Double) -> [TimeInterval] {
        let heartRate = oldestFirst(heartRate)
        var seconds = Array(repeating: 0.0, count: lowerBounds.count)
        for (index, reading) in heartRate.enumerated() {
            let next = index + 1 < heartRate.count ? heartRate[index + 1].date : end
            guard let zone = zone(reading.value, maxHeartRate: maxHeartRate) else { continue }
            seconds[zone - 1] += min(max(next.timeIntervalSince(reading.date), 0), maxGap)
        }
        return seconds
    }
}

/// A workout's training load as Edwards' TRIMP (Edwards 1993): minutes in each `HeartRateZones` zone weighted
/// 1–5 and summed. There's no published scale for what a score means for fitness, so it's shown as the number,
/// for comparing workouts with each other.
public nonisolated enum TrainingLoad {
    /// Each zone's weighted minutes, zones 1–5.
    public static func edwardsTRIMPByZone(timeInZones: [TimeInterval]) -> [Double] {
        timeInZones.enumerated().map { Double($0.offset + 1) * $0.element / 60 }
    }

    static func edwardsTRIMP(timeInZones: [TimeInterval]) -> Double {
        edwardsTRIMPByZone(timeInZones: timeInZones).reduce(0, +)
    }
}

/// Foster et al. 2001 (J Strength Cond Res 15:109): a session's load is how hard it felt on the CR-10 scale times
/// its minutes (session RPE). Against a heart rate method (Edwards' TRIMP) it rose and fell consistently over steady,
/// interval cycling and basketball, though its scores ran higher. Apple's 1–10 workout effort score stands in for
/// the CR-10 rating (#134).
public nonisolated enum SessionRPE {
    /// Rated workouts in the shown period needed to compare with heart rate load. Grada's choice.
    public static let minimumRatedWorkouts = 3

    public static func load(effort: Double, duration: TimeInterval) -> Double {
        effort * duration / 60
    }
}

/// Daily strain and the acute:chronic workload ratio. A day's load is Edwards' TRIMP over all of its heart rate,
/// so workouts and an active day both count. Acute load is the last 7 days' average and chronic the last 28 days'
/// (Hulin et al. 2016, Br J Sports Med 50:231); Gabbett 2016 (Br J Sports Med 50:273) found the lowest injury risk
/// at ratios of 0.8–1.3 and the highest from 1.5. Those studies are of team-sport athletes, and later work questions
/// how well the ratio predicts injury (Impellizzeri et al. 2020, Int J Sports Physiol Perform 15:907), so it's a
/// guide to how fast load is changing, not a risk score.
public nonisolated enum Strain {
    public struct Ratio: Equatable, Sendable {
        let acute: Double
        let chronic: Double
        public var value: Double { acute / chronic }
    }

    static let acuteDays = 7
    public static let chronicDays = 28
    /// Days with heart rate needed in each window. Grada's own data-sufficiency rule; the papers don't give one.
    static let minimumAcuteDays = 4
    public static let minimumChronicDays = 21
    /// Gabbett 2016's sweet spot and danger zone.
    public static let sweetSpot = 0.8...1.3
    public static let dangerRatio = 1.5

    /// Edwards' TRIMP from a day's heart rate, oldest first; the last reading lasts until `end`.
    public static func load(heartRate: [TimedValue], end: Date, maxHeartRate: Double) -> Double {
        TrainingLoad.edwardsTRIMP(timeInZones: HeartRateZones.time(heartRate, end: end, maxHeartRate: maxHeartRate))
    }

    /// Acute against chronic load for the day at `end` in `loads` (oldest first, nil without heart rate).
    /// Days without heart rate are left out of the averages. Nil without enough days in either window.
    public static func ratio(loads: [Double?], endingAt end: Int) -> Ratio? {
        guard end >= 0, end < loads.count else { return nil }
        let acute = loads[max(end - acuteDays + 1, 0)...end].compactMap { $0 }
        let chronic = loads[max(end - chronicDays + 1, 0)...end].compactMap { $0 }
        guard acute.count >= minimumAcuteDays, chronic.count >= minimumChronicDays,
              let acuteMean = Baseline.average(acute), let chronicMean = Baseline.average(chronic), chronicMean > 0
        else { return nil }
        return Ratio(acute: acuteMean, chronic: chronicMean)
    }

    /// A day's load against the user's average day (#300).
    public enum DayShare: Equatable, Sendable {
        /// Too few days to average, or an average of zero; `days` have heart rate.
        case learning(days: Int)
        /// 1 is an average day. `days` of the window have heart rate.
        case share(Double, days: Int)
    }

    /// Days with heart rate before a day is compared with their average. Grada's own choice: fewer than the ratio
    /// needs, as this only describes the day and drives no advice.
    public static let minimumShareDays = 7

    /// The load at `index` in `loads` (oldest first, nil without heart rate) against the average of the 28 days
    /// before it, which leaves out a day still under way. Days without heart rate are left out, not counted as zero.
    /// Nil without a load that day.
    public static func dayShare(loads: [Double?], at index: Int) -> DayShare? {
        guard loads.indices.contains(index), let load = loads[index] else { return nil }
        let history = loads[max(index - chronicDays, 0)..<index].compactMap { $0 }
        guard history.count >= minimumShareDays, let mean = Baseline.average(history), mean > 0 else {
            return .learning(days: history.count)
        }
        return .share(load / mean, days: history.count)
    }

    /// Foster 1998 (Med Sci Sports Exerc 30:1164): a week's monotony is its mean daily load over the standard
    /// deviation, and training strain its total load times monotony. Athletes' illnesses mostly came when strain
    /// passed a threshold of their own; monotony above 2 is the warning later work takes from it (Clemente et al.
    /// 2019, PLOS ONE 14:e0225522). Foster counted rest days as zero load; a day's load here is all of its heart
    /// rate, so rest days count what they had.
    public struct Week: Equatable, Sendable {
        /// The 7 days' total load.
        let load: Double
        public let monotony: Double
        public var strain: Double { load * monotony }
        public var isMonotonous: Bool { monotony > highMonotony }
    }

    public static let highMonotony = 2.0

    /// The 7 days to `end` in `loads` (oldest first, nil without heart rate); nil unless all 7 have a load and
    /// they differ. Sample standard deviation, as in `MonthSummary`.
    public static func week(loads: [Double?], endingAt end: Int) -> Week? {
        guard end >= acuteDays - 1, end < loads.count else { return nil }
        let days = loads[(end - acuteDays + 1)...end].compactMap { $0 }
        guard days.count == acuteDays, let mean = Baseline.average(days),
              let deviation = MonthSummary.standardDeviation(days), deviation > 0
        else { return nil }
        return Week(load: days.reduce(0, +), monotony: mean / deviation)
    }

    /// Where a ratio falls against the sweet spot and the danger zone.
    public enum Level: Sendable { case low, optimal, high, veryHigh }

    public static func level(_ ratio: Double) -> Level {
        if ratio >= dangerRatio { return .veryHigh }
        if ratio > sweetSpot.upperBound { return .high }
        return ratio < sweetSpot.lowerBound ? .low : .optimal
    }

    /// Green in the sweet spot, red from the danger zone, yellow between them or below the sweet spot,
    /// where Gabbett also saw higher risk.
    public static func rating(_ ratio: Double) -> DayRating {
        if ratio >= dangerRatio { return .poor }
        return sweetSpot.contains(ratio) ? .good : .fair
    }
}

/// The last 4 weeks of workout time by intensity zone, against the polarized model: Seiler 2010 (Int J Sports
/// Physiol Perform 5:276) found successful endurance athletes doing about 80% of their training at low intensity,
/// below the first ventilatory threshold, and most of the rest at high intensity. Seiler counted sessions; counted
/// by heart rate time the low share is higher still (Sylta et al. 2014, Int J Sports Physiol Perform 9:100: elite
/// skiers spent 96% of their time in zone 1 though 87% of their sessions were low), so 80% is the lenient end of
/// the target. The evidence comes from endurance athletes.
public nonisolated enum LoadFocus {
    public static let days = 28
    public static let lowTarget = 0.8

    /// Each zone's share of the total, low first; nil without any workout time. Negative seconds aren't a
    /// measurement and count as 0 (#249).
    public static func shares(_ seconds: [TimeInterval]) -> [Double]? {
        let seconds = seconds.map { max($0, 0) }
        let total = seconds.reduce(0, +)
        return total > 0 ? seconds.map { $0 / total } : nil
    }

    public static func rating(lowShare: Double) -> DayRating {
        lowShare >= lowTarget ? .good : .fair
    }
}

/// Hours until the heart's parasympathetic (rest) activity is back to normal after training. Stanley, Peake &
/// Buchheit 2013 (Sports Med 43:1259) pooled the studies: up to 24 h after low-intensity exercise, 24–48 h after
/// threshold intensity and at least 48 h after high intensity, with duration mattering less than intensity.
/// A workout is high with at least 10 minutes of heart rate in the high `IntensityZones` zone, else threshold with
/// at least 10 minutes at threshold or above; the 10 minutes is Grada's choice. Without a heart rate timeline its
/// average heart rate's zone decides. Threshold takes the middle of its range. Low is the review's upper bound,
/// reached after 60 minutes and scaled down for shorter workouts (Grada's choice: the review gives only the bound).
/// A low workout averaging below 64% of max heart rate, under ACSM's moderate intensity (Garber et al. 2011, Med
/// Sci Sports Exerc 43:1334), is light activity and adds no recovery time.
/// The morning's overnight HRV and resting heart rate measure that recovery directly, so when this morning's
/// Recovery isn't Good while a workout's time hadn't run out, recovery runs on to the next morning's check.
public nonisolated enum RecoveryTime {
    public struct Workout: Equatable, Sendable {
        let end: Date
        let duration: TimeInterval
        /// Nil without heart rate, counted as low intensity.
        let averageHeartRate: Double?
        /// Seconds in low, threshold and high from the heart rate timeline; nil without one.
        var zoneSeconds: [TimeInterval]?

        public init(end: Date, duration: TimeInterval, averageHeartRate: Double?, zoneSeconds: [TimeInterval]? = nil) {
            self.end = end
            self.duration = duration
            self.averageHeartRate = averageHeartRate
            self.zoneSeconds = zoneSeconds
        }
    }

    /// Time in a zone that makes the workout that intensity; Grada's choice.
    static let zoneTime: TimeInterval = 10 * 60
    /// Below this share of max heart rate on average a workout is light activity (Garber et al. 2011).
    static let lightIntensity = 0.64
    /// Low intensity's full 24 h from this duration on; Grada's choice.
    static let fullLowDuration: TimeInterval = 60 * 60

    static func hours(_ zone: IntensityZones.Zone) -> Double {
        switch zone {
        case .low: 24
        case .threshold: 36
        case .high: 48
        }
    }

    static func zone(_ workout: Workout, maxHeartRate: Double) -> IntensityZones.Zone {
        guard let seconds = workout.zoneSeconds else {
            return workout.averageHeartRate.map { IntensityZones.zone($0, maxHeartRate: maxHeartRate) } ?? .low
        }
        if seconds[2] >= zoneTime { return .high }
        return seconds[1] + seconds[2] >= zoneTime ? .threshold : .low
    }

    /// Recovery hours after `workout`; 0 for light activity, and 0 for a max heart rate of 0 or below, a source's
    /// "no data", which can't make a workout hard (#249).
    static func hours(_ workout: Workout, maxHeartRate: Double) -> Double {
        guard maxHeartRate > 0 else { return 0 }
        let intensity = zone(workout, maxHeartRate: maxHeartRate)
        guard intensity == .low else { return hours(intensity) }
        if let average = workout.averageHeartRate, average / maxHeartRate < lightIntensity { return 0 }
        return hours(.low) * min(max(workout.duration, 0) / fullLowDuration, 1)
    }

    /// When the latest-finishing recovery among `workouts` ends; nil when none is still running at `now`.
    /// `wake` is this morning's wake-up, `morningRecovery` this morning's Recovery rating.
    public static func recoveredAt(workouts: [Workout], maxHeartRate: Double, now: Date,
                            wake: Date?, morningRecovery: DayRating?) -> Date? {
        let ends = workouts.filter { $0.end <= now }.compactMap { workout -> Date? in
            let recovery = hours(workout, maxHeartRate: maxHeartRate)
            return recovery > 0 ? workout.end.addingTimeInterval(recovery * 3600) : nil
        }
        guard var recovered = ends.max() else { return nil }
        if let wake, let morningRecovery, morningRecovery != .good, recovered > wake, wake <= now {
            recovered = max(recovered, wake.addingTimeInterval(24 * 3600))
        }
        return recovered > now ? recovered : nil
    }
}

/// Readiness for hard training, from Garmin's inputs, each judged by the published threshold its own card uses:
/// last night's Sleep Score, Recovery Time, HRV Status, the acute:chronic load ratio (above Gabbett's 0.8–1.3 sweet
/// spot) and the last 3 nights against Sleep Need. Garmin also uses stress, which needs all-day HRV that iOS doesn't
/// record, so it's left out. Garmin's weighting isn't published and
/// no study has validated one, so like Recovery the rating counts the inputs that are off.
public nonisolated enum TrainingReadiness {
    public struct Input: Sendable {
        public var sleepScore: DayRating?
        /// Whether Recovery Time is still counting down.
        public var recovering: Bool?
        public var hrvStatus: HRVStatus.State?
        public var loadRatio: Double?
        /// Average sleep of the last 3 nights and their average need.
        public var recentSleep: TimeInterval?
        public var recentNeed: TimeInterval = SleepNeed.baseline

        public init(sleepScore: DayRating? = nil, recovering: Bool? = nil, hrvStatus: HRVStatus.State? = nil,
                    loadRatio: Double? = nil, recentSleep: TimeInterval? = nil,
                    recentNeed: TimeInterval = SleepNeed.baseline) {
            self.sleepScore = sleepScore
            self.recovering = recovering
            self.hrvStatus = hrvStatus
            self.loadRatio = loadRatio
            self.recentSleep = recentSleep
            self.recentNeed = recentNeed
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let rating: DayRating
        public let measured: Int
        /// The inputs past their threshold, in the order they're named.
        public let off: [Factor]

        /// How many of the measured inputs were within their threshold.
        public var inRange: Int { measured - off.count }
    }

    /// An input that can be off. HRV keeps its status, as unbalanced and low read differently.
    public enum Factor: Codable, Equatable, Sendable {
        case sleepScore, recovery, hrv(HRVStatus.State), load, recentSleep
    }

    public static let historyDays = 3
    /// Fewer inputs than this and the rating would rest on too little; Grada's own rule.
    public static let minimumInputs = 3

    public static func status(_ input: Input) -> Result? {
        var checks: [(isOff: Bool, factor: Factor)] = []
        if let rating = input.sleepScore { checks.append((rating == .poor, .sleepScore)) }
        if let recovering = input.recovering { checks.append((recovering, .recovery)) }
        if let state = input.hrvStatus { checks.append((state != .balanced, .hrv(state))) }
        if let ratio = input.loadRatio { checks.append((ratio > Strain.sweetSpot.upperBound, .load)) }
        if let sleep = input.recentSleep { checks.append((sleep < input.recentNeed, .recentSleep)) }
        guard checks.count >= minimumInputs else { return nil }

        let off = checks.filter(\.isOff).map(\.factor)
        return Result(rating: DayRatings.healthStatus(outOfRange: off.count), measured: checks.count, off: off)
    }
}

/// Time and heart rate for each kilometer of a workout.
public nonisolated enum Splits {
    public struct Split: Equatable, Sendable {
        /// Meters in this split: the full length, or less for the last one.
        public let meters: Double
        public let duration: TimeInterval
        public let averageHeartRate: Double?
    }

    /// A last stretch shorter than this share of a split is dropped.
    private static let minimumLastShare = 0.1

    /// `track` is the distance covered so far, oldest first. Each split ends where the track crosses the
    /// next whole length, interpolated between readings. A reading that repeats the distance before it (standing
    /// still) moves the time the next crossing is interpolated from, so a pause stays in the split it happened in;
    /// a reading that falls back is a GPS correction and is skipped (#250). A `length` of 0 or below gives no splits.
    public static func make(track: [TimedValue], heartRate: [TimedValue], start: Date, length: Double = 1000) -> [Split] {
        guard length > 0 else { return [] }
        var splits: [Split] = []
        var previous = TimedValue(date: start, value: 0)
        var splitStart = start
        var mark = length
        func split(meters: Double, until end: Date) {
            let readings = heartRate.filter { $0.date >= splitStart && $0.date < end }.map(\.value)
            splits.append(Split(meters: meters, duration: end.timeIntervalSince(splitStart),
                                averageHeartRate: readings.isEmpty ? nil : readings.reduce(0, +) / Double(readings.count)))
            splitStart = end
        }
        for point in track where point.value >= previous.value {
            while point.value >= mark {
                let share = (mark - previous.value) / (point.value - previous.value)
                split(meters: length, until: previous.date.addingTimeInterval(share * point.date.timeIntervalSince(previous.date)))
                mark += length
            }
            previous = point
        }
        let rest = previous.value - (mark - length)
        if rest >= length * minimumLastShare {
            split(meters: rest, until: previous.date)
        }
        return splits
    }
}
