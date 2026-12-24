import Foundation

/// Metrics the user has a goal for. The raw value is persisted, so don't rename cases.
public nonisolated enum GoalMetric: String, CaseIterable, Identifiable, Sendable {
    case steps, floors, activeEnergy, sleep, intensityMinutes, workouts

    public var id: String { rawValue }

    /// Weekly goals are judged on the week's total; daily goals day by day.
    public var isWeekly: Bool { self == .intensityMinutes || self == .workouts }

    /// Goal increment. Sleep is in seconds.
    public var step: Double {
        switch self {
        case .steps: 250
        case .floors, .workouts: 1
        case .activeEnergy: 10
        case .intensityMinutes: 5
        case .sleep: 15 * 60
        }
    }

    public var limits: ClosedRange<Double> {
        switch self {
        case .steps: 250...30_000
        case .floors: 1...100
        case .activeEnergy: 10...3_000
        case .intensityMinutes: 5...1_000
        case .workouts: 1...14
        case .sleep: 5 * 3600...11 * 3600
        }
    }

    public var optionalGuidance: Double? { self == .intensityMinutes ? IntensityMinutes.weeklyTarget : nil }

    public func rounded(_ value: Double) -> Double {
        min(max((value / step).rounded() * step, limits.lowerBound), limits.upperBound)
    }
}

/// Starting goals for people with different needs. Sleep isn't part of a preset: it follows Sleep need.
public nonisolated enum GoalPreset: String, CaseIterable, Identifiable, Sendable {
    case gentle, balanced, active, athlete

    public var id: String { rawValue }

    public var goals: [GoalMetric: Double] {
        switch self {
        case .gentle: [.steps: 5_000, .floors: 5, .intensityMinutes: 150, .activeEnergy: 250, .workouts: 2]
        case .balanced: [.steps: 7_500, .floors: 10, .intensityMinutes: 150, .activeEnergy: 400, .workouts: 3]
        case .active: [.steps: 10_000, .floors: 15, .intensityMinutes: 225, .activeEnergy: 600, .workouts: 4]
        case .athlete: [.steps: 12_500, .floors: 20, .intensityMinutes: 300, .activeEnergy: 800, .workouts: 5]
        }
    }
}

/// One goal change. `effectiveFrom` is the start of the first day it applies to.
public nonisolated struct GoalEntry: Equatable, Sendable {
    /// The raw value is persisted, so don't rename cases.
    public enum Reason: String, Sendable { case preset, lastWeek, automatic, edit, learning, calibrated }

    public let metric: GoalMetric
    public let value: Double
    public let effectiveFrom: Date
    public let reason: Reason
    public var observationCount = 0
    public var review: GoalReview?

    public init(metric: GoalMetric, value: Double, effectiveFrom: Date, reason: Reason, observationCount: Int = 0,
                review: GoalReview? = nil) {
        self.metric = metric
        self.value = value
        self.effectiveFrom = effectiveFrom
        self.reason = reason
        self.observationCount = observationCount
        self.review = review
    }
}

public nonisolated struct GoalReview: Equatable, Sendable {
    public let boundary: Date
    public let strongWeeks: Int

    public init(boundary: Date, strongWeeks: Int) {
        self.boundary = boundary
        self.strongWeeks = strongWeeks
    }
}

/// Every goal change, so past days are rated against the goal they had.
public nonisolated struct GoalHistory: Equatable, Sendable {
    /// Oldest first.
    private(set) var entries: [GoalEntry]
    public var calendar: Calendar = .current

    public init(_ entries: [GoalEntry] = [], calendar: Calendar = .current) {
        self.entries = entries.sorted { $0.effectiveFrom < $1.effectiveFrom }
        self.calendar = calendar
    }

    public var isEmpty: Bool { entries.isEmpty }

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
    public func value(_ metric: GoalMetric, on day: Date) -> Double? {
        entry(metric, on: day)?.value
    }

    public func isLearning(_ metric: GoalMetric, on day: Date) -> Bool {
        entry(metric, on: day)?.reason == .learning
    }

    public func learningProgress(_ metric: GoalMetric, on day: Date) -> GoalCalibration? {
        guard let entry = entry(metric, on: day), entry.reason == .learning else { return nil }
        return GoalCalibration(metric: metric, value: entry.value, observationCount: entry.observationCount)
    }

    public func latestStrongWeek(_ metric: GoalMetric) -> Date? {
        guard let review = entries.last(where: { $0.metric == metric })?.review, review.strongWeeks == 1 else { return nil }
        return review.boundary
    }

    /// The latest change and the value before it, for "Raised from 8,000 to 8,500 on 10 Nov".
    public func latestChange(_ metric: GoalMetric) -> (entry: GoalEntry, previous: Double?)? {
        let changes = entries.filter { $0.metric == metric }
        guard let latest = changes.last else { return nil }
        return (latest, changes.dropLast().last?.value)
    }
}
