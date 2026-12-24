import Foundation
import GradaDomain

/// Everything a card needs to render, already formatted.
public nonisolated struct CardSnapshot: Sendable {
    public enum Tone: Sendable { case neutral, good, warning }

    public enum Chart: Sendable {
        case none
        /// Seven values, oldest first; the last one is today. With a target, a full bar means the target was reached.
        /// With ratings, each day's bar takes its rating's color.
        case bars([Double?], target: Double? = nil, ratings: [DayRating?]? = nil)
        /// Seven nights, oldest first, each bar split by sleep stage; nil where there's no night.
        /// With a target in hours, a full bar means the target was reached.
        case sleep([SleepNight?], target: Double? = nil)
        /// Seven days, oldest first, each bar split into light, moderate and vigorous time; nil without heart rate.
        case intensity([[DayIntensity.Band: TimeInterval]?])
        case line([Double?], normalRange: ClosedRange<Double>?)
        /// Running totals, one value per day, today last. `previous` is the same number of days before them, nil
        /// when they're empty.
        case cumulative([Double], previous: [Double]?)
        /// A horizontal 0–100% goal bar, like Suunto's Steps card. Cards without a goal measure against
        /// their 7-day average instead.
        case progress(value: Double, goal: Double, isAverage: Bool = false)
        /// Today's value as a marker on a track: green over the normal range, then yellow and red away from it.
        /// `below` and `above` are how far past each bound stays yellow before red; nil keeps that side green,
        /// infinity keeps it yellow. Edge labels show `decimals` digits; 0 snaps the scale to whole numbers.
        case range(value: Double, normalRange: ClosedRange<Double>, below: Double?, above: Double?, decimals: Int = 0)
        /// A value on a track split into VO₂ max fitness zones; `bounds` are the lower bounds of zones 2–5.
        case zones(value: Double, bounds: [Double])
        /// Today from 0:00: hours since midnight and value. A nil domain fits the values.
        case intraday([(hour: Double, value: Double)], domain: ClosedRange<Double>?)

        /// A one-sided range colored like `DayRatings.range`: only the unhealthy side turns yellow, then red.
        static func range(value: Double, normalRange: ClosedRange<Double>, higherIsBetter: Bool, decimals: Int) -> Chart {
            let slight = DayRatings.slightMiss(normalRange)
            return .range(value: value, normalRange: normalRange,
                          below: higherIsBetter ? slight : nil, above: higherIsBetter ? nil : slight, decimals: decimals)
        }

        /// Bar charts sit beside the value on wide cards.
        public var isBars: Bool {
            switch self {
            case .bars, .sleep, .intensity: true
            case .none, .line, .cumulative, .intraday, .progress, .range, .zones: false
            }
        }
    }

    public enum Detail: Sendable {
        case none
        case sleepStages([SleepStage: TimeInterval])
        case workout(WorkoutSummary)
        /// Workouts per day for the last 30 days, oldest first.
        case days([WorkoutDay])
        /// Workout time per sport, in the order shown.
        case sports([WorkoutDay.Sport])
        case vitals([VitalStatus])
        /// A row of small labelled values, e.g. race times.
        case stats([(value: String, label: String)])
        /// A short list of labelled values, each colored by its rating, e.g. health age contributors.
        case rows([(label: String, value: String, rating: DayRating?)])

        /// The value is already in the period line, so the detail takes its space.
        public var replacesValue: Bool {
            switch self {
            case .days, .sports: true
            case .none, .sleepStages, .workout, .vitals, .stats, .rows: false
            }
        }
    }

    public var period: String
    /// Nil means Apple Health has no data for this card.
    public var value: String?
    public var unit: String = ""
    public var comparison: String?
    public var isGoalLearning = false
    public var tone: Tone = .neutral
    /// Colors the value red, yellow or green. Nil keeps it neutral.
    public var rating: DayRating?
    /// Colors the comparison line instead, when it rates something other than the value, e.g. Strain's ratio
    /// ending yesterday under today's load (#279).
    public var comparisonRating: DayRating?
    /// Resources only: when the last heart rate behind the level was measured.
    public var measuredAt: Date?
    /// Strain only: the day's load against an average day. Nil without a max heart rate or heart rate that day.
    public var dayShare: Strain.DayShare?
    public var chart: Chart = .none
    public var detail: Detail = .none
    /// Shown on the detail screen, today only.
    public var recommendation: Recommendation?

    static func noData(period: String) -> CardSnapshot {
        CardSnapshot(period: period, value: nil)
    }

    /// Whether the text and ratings match. Charts aren't compared: a new reading alone would tell them apart.
    func showsSame(as other: CardSnapshot) -> Bool {
        value == other.value && comparison == other.comparison && period == other.period
            && rating == other.rating && comparisonRating == other.comparisonRating
            && dayShare?.text == other.dayShare?.text
    }

    /// A rating colors the value red, yellow or green; otherwise only scored cards color it by tone.
    public func valueStyle(for kind: CardKind) -> CardValueStyle {
        if let rating { return .rated(rating) }
        guard kind.isScore else { return .plain }
        switch tone {
        case .good: return .good
        case .warning: return .warning
        case .neutral: return .plain
        }
    }

    /// The comparison line turns orange on a warning, except on scores, whose value already says it, and when
    /// its own rating is poor, as a fair rating's neutral tone would be.
    public func comparisonWarns(for kind: CardKind) -> Bool {
        if let comparisonRating { return comparisonRating == .poor }
        return tone == .warning && !kind.isScore
    }
}

/// One day's workouts: minutes per sport, longest first.
public nonisolated struct WorkoutDay: Equatable, Sendable {
    public struct Sport: Equatable, Sendable {
        public let name: String
        public let symbol: String
        public var minutes: Double
    }

    public var sports: [Sport] = []
    public var workouts = 0

    public init(sports: [Sport] = [], workouts: Int = 0) {
        self.sports = sports
        self.workouts = workouts
    }

    public var minutes: Double { sports.reduce(0) { $0 + $1.minutes } }

    /// Workouts grouped by the start of their day.
    static func byDay(_ workouts: [WorkoutSummary], calendar: Calendar) -> [Date: WorkoutDay] {
        var result: [Date: WorkoutDay] = [:]
        for workout in workouts {
            let day = calendar.startOfDay(for: workout.start)
            var entry = result[day, default: WorkoutDay()]
            entry.workouts += 1
            let name = workout.name
            if let sport = entry.sports.firstIndex(where: { $0.name == name }) {
                entry.sports[sport].minutes += workout.duration / 60
            } else {
                entry.sports.append(.init(name: name, symbol: workout.symbol, minutes: workout.duration / 60))
            }
            result[day] = entry
        }
        for day in result.keys {
            result[day]?.sports.sort { $0.minutes > $1.minutes }
        }
        return result
    }

    /// Every sport's minutes over all the workouts, longest first and then by name. With more than `limit` sports, the
    /// last row is Other: every sport after the ones above it, whatever its size.
    static func sportTotals(_ workouts: [WorkoutSummary], limit: Int) -> [Sport] {
        let sports = Dictionary(grouping: workouts, by: \.name).map { name, workouts -> Sport in
            let seconds = workouts.reduce(0) { $0 + $1.duration }
            return Sport(name: name, symbol: workouts[0].symbol, minutes: seconds / 60)
        }.sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.name < $1.name }
        guard sports.count > limit else { return sports }
        let other = Sport(name: String(localized: "Other", bundle: .module, comment: "Sports card: the sports after the top three, together"),
                          symbol: "ellipsis", minutes: sports.dropFirst(limit - 1).reduce(0) { $0 + $1.minutes })
        return sports.prefix(limit - 1) + [other]
    }

    /// Up to `limit` sports by the days they appear on, most first.
    public static func topSports(_ days: some Sequence<WorkoutDay>, limit: Int) -> [(name: String, symbol: String)] {
        var counts: [String: (symbol: String, days: Int)] = [:]
        for day in days {
            for sport in day.sports {
                counts[sport.name, default: (sport.symbol, 0)].days += 1
            }
        }
        return counts.sorted { $0.value.days > $1.value.days || ($0.value.days == $1.value.days && $0.key < $1.key) }
            .prefix(limit)
            .map { (name: $0.key, symbol: $0.value.symbol) }
    }
}

public nonisolated struct VitalStatus: Equatable, Sendable {
    public enum State: Sendable { case inRange, outOfRange, calibrating, noData }

    public let name: String
    public let state: State
    /// Green, yellow or red for a measured vital; nil while calibrating or without data.
    public var rating: DayRating?
    /// The card that tapping the vital's tile opens.
    public var card: CardKind

    init(name: String, state: State, rating: DayRating? = nil, card: CardKind) {
        self.name = name
        self.state = state
        self.rating = rating
        self.card = card
    }

    /// The card that shows a vital: HRV for nightly HRV, and Heart Rate, which charts resting heart rate, for RHR.
    public static func card(for metric: QuantityMetric) -> CardKind {
        switch metric {
        case .hrv: .hrvStatus
        case .restingHeartRate: .heartRate
        case .respiratoryRate: .respiratoryRate
        case .oxygenSaturation: .oxygenSaturation
        case .wristTemperature: .wristTemperature
        default: .healthStatus
        }
    }
}
