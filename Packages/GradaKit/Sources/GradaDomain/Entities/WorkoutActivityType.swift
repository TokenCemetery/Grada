import Foundation

/// The workout types Grada names. Raw values are `HKWorkoutActivityType`'s and are stored with every workout, so they
/// must never change; a stored value outside this list shows as a generic workout.
public nonisolated enum WorkoutActivityType: Int, CaseIterable, Sendable {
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

    public var symbol: String {
        switch self {
        case .running: "figure.run"
        case .walking: "figure.walk"
        case .hiking: "figure.hiking"
        case .cycling: "figure.outdoor.cycle"
        case .swimming: "figure.pool.swim"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "figure.strengthtraining.traditional"
        case .highIntensityIntervalTraining: "figure.highintensity.intervaltraining"
        case .yoga: "figure.yoga"
        case .rowing: "figure.rower"
        case .elliptical: "figure.elliptical"
        case .crossCountrySkiing, .downhillSkiing: "figure.skiing.downhill"
        case .other: "figure.mixed.cardio"
        }
    }
}

public nonisolated enum WorkoutNames {
    /// The type for a stored `HKWorkoutActivityType` raw value: a generic workout for one Grada doesn't name.
    public static func type(rawType: Int) -> WorkoutActivityType {
        WorkoutActivityType(rawValue: rawType) ?? .other
    }

    /// A type for each symbol workouts have.
    private static let named: [WorkoutActivityType] = [.running, .walking, .hiking, .cycling, .swimming,
                                                       .traditionalStrengthTraining, .highIntensityIntervalTraining,
                                                       .yoga, .rowing, .elliptical, .downhillSkiing, .other]

    /// The type for a symbol saved before workouts stored their type; nil for a symbol no type has.
    /// Only for those older workouts: symbols are a display choice and may change.
    public static func rawType(symbol: String) -> Int? {
        named.first { $0.symbol == symbol }?.rawValue
    }
}
