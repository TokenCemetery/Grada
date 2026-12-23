import Foundation
import GradaDomain

nonisolated extension DataKind {
    var title: String {
        switch self {
        case .restingHeartRate: String(localized: "Resting Heart Rate")
        case .hrv: String(localized: "Heart Rate Variability")
        case .overnightHRV: String(localized: "HRV and Heart Rate While Asleep")
        case .oxygenSaturation: String(localized: "Blood Oxygen")
        case .respiratoryRate: String(localized: "Respiratory Rate")
        case .wristTemperature: String(localized: "Wrist Temperature")
        case .vo2Max: String(localized: "VO₂ Max")
        case .bodyMass: String(localized: "Weight")
        case .bodyFat: String(localized: "Body Fat Percentage")
        case .leanBodyMass: String(localized: "Lean Body Mass")
        case .height: String(localized: "Height")
        case .bloodPressureSystolic: String(localized: "Systolic Blood Pressure")
        case .bloodPressureDiastolic: String(localized: "Diastolic Blood Pressure")
        case .walkingSpeed: String(localized: "Walking Speed")
        case .walkingStepLength: String(localized: "Walking Step Length")
        case .walkingAsymmetry: String(localized: "Walking Asymmetry")
        case .walkingSteadiness: String(localized: "Walking Steadiness")
        case .sleep: String(localized: "Sleep")
        case .steps: String(localized: "Steps")
        case .activeEnergy: String(localized: "Active Energy")
        case .exerciseMinutes: String(localized: "Exercise Minutes")
        case .distance: String(localized: "Walking and Running Distance")
        case .floors: String(localized: "Floors Climbed")
        case .standHours: String(localized: "Stand Hours")
        case .workouts: String(localized: "Workouts")
        }
    }
}
