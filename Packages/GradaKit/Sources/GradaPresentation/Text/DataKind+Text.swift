import Foundation
import GradaDomain

nonisolated extension DataKind {
    public var title: String {
        switch self {
        case .restingHeartRate: String(localized: "Resting Heart Rate", bundle: .module)
        case .hrv: String(localized: "Heart Rate Variability", bundle: .module)
        case .overnightHRV: String(localized: "HRV and Heart Rate While Asleep", bundle: .module)
        case .oxygenSaturation: String(localized: "Blood Oxygen", bundle: .module)
        case .respiratoryRate: String(localized: "Respiratory Rate", bundle: .module)
        case .wristTemperature: String(localized: "Wrist Temperature", bundle: .module)
        case .vo2Max: String(localized: "VO₂ Max", bundle: .module)
        case .bodyMass: String(localized: "Weight", bundle: .module)
        case .bodyFat: String(localized: "Body Fat Percentage", bundle: .module)
        case .leanBodyMass: String(localized: "Lean Body Mass", bundle: .module)
        case .height: String(localized: "Height", bundle: .module)
        case .bloodPressureSystolic: String(localized: "Systolic Blood Pressure", bundle: .module)
        case .bloodPressureDiastolic: String(localized: "Diastolic Blood Pressure", bundle: .module)
        case .walkingSpeed: String(localized: "Walking Speed", bundle: .module)
        case .walkingStepLength: String(localized: "Walking Step Length", bundle: .module)
        case .walkingAsymmetry: String(localized: "Walking Asymmetry", bundle: .module)
        case .walkingSteadiness: String(localized: "Walking Steadiness", bundle: .module)
        case .sleep: String(localized: "Sleep", bundle: .module)
        case .steps: String(localized: "Steps", bundle: .module)
        case .activeEnergy: String(localized: "Active Energy", bundle: .module)
        case .exerciseMinutes: String(localized: "Exercise Minutes", bundle: .module)
        case .distance: String(localized: "Walking and Running Distance", bundle: .module)
        case .floors: String(localized: "Floors Climbed", bundle: .module)
        case .standHours: String(localized: "Stand Hours", bundle: .module)
        case .workouts: String(localized: "Workouts", bundle: .module)
        }
    }
}
