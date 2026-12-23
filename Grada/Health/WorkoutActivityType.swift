import Foundation

/// The workout types Grada names. Raw values are `HKWorkoutActivityType`'s and are stored with every workout, so they
/// must never change; a stored value outside this list shows as a generic workout.
nonisolated enum WorkoutActivityType: Int, CaseIterable {
    case cycling = 13
    case elliptical = 16
    case functionalStrengthTraining = 20
    case hiking = 24
    case rowing = 35
    case running = 37
    case swimming = 46
    case traditionalStrengthTraining = 50
    case walking = 52
    case yoga = 57
    case crossCountrySkiing = 60
    case downhillSkiing = 61
    case highIntensityIntervalTraining = 63
    case other = 3000
}

nonisolated enum WorkoutNames {
    /// A stored workout's name in the current language and its symbol, from its `HKWorkoutActivityType` raw value.
    /// Stored names stay in the language they were imported in, so they aren't shown when the type is known (#196).
    static func info(rawType: Int) -> (name: String, symbol: String) {
        info(for: WorkoutActivityType(rawValue: rawType) ?? .other)
    }

    /// A type for each symbol `info` gives.
    private static let named: [WorkoutActivityType] = [.running, .walking, .hiking, .cycling, .swimming,
                                                       .traditionalStrengthTraining, .highIntensityIntervalTraining,
                                                       .yoga, .rowing, .elliptical, .downhillSkiing, .other]

    /// The type for a symbol saved before workouts stored their type; nil for a symbol `info` doesn't give.
    /// Only for those older workouts: symbols are a display choice and may change.
    static func rawType(symbol: String) -> Int? {
        named.first { info(for: $0).symbol == symbol }?.rawValue
    }

    static func info(for type: WorkoutActivityType) -> (name: String, symbol: String) {
        switch type {
        case .running: (String(localized: "Run", comment: "Workout type name"), "figure.run")
        case .walking: (String(localized: "Walk", comment: "Workout type name"), "figure.walk")
        case .hiking: (String(localized: "Hike", comment: "Workout type name"), "figure.hiking")
        case .cycling: (String(localized: "Ride", comment: "Workout type name"), "figure.outdoor.cycle")
        case .swimming: (String(localized: "Swim", comment: "Workout type name"), "figure.pool.swim")
        case .traditionalStrengthTraining, .functionalStrengthTraining: (String(localized: "Strength", comment: "Workout type name"), "figure.strengthtraining.traditional")
        case .highIntensityIntervalTraining: (String(localized: "HIIT", comment: "Workout type name"), "figure.highintensity.intervaltraining")
        case .yoga: (String(localized: "Yoga", comment: "Workout type name"), "figure.yoga")
        case .rowing: (String(localized: "Row", comment: "Workout type name"), "figure.rower")
        case .elliptical: (String(localized: "Elliptical", comment: "Workout type name"), "figure.elliptical")
        case .crossCountrySkiing, .downhillSkiing: (String(localized: "Ski", comment: "Workout type name"), "figure.skiing.downhill")
        case .other: (String(localized: "Workout", comment: "Workout type name"), "figure.mixed.cardio")
        }
    }
}
