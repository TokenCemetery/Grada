import Foundation
import GradaDomain

nonisolated extension WorkoutActivityType {
    var name: String {
        switch self {
        case .running: String(localized: "Run", bundle: .module, comment: "Workout type name")
        case .walking: String(localized: "Walk", bundle: .module, comment: "Workout type name")
        case .hiking: String(localized: "Hike", bundle: .module, comment: "Workout type name")
        case .cycling: String(localized: "Ride", bundle: .module, comment: "Workout type name")
        case .swimming: String(localized: "Swim", bundle: .module, comment: "Workout type name")
        case .traditionalStrengthTraining, .functionalStrengthTraining: String(localized: "Strength", bundle: .module, comment: "Workout type name")
        case .highIntensityIntervalTraining: String(localized: "HIIT", bundle: .module, comment: "Workout type name")
        case .yoga: String(localized: "Yoga", bundle: .module, comment: "Workout type name")
        case .rowing: String(localized: "Row", bundle: .module, comment: "Workout type name")
        case .elliptical: String(localized: "Elliptical", bundle: .module, comment: "Workout type name")
        case .crossCountrySkiing, .downhillSkiing: String(localized: "Ski", bundle: .module, comment: "Workout type name")
        case .other: String(localized: "Workout", bundle: .module, comment: "Workout type name")
        }
    }
}

nonisolated extension WorkoutSummary {
    /// The workout's name in the current language, from its type. Stored names stay in the language they were imported
    /// in, so one is shown only when the type is unknown (#196).
    public var name: String {
        activityType.map { WorkoutNames.type(rawType: $0).name } ?? storedName ?? WorkoutActivityType.other.name
    }
}
