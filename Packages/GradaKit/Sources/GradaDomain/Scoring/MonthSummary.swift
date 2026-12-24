import Foundation

/// A month's averages for a few key metrics, each compared with the month before.
///
/// A change counts only when it's bigger than 0.2 × the spread of the user's own daily values: Hopkins et al.
/// 2009 (Med Sci Sports Exerc 41:3) set 0.2 between-subject SDs as the smallest worthwhile change; applying it
/// to one person's day-to-day SD is Grada's estimate. It must also fall outside the 95% interval of the two
/// averages (Welch's t-test, as in `TagEffect`): 0.2 SD of daily values is under one standard error of a monthly
/// difference, so noise alone passed it about 44% of the time (#238).
public nonisolated struct MonthSummary: Equatable, Sendable {
    public enum Metric: CaseIterable, Sendable {
        case steps, exercise, restingHeartRate, hrv, sleep, vo2Max

        /// The card whose title, symbol and color it borrows.
        public var card: CardKind {
            switch self {
            case .steps: .steps
            case .exercise: .exerciseMinutes
            case .restingHeartRate: .restingHeartRate
            case .hrv: .hrv
            case .sleep: .sleepDuration
            case .vo2Max: .vo2Max
            }
        }

        /// Whether a rise is good news; nil when neither way is (more sleep isn't better past the need).
        public var higherIsBetter: Bool? {
            switch self {
            case .steps, .exercise, .hrv, .vo2Max: true
            case .restingHeartRate: false
            case .sleep: nil
            }
        }

        /// Days with data a month needs. Step studies ask for 3–5 valid days a week (Hart et al. 2011); no study
        /// sets a monthly minimum, so 14 is Grada's estimate. Watches estimate VO₂ max only after some outdoor
        /// walks and runs, so it needs just 2 readings.
        public var minimumDays: Int { self == .vo2Max ? 2 : 14 }

        /// Decimals `MonthSummaryView` shows the average with; nil for sleep, shown in whole minutes.
        public var decimals: Int? {
            switch self {
            case .steps, .exercise, .restingHeartRate, .hrv: 0
            case .vo2Max: 1
            case .sleep: nil
            }
        }

        /// The smallest change `MonthSummaryView` shows: one unit of the extra decimal it gives a change that would
        /// round to 0, or a minute of sleep (#253).
        var resolution: Double { decimals.map { pow(10, -Double($0 + 1)) } ?? 60 }
    }

    public enum Change: Equatable, Sendable {
        /// One of the months has too few days with data.
        case unknown
        /// Within the smallest change that matters or within what day-to-day noise explains.
        case steady
        /// The difference from the month before, in the metric's units.
        case changed(Double)
    }

    public struct Row: Equatable, Sendable {
        public let metric: Metric
        /// Nil with fewer than `metric.minimumDays` days of data.
        public let average: Double?
        public let previous: Double?
        /// Days with data this month.
        public let days: Int
        public let change: Change
    }

    /// The first day of the month.
    let month: Date
    public let rows: [Row]

    /// A month's row from its daily values and the month before's. Exercise is per week, the rest per day. A change
    /// the view would show as 0 (under half of `metric.resolution`, on the weekly figure for exercise) is steady (#253).
    static func row(_ metric: Metric, current: [Double], previous: [Double]) -> Row {
        let scale = metric == .exercise ? 7.0 : 1.0
        let average = current.count >= metric.minimumDays ? Baseline.average(current).map { $0 * scale } : nil
        let before = previous.count >= metric.minimumDays ? Baseline.average(previous).map { $0 * scale } : nil
        guard let average, let before, let spread = standardDeviation(current + previous),
              let halfWidth = TagEffect.welchHalfWidth(current, previous) else {
            return Row(metric: metric, average: average, previous: before, days: current.count, change: .unknown)
        }
        let difference = average - before
        let shownAsZero = (abs(difference) / metric.resolution).rounded() == 0
        let change: Change = abs(difference) > max(0.2 * spread, halfWidth) * scale && !shownAsZero ? .changed(difference) : .steady
        return Row(metric: metric, average: average, previous: before, days: current.count, change: change)
    }

    /// The summary of the month holding `day`, up to today (steps and exercise up to yesterday), compared with the
    /// whole month before.
    public static func load(month day: Date, source: HealthDataSource, calendar: Calendar, now: Date = .now) async throws -> MonthSummary {
        let month = calendar.dateInterval(of: .month, for: day)!
        let previous = calendar.dateInterval(of: .month, for: month.start.addingTimeInterval(-1))!
        let today = calendar.startOfDay(for: now)
        let days = calendar.days(from: previous.start, to: today) + 1
        guard days > 0 else { return MonthSummary(month: month.start, rows: []) }

        let withData = { (values: [DayValue]) in values.compactMap { day in day.value.map { (day.day, $0) } } }
        let daily = { (metric: QuantityMetric) in withData(try await source.daily(metric, days: days)) }
        // Today's steps and exercise are still adding up, so averaging them in would pull the month down.
        let finished = { (values: [(Date, Double)]) in values.filter { $0.0 < today } }
        let resting = try await source.daily(.restingHeartRate, days: days)
        // Worn days without exercise count as 0, unworn days are left out (#173, #235).
        let exercise = HealthAge.exerciseDays(try await source.daily(.exerciseMinutes, days: days), restingHeartRate: resting,
                                              standHours: try await source.standHours(days: days))
        let series: [Metric: [(Date, Double)]] = [
            .steps: finished(try await daily(.steps)),
            .exercise: finished(withData(exercise)),
            .restingHeartRate: withData(resting),
            .hrv: try await source.overnight(days: days).compactMap { night in night.hrv.map { (night.wakeDay, $0) } },
            .sleep: try await source.sleepNights(days: days).filter { $0.asleep > 0 }.map { ($0.wakeDay, $0.asleep) },
            .vo2Max: try await daily(.vo2Max),
        ]
        let rows = Metric.allCases.map { metric in
            let values = series[metric] ?? []
            // Not `DateInterval.contains`: it includes the end, which is the next month's first day.
            let inMonth = { (start: Date) in values.filter { calendar.isDate($0.0, equalTo: start, toGranularity: .month) }.map(\.1) }
            return row(metric, current: inMonth(month.start), previous: inMonth(previous.start))
        }
        return MonthSummary(month: month.start, rows: rows)
    }

    /// Sample standard deviation; nil with fewer than two values.
    static func standardDeviation(_ values: [Double]) -> Double? {
        guard values.count >= 2, let mean = Baseline.average(values) else { return nil }
        return (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count - 1)).squareRoot()
    }
}
