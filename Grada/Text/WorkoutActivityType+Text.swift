import Foundation
import GradaDomain

nonisolated extension WorkoutActivityType {
    var name: String {
        switch self {
        case .running: String(localized: "Run", comment: "Workout type name")
        case .walking: String(localized: "Walk", comment: "Workout type name")
        case .hiking: String(localized: "Hike", comment: "Workout type name")
        case .cycling: String(localized: "Ride", comment: "Workout type name")
        case .swimming: String(localized: "Swim", comment: "Workout type name")
        case .traditionalStrengthTraining, .functionalStrengthTraining: String(localized: "Strength", comment: "Workout type name")
        case .highIntensityIntervalTraining: String(localized: "HIIT", comment: "Workout type name")
        case .yoga: String(localized: "Yoga", comment: "Workout type name")
        case .rowing: String(localized: "Row", comment: "Workout type name")
        case .elliptical: String(localized: "Elliptical", comment: "Workout type name")
        case .crossCountrySkiing, .downhillSkiing: String(localized: "Ski", comment: "Workout type name")
        case .other: String(localized: "Workout", comment: "Workout type name")
        }
    }
}

nonisolated extension WorkoutSummary {
    /// The workout's name in the current language, from its type. Stored names stay in the language they were imported
    /// in, so one is shown only when the type is unknown (#196).
    var name: String {
        activityType.map { WorkoutNames.type(rawType: $0).name } ?? storedName ?? WorkoutActivityType.other.name
    }
}
