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

nonisolated extension WorkoutNames {
    /// A stored workout's name in the current language and its symbol, from its `HKWorkoutActivityType` raw value.
    /// Stored names stay in the language they were imported in, so they aren't shown when the type is known (#196).
    static func info(rawType: Int) -> (name: String, symbol: String) {
        info(for: WorkoutActivityType(rawValue: rawType) ?? .other)
    }

    static func info(for type: WorkoutActivityType) -> (name: String, symbol: String) {
        (type.name, type.symbol)
    }
}
