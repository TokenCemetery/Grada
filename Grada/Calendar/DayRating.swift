import SwiftUI

nonisolated extension DayRating {
    var title: String {
        switch self {
        case .good: String(localized: "Good")
        case .fair: String(localized: "Fair")
        case .poor: String(localized: "Poor")
        }
    }

    func fill(colorBlind: Bool) -> Color {
        switch (self, colorBlind) {
        case (.good, false): .green
        case (.fair, false): .yellow
        case (.poor, false): .red
        case (.good, true): .blue
        case (.fair, true): .orange
        case (.poor, true): .primary
        }
    }

    /// Text drawn on top of `fill`.
    func foreground(colorBlind: Bool) -> Color {
        switch (self, colorBlind) {
        case (.good, false), (.fair, false), (.fair, true): .black
        case (.poor, false), (.good, true): .white
        case (.poor, true): Color(.systemBackground)
        }
    }
}

/// What the calendar shows: how days are drawn and which cards a day's sheet holds.
nonisolated enum CalendarMetric: String, CaseIterable, Identifiable {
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

    var id: String { rawValue }

    /// Also reads the metrics and types the calendar had before, so a saved choice lands on its new type.
    init?(rawValue: String) {
        switch rawValue {
        case "health", "healthStatus", "hrv", "restingHeartRate": self = .health
        case "recovery", "sleep": self = .recovery
        case "activity", "training", "steps": self = .activity
        case "workouts": self = .workouts
        case "cycle": self = .cycle
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .health: String(localized: "Health")
        case .recovery: String(localized: "Recovery")
        case .activity: String(localized: "Activity")
        case .workouts: String(localized: "Workouts")
        case .cycle: String(localized: "Cycle", comment: "Calendar type: the menstrual cycle")
        }
    }

    /// Health, Recovery and Activity colour days red, yellow or green; Workouts draws sports, Cycle period days.
    var isRated: Bool { self == .health || self == .recovery || self == .activity }

    /// The day sheet's cards, in order. Activity and Workouts add the day's workouts on top; Cycle shows only the day's flow and cycle day.
    var kinds: [CardKind] {
        switch self {
        case .health: [.healthStatus, .hrvStatus, .heartRate, .oxygenSaturation, .respiratoryRate, .wristTemperature]
        case .recovery: [.recovery, .resources, .sleepStages, .sleepNeed, .sleepConsistency]
        case .activity: [.steps, .activeEnergy, .intensityMinutes, .distance, .weeklyTraining, .vo2Max]
        case .workouts, .cycle: []
        }
    }
}
