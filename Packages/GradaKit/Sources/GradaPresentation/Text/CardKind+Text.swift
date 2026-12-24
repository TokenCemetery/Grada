import Foundation
import GradaDomain

nonisolated extension CardCategory {
    var title: String {
        switch self {
        case .status: String(localized: "Status", bundle: .module)
        case .sleep: String(localized: "Sleep", bundle: .module)
        case .heart: String(localized: "Heart and vitals", bundle: .module)
        case .activity: String(localized: "Activity", bundle: .module)
        case .training: String(localized: "Training", bundle: .module)
        case .body: String(localized: "Body", bundle: .module, comment: "Card category: weight and body composition")
        case .history: String(localized: "History", bundle: .module)
        }
    }

    /// The Customize section header, a whole phrase so languages can inflect the category.
    public var addTitle: String {
        switch self {
        case .status: String(localized: "Add status", bundle: .module)
        case .sleep: String(localized: "Add sleep", bundle: .module)
        case .heart: String(localized: "Add heart and vitals", bundle: .module)
        case .activity: String(localized: "Add activity", bundle: .module)
        case .training: String(localized: "Add training", bundle: .module)
        case .body: String(localized: "Add body", bundle: .module, comment: "Customize section: cards about weight and body composition")
        case .history: String(localized: "Add history", bundle: .module)
        }
    }
}

nonisolated extension CardVariant {
    public var title: String {
        switch self {
        case .current: String(localized: "Current", bundle: .module, comment: "Card chart variant: today against the goal or normal range")
        case .week: String(localized: "7 days", bundle: .module, comment: "Card chart variant: the last 7 days")
        case .fourWeeks: String(localized: "28 days", bundle: .module, comment: "Card chart variant: the last 28 days")
        }
    }
}

nonisolated extension CardKind {
    public var title: String {
        switch self {
        case .healthStatus: String(localized: "Health Status", bundle: .module)
        case .recovery: String(localized: "Recovery", bundle: .module)
        case .resources: String(localized: "Resources", bundle: .module)
        case .heartRate: String(localized: "Heart Rate", bundle: .module)
        case .sleepDuration, .sleepStages: String(localized: "Sleep", bundle: .module)
        case .sleepNeed: String(localized: "Sleep Need", bundle: .module)
        case .sleepConsistency: String(localized: "Sleep Consistency", bundle: .module)
        case .sleepScore: String(localized: "Sleep Score", bundle: .module)
        case .healthAge: String(localized: "Health Age", bundle: .module)
        case .racePredictor: String(localized: "Race Predictor", bundle: .module)
        case .trainingReadiness: String(localized: "Training Readiness", bundle: .module)
        case .loadFocus: String(localized: "Load Focus", bundle: .module)
        case .restingHeartRate: String(localized: "Resting HR", bundle: .module)
        case .hrv: String(localized: "Nightly HRV", bundle: .module)
        case .hrvStatus: String(localized: "HRV", bundle: .module)
        case .oxygenSaturation: String(localized: "Blood Oxygen", bundle: .module)
        case .respiratoryRate: String(localized: "Respiratory Rate", bundle: .module)
        case .wristTemperature: String(localized: "Wrist Temp", bundle: .module)
        case .steps: String(localized: "Steps", bundle: .module)
        case .activeEnergy: String(localized: "Active Energy", bundle: .module)
        case .exerciseMinutes: String(localized: "Exercise", bundle: .module)
        case .intensityMinutes: String(localized: "Intensity Minutes", bundle: .module)
        case .distance: String(localized: "Distance", bundle: .module)
        case .floors: String(localized: "Floors", bundle: .module)
        case .standHours: String(localized: "Stand Hours", bundle: .module)
        case .dayIntensity: String(localized: "Day Intensity", bundle: .module)
        case .lastWorkout: String(localized: "Last Workout", bundle: .module)
        case .weeklyTraining: String(localized: "Training Volume", bundle: .module)
        case .sports: String(localized: "Sports", bundle: .module, comment: "Card title: workout time per sport")
        case .strain: String(localized: "Load", bundle: .module, comment: "Card title: the day's training load")
        case .recoveryTime: String(localized: "Recovery Time", bundle: .module)
        case .vo2Max: String(localized: "VO₂ Max", bundle: .module)
        case .heartRateRecovery: String(localized: "Recovery Heart Rate", bundle: .module)
        case .weight: String(localized: "Weight", bundle: .module)
        case .bloodPressure: String(localized: "Blood Pressure", bundle: .module)
        case .mobility: String(localized: "Mobility", bundle: .module)
        case .last30Days: String(localized: "Workouts Calendar", bundle: .module)
        }
    }

    /// Shown when Apple Health has no data for this card.
    public var missingDataHint: String {
        // A cuff, not a watch, measures it; the heart category's watch hint would send people the wrong way (#285).
        if self == .bloodPressure {
            return String(localized: "Measure with a blood pressure cuff that saves to Apple Health, or add a reading in the Health app.", bundle: .module)
        }
        return switch category {
        case .heart: String(localized: "Recorded by Apple Watch or a watch that syncs to Apple Health.", bundle: .module)
        case .sleep: String(localized: "Wear a watch to bed or track sleep in a sleep app.", bundle: .module)
        case .activity: String(localized: "Recorded by your iPhone or watch.", bundle: .module)
        case .training, .history: String(localized: "Record a workout on your watch or in a fitness app.", bundle: .module)
        case .body: String(localized: "Weigh yourself on a smart scale that syncs to Apple Health, or add your weight in the Health app.", bundle: .module)
        case .status: String(localized: "Needs heart rate and overnight vitals from Apple Watch or a compatible watch.", bundle: .module)
        }
    }
}

/// How Overall Status and Day Progress name and mark their metrics.
nonisolated extension CardKind {
    public var statusTitle: String {
        switch self {
        case .sleepScore: String(localized: "Sleep", bundle: .module)
        default: title
        }
    }

    public var statusSymbol: String {
        switch self {
        case .strain: "figure.run"
        case .resources: "bolt.fill"
        case .sleepScore: "moon.fill"
        default: symbol
        }
    }

    /// Fixed names for UI tests, whatever the language.
    public var statusIdentifier: String {
        switch self {
        case .strain: "Strain"
        case .resources: "Resources"
        default: "Sleep"
        }
    }
}
