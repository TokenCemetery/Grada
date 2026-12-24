import Foundation

/// A short recommendation and the reason for it, always shown together: what it's about, with the numbers its
/// sentences need. `Codable` because a body warning is part of the saved `TrainingPlan.Basis`.
public nonisolated enum Recommendation: Codable, Equatable, Sendable {
    /// `over` is how far past the goal, nil when right on it.
    case stepsGoalReached(today: Double, goal: Double, over: Double?)
    case stepsLeft(Double, goal: Double, minutes: Int)
    case stepsGoal(Double)
    case intensityGoalReached(total: Double, target: Double)
    case intensityMinutesLeft(Int, total: Double, target: Double)
    case irregularSleep(index: Double)
    case restingHeartRateHigh(Double, normal: ClosedRange<Double>)
    case hrvLow
    /// The acute:chronic load ratio, above or below the sweet spot.
    case loadHigh(ratio: Double)
    case loadLow(ratio: Double)
    case monotonousLoad(Double)
    /// `lowestRiskOnset` is when falling asleep went with the lowest heart disease risk, given for a bedtime after
    /// midnight.
    case bedtime(Bedtime.Plan, lowestRiskOnset: DateInterval?)
    /// `reason` is text already, as plans saved by earlier versions hold nothing else.
    case training(TrainingPlan.Level, reason: String)

    /// SF Symbol for what it's about.
    public var symbol: String {
        switch self {
        case .stepsGoalReached, .intensityGoalReached: "checkmark.circle"
        case .stepsLeft, .stepsGoal: "figure.walk"
        case .intensityMinutesLeft: "figure.run"
        case .irregularSleep: "clock"
        case .restingHeartRateHigh: "heart"
        case .hrvLow: "waveform.path.ecg"
        case .loadHigh, .loadLow: "chart.bar"
        case .monotonousLoad: "chart.bar.xaxis"
        case .bedtime: "bed.double"
        case let .training(level, _): level.symbol
        }
    }

    /// Place among the recommendations given every day: steps 0, bedtime 1. Nil for warnings that come and go.
    public var dailyOrder: Int? {
        switch self {
        case .stepsGoalReached, .stepsLeft, .stepsGoal: Recommendations.stepsOrder
        case .bedtime: 1
        default: nil
        }
    }
}

/// A fixed set of rules, each turning one card's data into a recommendation, or nil when there's nothing to say.
/// Thresholds come from the scores the cards already show, so a recommendation never disagrees with its card.
public nonisolated enum Recommendations {
    /// Walking at 100 steps a minute or more is moderate intensity in adults (Tudor-Locke et al. 2018,
    /// Br J Sports Med 52:776).
    public static let stepsPerMinute = 100.0
    /// `Recommendation.dailyOrder` of the steps advice and the morning's steps focus.
    public static let stepsOrder = 0

    /// Minutes of walking to today's goal, or a congratulation once it's reached.
    public static func steps(today: Double, goal: Double) -> Recommendation {
        guard let left = GoalProgress.remaining(today, goal: goal) else {
            let over = GoalProgress.over(today, goal: goal)
            return .stepsGoalReached(today: today, goal: goal, over: over >= 1 ? over : nil)
        }
        return .stepsLeft(left, goal: goal, minutes: Int((left / stepsPerMinute).rounded(.up)))
    }

    /// The morning's steps focus: the whole goal, before the day's walking starts. Daily order 0 like `steps`, so
    /// Journal can tell they're about the same goal (#282).
    public static func stepsGoal(_ goal: Double) -> Recommendation {
        .stepsGoal(goal)
    }

    /// Intensity minutes left to the weekly target, or that it's reached. The week is the last 7 days, as the card counts it.
    public static func intensityMinutes(total: Double, target: Double) -> Recommendation {
        guard let remaining = GoalProgress.remaining(total, goal: target) else {
            return .intensityGoalReached(total: total, target: target)
        }
        return .intensityMinutesLeft(Int(remaining), total: total, target: target)
    }

    /// Below most UK Biobank adults (Windred et al. 2024), whose more regular sleep went with lower mortality.
    public static func sleepConsistency(_ index: Double) -> Recommendation? {
        guard SleepConsistency.rating(index) == .poor else { return nil }
        return .irregularSleep(index: index)
    }

    /// Mishra et al. 2020 (Nat Biomed Eng 4:1208) saw resting heart rate rise above its personal baseline before
    /// symptoms in most of the infections they tracked; stress, alcohol and too little recovery raise it too.
    public static func restingHeartRate(_ value: Double, normal: ClosedRange<Double>) -> Recommendation? {
        guard value > normal.upperBound else { return nil }
        return .restingHeartRateHigh(value, normal: normal)
    }

    /// Kiviniemi et al. 2007 (Eur J Appl Physiol 101:743) trained easy on days HRV fell below its usual range.
    public static func hrv(_ state: HRVStatus.State) -> Recommendation? {
        guard state == .low else { return nil }
        return .hrvLow
    }

    /// Outside Gabbett 2016's sweet spot. The ratio guides how fast load changes; it doesn't predict injury.
    public static func load(ratio: Double) -> Recommendation? {
        switch Strain.level(ratio) {
        case .high, .veryHigh: .loadHigh(ratio: ratio)
        case .low: .loadLow(ratio: ratio)
        case .optimal: nil
        }
    }

    /// Above Foster's monotony warning: the same load day after day, whatever its size.
    public static func monotony(_ monotony: Double) -> Recommendation? {
        guard monotony > Strain.highMonotony else { return nil }
        return .monotonousLoad(monotony)
    }

    /// The bedtime, the sleep it leaves before the planned wake-up, and, after midnight, Nikbakhtian et al. 2021
    /// (Eur Heart J Digit Health 2:658): in UK Biobank, sleep onset at 22:00–23:00 had the lowest cardiovascular
    /// risk and after midnight the highest. It observed people, so it's a note and doesn't move the bedtime.
    public static func bedtime(_ plan: Bedtime.Plan, calendar: Calendar = .current) -> Recommendation {
        guard calendar.component(.hour, from: plan.bedtime) < 12 else { return .bedtime(plan, lowestRiskOnset: nil) }
        let day = calendar.startOfDay(for: plan.bedtime)
        return .bedtime(plan, lowestRiskOnset: DateInterval(start: day.addingTimeInterval(-2 * 3600), duration: 3600))
    }

    /// Each recommendation once, daily ones first in their own order, so they keep their place as warnings come and go.
    /// `isSame` says which count as one: the reports pass `readsSame`, since two that differ only in digits that
    /// aren't shown would read as a repeat.
    public static func dailyFirst(_ items: [Recommendation], isSame: (Recommendation, Recommendation) -> Bool = { $0 == $1 }) -> [Recommendation] {
        let unique = items.enumerated().filter { index, item in !items[..<index].contains { isSame($0, item) } }.map(\.element)
        let daily = unique.compactMap { item in item.dailyOrder.map { (order: $0, item: item) } }
        return daily.sorted { $0.order < $1.order }.map(\.item) + unique.filter { $0.dailyOrder == nil }
    }
}

/// Tonight's bedtime: the planned wake-up minus the sleep need and part of the sleep debt (`SleepNeed.payback`),
/// and never later than the usual bedtime, since a later one can't add sleep. Time awake in bed isn't added:
/// consumer trackers detect wake poorly (Chinoy et al. 2021, Sleep 44:zsaa291), and the need is learned from the
/// same tracked sleep, so they stay in the same units. Weekends plan from the weekday wake-up: sleeping later on
/// free days is social jetlag (Wittmann et al. 2006, Chronobiol Int 23:497), and each hour of it went with higher
/// odds of overweight (Roenneberg et al. 2012, Curr Biol 22:939). Allowing a weekend up to `weekendShift` later is
/// Grada's choice.
public nonisolated enum Bedtime {
    /// One recorded night: when sleep started and ended.
    public struct Night: Equatable, Sendable {
        let wakeDay: Date
        let start: Date
        let end: Date

        public init(wakeDay: Date, start: Date, end: Date) {
            self.wakeDay = wakeDay
            self.start = start
            self.end = end
        }
    }

    public struct Plan: Codable, Equatable, Sendable {
        public let bedtime: Date
        /// The wake-up the bedtime is for: the usual one, but on a weekend at most `weekendShift` after the weekday one.
        public let plannedWake: Date
        /// The usual wake-up and bedtime of nights of the same kind, for report times and Settings.
        public let wake: Date
        public let usualBedtime: Date
        /// Extra sleep planned toward `debt`, the sleep debt after last night.
        public var payback: TimeInterval = 0
        public var debt: TimeInterval = 0
        /// Whether the wake-up is the usual weekend or weekday one; nil when too few nights of that kind mixed both.
        public let weekend: Bool?
    }

    /// Nights looked back on. Grada's choice; no study sets a window for the usual wake-up.
    public static let nights = 14
    /// Nights of the same kind (weekday or weekend) needed; with fewer, all nights count. Grada's choice.
    public static let minimumNights = 3
    /// How much later than the weekday schedule a weekend may run. Grada's choice.
    static let weekendShift: TimeInterval = 3600

    /// Usual wake-up and sleep start as offsets from the wake day's midnight: medians.
    private struct Usual {
        let wake: TimeInterval
        let start: TimeInterval
    }

    /// The plan for the night that ends on `wakeDay`, from recent nights. Nil with fewer than `minimumNights`.
    public static func plan(nights: [Night], need: TimeInterval, payback: TimeInterval = 0, debt: TimeInterval = 0,
                     wakeDay: Date, calendar: Calendar) -> Plan? {
        let weekend = calendar.isDateInWeekend(wakeDay)
        let weekdays = nights.filter { !calendar.isDateInWeekend($0.wakeDay) }
        let sameKind = weekend ? nights.filter { calendar.isDateInWeekend($0.wakeDay) } : weekdays
        let split = sameKind.count >= minimumNights
        guard let usual = usual(split ? sameKind : nights, calendar: calendar) else { return nil }
        var plannedWake = usual.wake, latest = usual.start
        if weekend, split, weekdays.count >= minimumNights, let weekday = Self.usual(weekdays, calendar: calendar) {
            let shift = min(usual.wake - weekday.wake, weekendShift)
            plannedWake = weekday.wake + shift
            latest = min(weekday.start + shift, usual.start)
        }
        let midnight = calendar.startOfDay(for: wakeDay)
        return Plan(bedtime: midnight.addingTimeInterval(min(plannedWake - need - payback, latest)),
                    plannedWake: midnight.addingTimeInterval(plannedWake),
                    wake: midnight.addingTimeInterval(usual.wake), usualBedtime: midnight.addingTimeInterval(usual.start),
                    payback: payback, debt: debt, weekend: split ? weekend : nil)
    }

    private static func usual(_ nights: [Night], calendar: Calendar) -> Usual? {
        guard nights.count >= minimumNights,
              let wake = median(nights.map { $0.end.timeIntervalSince(calendar.startOfDay(for: $0.wakeDay)) }),
              let start = median(nights.map { $0.start.timeIntervalSince(calendar.startOfDay(for: $0.wakeDay)) })
        else { return nil }
        return Usual(wake: wake, start: start)
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
