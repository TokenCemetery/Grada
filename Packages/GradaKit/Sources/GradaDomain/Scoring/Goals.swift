import Foundation

/// How goals start and how they adjust every week.
public nonisolated enum Goals {
    /// Week boundaries left unprocessed longer ago than this are skipped.
    static let maximumCatchUpWeeks = 4

    /// The first week start on or after a full week from `date`: a new or edited goal holds at least a week.
    static func adjustmentDate(after date: Date, calendar: Calendar) -> Date {
        let weekLater = calendar.dayStart(byAdding: 7, to: date)
        let weekStart = self.weekStart(on: weekLater, calendar: calendar)
        return weekStart == weekLater ? weekStart : calendar.dayStart(byAdding: 7, to: weekStart)
    }

    public static func weekStart(on day: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: calendar.dateInterval(of: .weekOfYear, for: day)!.start)
    }

    public static func workoutDays(_ workouts: [WorkoutSummary], steps: [DayValue], from first: Date, before end: Date,
                            calendar: Calendar) -> [Date: Double] {
        let covered = workouts.filter { $0.start >= first && $0.start < end }
        guard !covered.isEmpty else { return [:] }
        let counts = Dictionary(grouping: covered) { calendar.startOfDay(for: $0.start) }.mapValues { Double($0.count) }
        // Sessions measure their own days. Other days need step data to supply a measured zero (#157).
        let proxy = steps.filter { $0.day >= first && $0.day < end && $0.value != nil }
        return counts.merging(proxy.map { ($0.day, 0) }) { count, _ in count }
    }

    public static func nextReview(for entry: GoalEntry, today: Date, calendar: Calendar) -> Date {
        let first = adjustmentDate(after: entry.effectiveFrom, calendar: calendar)
        let cutoff = calendar.dayStart(byAdding: -7 * maximumCatchUpWeeks, to: today)
        let cutoffWeek = weekStart(on: cutoff, calendar: calendar)
        let oldest = cutoffWeek == cutoff ? cutoffWeek : calendar.dayStart(byAdding: 7, to: cutoffWeek)
        let next = entry.review.map { calendar.dayStart(byAdding: 7, to: $0.boundary) } ?? first
        return max(first, next, oldest)
    }

    /// Activity reviews consume complete weeks at one target. A new target starts a new streak.
    public static func review(_ entry: GoalEntry, daily: [Date: Double], today: Date, calendar: Calendar,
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
public nonisolated enum GoalProgress {
    /// The shown total and goal's difference, and at least one shown unit while the total is below the goal, so a
    /// total that rounds up to the goal never reads as nothing left. Nil at or above the goal.
    public static func remaining(_ value: Double, goal: Double, decimals: Int = 0) -> Double? {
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
