import Foundation

/// What the calendar shows: how days are drawn and which cards a day's sheet holds.
public nonisolated enum CalendarMetric: String, CaseIterable, Identifiable, Sendable {
    /// Vitals against their normal range.
    case health
    /// The recovery score, which already covers sleep.
    case recovery
    /// The better of steps and active energy against the day's goals (#192, #306).
    case activity
    /// Each day's sports, like the Workouts Calendar card (#195); not rated.
    case workouts
    /// Logged periods and cycle days from Apple Health, with sleeping wrist temperature (#137). Only with Female as
    /// the profile's sex.
    case cycle

    public var id: String { rawValue }

    /// Also reads the metrics and types the calendar had before, so a saved choice lands on its new type.
    public init?(rawValue: String) {
        switch rawValue {
        case "health", "healthStatus", "hrv", "restingHeartRate": self = .health
        case "recovery", "sleep": self = .recovery
        case "activity", "training", "steps": self = .activity
        case "workouts": self = .workouts
        case "cycle": self = .cycle
        default: return nil
        }
    }

    /// Health, Recovery and Activity colour days red, yellow or green; Workouts draws sports, Cycle period days.
    public var isRated: Bool { self == .health || self == .recovery || self == .activity }

    /// The day sheet's cards, in order. Activity and Workouts add the day's workouts on top; Cycle shows only the day's flow and cycle day.
    public var kinds: [CardKind] {
        switch self {
        case .health: [.healthStatus, .hrvStatus, .heartRate, .oxygenSaturation, .respiratoryRate, .wristTemperature]
        case .recovery: [.recovery, .resources, .sleepStages, .sleepNeed, .sleepConsistency]
        case .activity: [.steps, .activeEnergy, .intensityMinutes, .distance, .weeklyTraining, .vo2Max]
        case .workouts, .cycle: []
        }
    }
}
