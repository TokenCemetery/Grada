import Foundation

/// Metrics the user has a goal for. The raw value is persisted, so don't rename cases.
nonisolated enum GoalMetric: String, CaseIterable, Identifiable {
    case steps, floors, activeEnergy, sleep, intensityMinutes, workouts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .steps: String(localized: "Steps")
        case .floors: String(localized: "Floors", comment: "Flights of stairs climbed")
        case .activeEnergy: String(localized: "Active energy")
        case .sleep: String(localized: "Sleep")
        case .intensityMinutes: String(localized: "Intensity minutes")
        case .workouts: String(localized: "Workouts")
        }
    }

    /// Weekly goals are judged on the week's total; daily goals day by day.
    var isWeekly: Bool { self == .intensityMinutes || self == .workouts }

    /// Goal increment. Sleep is in seconds.
    var step: Double {
        switch self {
        case .steps: 250
        case .floors, .workouts: 1
        case .activeEnergy: 10
        case .intensityMinutes: 5
        case .sleep: 15 * 60
        }
    }

    var limits: ClosedRange<Double> {
        switch self {
        case .steps: 250...30_000
        case .floors: 1...100
        case .activeEnergy: 10...3_000
        case .intensityMinutes: 5...1_000
        case .workouts: 1...14
        case .sleep: 5 * 3600...11 * 3600
        }
    }

    var optionalGuidance: Double? { self == .intensityMinutes ? IntensityMinutes.weeklyTarget : nil }

    func formatted(_ value: Double) -> String {
        switch self {
        case .steps, .floors: value.formatted(.number.precision(.fractionLength(0)))
        case .activeEnergy: String(localized: "\(value.formatted(.number.precision(.fractionLength(0)))) kcal")
        case .sleep: DurationText.hoursMinutes(value)
        case .intensityMinutes: String(localized: "\(value.formatted(.number.precision(.fractionLength(0)))) min a week")
        case .workouts: String(localized: "\(value.formatted(.number.precision(.fractionLength(0)))) a week", comment: "Workouts per week, e.g. 3 a week")
        }
    }

    func rounded(_ value: Double) -> Double {
        min(max((value / step).rounded() * step, limits.lowerBound), limits.upperBound)
    }
}

/// Starting goals for people with different needs. Sleep isn't part of a preset: it follows Sleep need.
nonisolated enum GoalPreset: String, CaseIterable, Identifiable {
    case gentle, balanced, active, athlete

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gentle: String(localized: "Gentle", comment: "Goal preset name")
        case .balanced: String(localized: "Balanced", comment: "Goal preset name")
        case .active: String(localized: "Active", comment: "Goal preset name, for people who exercise regularly")
        case .athlete: String(localized: "Athlete", comment: "Goal preset name")
        }
    }

    var summary: String {
        switch self {
        case .gentle: String(localized: "Getting moving or recovering")
        case .balanced: String(localized: "General health")
        case .active: String(localized: "Regular exercise")
        case .athlete: String(localized: "Training for performance")
        }
    }

    var goals: [GoalMetric: Double] {
        switch self {
        case .gentle: [.steps: 5_000, .floors: 5, .intensityMinutes: 150, .activeEnergy: 250, .workouts: 2]
        case .balanced: [.steps: 7_500, .floors: 10, .intensityMinutes: 150, .activeEnergy: 400, .workouts: 3]
        case .active: [.steps: 10_000, .floors: 15, .intensityMinutes: 225, .activeEnergy: 600, .workouts: 4]
        case .athlete: [.steps: 12_500, .floors: 20, .intensityMinutes: 300, .activeEnergy: 800, .workouts: 5]
        }
    }
}

/// One goal change. `effectiveFrom` is the start of the first day it applies to.
nonisolated struct GoalEntry: Equatable {
    /// The raw value is persisted, so don't rename cases.
    enum Reason: String { case preset, lastWeek, automatic, edit, learning, calibrated }

    let metric: GoalMetric
    let value: Double
    let effectiveFrom: Date
    let reason: Reason
    var observationCount = 0
    var review: GoalReview?
}

nonisolated struct GoalReview: Equatable {
    let boundary: Date
    let strongWeeks: Int
}

/// Every goal change, so past days are rated against the goal they had.
nonisolated struct GoalHistory: Equatable {
    /// Oldest first.
    private(set) var entries: [GoalEntry]
    var calendar: Calendar = .current

    init(_ entries: [GoalEntry] = [], calendar: Calendar = .current) {
        self.entries = entries.sorted { $0.effectiveFrom < $1.effectiveFrom }
        self.calendar = calendar
    }

    var isEmpty: Bool { entries.isEmpty }

    /// The change in effect on `day`. Days before setup use the first goal's value (#215).
    /// Sleep follows Sleep Need after calibration or when the user's override expires.
    func entry(_ metric: GoalMetric, on day: Date) -> GoalEntry? {
        let entry = entries.last(where: { $0.metric == metric && $0.effectiveFrom <= day })
            ?? entries.first(where: { $0.metric == metric })
        guard metric == .sleep, let entry else { return entry }
        if entry.reason == .learning { return entry }
        guard entry.reason != .calibrated, entry.effectiveFrom <= day,
              day < Goals.adjustmentDate(after: entry.effectiveFrom, calendar: calendar) else { return nil }
        return entry
    }

    /// Nil without a goal; for sleep, nil means it follows Sleep need.
    func value(_ metric: GoalMetric, on day: Date) -> Double? {
        entry(metric, on: day)?.value
    }

    func isLearning(_ metric: GoalMetric, on day: Date) -> Bool {
        entry(metric, on: day)?.reason == .learning
    }

    func learningProgress(_ metric: GoalMetric, on day: Date) -> GoalCalibration? {
        guard let entry = entry(metric, on: day), entry.reason == .learning else { return nil }
        return GoalCalibration(metric: metric, value: entry.value, observationCount: entry.observationCount)
    }

    func latestStrongWeek(_ metric: GoalMetric) -> Date? {
        guard let review = entries.last(where: { $0.metric == metric })?.review, review.strongWeeks == 1 else { return nil }
        return review.boundary
    }

    /// The latest change and the value before it, for "Raised from 8,000 to 8,500 on 10 Nov".
    func latestChange(_ metric: GoalMetric) -> (entry: GoalEntry, previous: Double?)? {
        let changes = entries.filter { $0.metric == metric }
        guard let latest = changes.last else { return nil }
        return (latest, changes.dropLast().last?.value)
    }
}

/// How goals start and how they adjust every week.
nonisolated enum Goals {
    /// Week boundaries left unprocessed longer ago than this are skipped.
    static let maximumCatchUpWeeks = 4

    /// The first week start on or after a full week from `date`: a new or edited goal holds at least a week.
    static func adjustmentDate(after date: Date, calendar: Calendar) -> Date {
        let weekLater = calendar.dayStart(byAdding: 7, to: date)
        let weekStart = self.weekStart(on: weekLater, calendar: calendar)
        return weekStart == weekLater ? weekStart : calendar.dayStart(byAdding: 7, to: weekStart)
    }

    static func weekStart(on day: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: calendar.dateInterval(of: .weekOfYear, for: day)!.start)
    }

    static func workoutDays(_ workouts: [WorkoutSummary], steps: [DayValue], from first: Date, before end: Date,
                            calendar: Calendar) -> [Date: Double] {
        let covered = workouts.filter { $0.start >= first && $0.start < end }
        guard !covered.isEmpty else { return [:] }
        let counts = Dictionary(grouping: covered) { calendar.startOfDay(for: $0.start) }.mapValues { Double($0.count) }
        // Sessions measure their own days. Other days need step data to supply a measured zero (#157).
        let proxy = steps.filter { $0.day >= first && $0.day < end && $0.value != nil }
        return counts.merging(proxy.map { ($0.day, 0) }) { count, _ in count }
    }

    static func nextReview(for entry: GoalEntry, today: Date, calendar: Calendar) -> Date {
        let first = adjustmentDate(after: entry.effectiveFrom, calendar: calendar)
        let cutoff = calendar.dayStart(byAdding: -7 * maximumCatchUpWeeks, to: today)
        let cutoffWeek = weekStart(on: cutoff, calendar: calendar)
        let oldest = cutoffWeek == cutoff ? cutoffWeek : calendar.dayStart(byAdding: 7, to: cutoffWeek)
        let next = entry.review.map { calendar.dayStart(byAdding: 7, to: $0.boundary) } ?? first
        return max(first, next, oldest)
    }

    /// Activity reviews consume complete weeks at one target. A new target starts a new streak.
    static func review(_ entry: GoalEntry, daily: [Date: Double], today: Date, calendar: Calendar,
                       increaseVeto: Bool) -> (changes: [GoalEntry], latestReview: GoalReview?) {
        let metric = entry.metric
        guard metric != .sleep, entry.reason != .learning else { return ([], nil) }
        var boundary = nextReview(for: entry, today: today, calendar: calendar)
        var review = entry.review
        var current = entry.value
        var changes: [GoalEntry] = []
        while boundary <= today {
            let weekStart = calendar.dayStart(byAdding: -7, to: boundary)
            let days = calendar.dayStarts(7, endingOn: calendar.dayStart(byAdding: -1, to: boundary))
            let measured = days.compactMap { daily[$0] }
            let classification = classify(metric, target: current, measured: measured)
            let previousStreak = review?.boundary == weekStart ? review?.strongWeeks ?? 0 : 0
            let strongWeeks = classification == .strong ? min(previousStreak + 1, 2) : 0
            review = GoalReview(boundary: boundary, strongWeeks: strongWeeks)
            let next = switch classification {
            case .difficult: metric.rounded(current * 0.95)
            case .strong where strongWeeks >= 2 && !increaseVeto: increased(metric, current: current)
            default: current
            }
            if next != current {
                changes.append(GoalEntry(metric: metric, value: next, effectiveFrom: boundary, reason: .automatic))
                current = next
                review = nil
            }
            boundary = calendar.dayStart(byAdding: 7, to: boundary)
        }
        return (changes, review)
    }

    private enum Week { case difficult, steady, strong }

    private static func classify(_ metric: GoalMetric, target: Double, measured: [Double]) -> Week {
        if metric.isWeekly {
            guard measured.count == 7 else { return .steady }
            let total = measured.reduce(0, +)
            if total >= target { return .strong }
            return total < 0.7 * target ? .difficult : .steady
        }
        let hits = measured.filter { $0 >= target }.count
        if hits >= 5 { return .strong }
        return measured.count == 7 && hits <= 2 ? .difficult : .steady
    }

    private static func increased(_ metric: GoalMetric, current: Double) -> Double {
        let desired = min(current * 1.05, metric.limits.upperBound)
        let next = (desired / metric.step).rounded(.down) * metric.step
        return next >= current * 1.03 ? next : current
    }
}

/// What's left to a goal, from the total and goal as they're shown, so every screen giving the same total and goal
/// gives the same remainder (#292): Home's card, Journal's walking advice, the check-in and the follow-ups.
nonisolated enum GoalProgress {
    /// The shown total and goal's difference, and at least one shown unit while the total is below the goal, so a
    /// total that rounds up to the goal never reads as nothing left. Nil at or above the goal.
    static func remaining(_ value: Double, goal: Double, decimals: Int = 0) -> Double? {
        guard value < goal else { return nil }
        let unit = pow(10, -Double(decimals))
        return max(shown(goal, decimals: decimals) - shown(value, decimals: decimals), unit)
    }

    /// Past the goal, by the shown amounts; 0 at or below it.
    static func over(_ value: Double, goal: Double, decimals: Int = 0) -> Double {
        max(shown(value, decimals: decimals) - shown(goal, decimals: decimals), 0)
    }

    /// Rounded as number formatting shows it: to the nearest, ties to even. Binary noise goes first, so 9.7 isn't
    /// 9.699999999999999 and a tie stays a tie.
    static func shown(_ value: Double, decimals: Int) -> Double {
        let factor = pow(10, Double(decimals))
        return ((value * factor * 1e6).rounded() / 1e6).rounded(.toNearestOrEven) / factor
    }
}
