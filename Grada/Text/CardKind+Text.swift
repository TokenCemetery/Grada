import Foundation
import GradaDomain

nonisolated extension CardCategory {
    var title: String {
        switch self {
        case .status: String(localized: "Status")
        case .sleep: String(localized: "Sleep")
        case .heart: String(localized: "Heart and vitals")
        case .activity: String(localized: "Activity")
        case .training: String(localized: "Training")
        case .body: String(localized: "Body", comment: "Card category: weight and body composition")
        case .history: String(localized: "History")
        }
    }

    /// The Customize section header, a whole phrase so languages can inflect the category.
    var addTitle: String {
        switch self {
        case .status: String(localized: "Add status")
        case .sleep: String(localized: "Add sleep")
        case .heart: String(localized: "Add heart and vitals")
        case .activity: String(localized: "Add activity")
        case .training: String(localized: "Add training")
        case .body: String(localized: "Add body", comment: "Customize section: cards about weight and body composition")
        case .history: String(localized: "Add history")
        }
    }
}

nonisolated extension CardVariant {
    var title: String {
        switch self {
        case .current: String(localized: "Current", comment: "Card chart variant: today against the goal or normal range")
        case .week: String(localized: "7 days", comment: "Card chart variant: the last 7 days")
        case .fourWeeks: String(localized: "28 days", comment: "Card chart variant: the last 28 days")
        }
    }
}

nonisolated extension CardKind {
    var title: String {
        switch self {
        case .healthStatus: String(localized: "Health Status")
        case .recovery: String(localized: "Recovery")
        case .resources: String(localized: "Resources")
        case .heartRate: String(localized: "Heart Rate")
        case .sleepDuration, .sleepStages: String(localized: "Sleep")
        case .sleepNeed: String(localized: "Sleep Need")
        case .sleepConsistency: String(localized: "Sleep Consistency")
        case .sleepScore: String(localized: "Sleep Score")
        case .healthAge: String(localized: "Health Age")
        case .racePredictor: String(localized: "Race Predictor")
        case .trainingReadiness: String(localized: "Training Readiness")
        case .loadFocus: String(localized: "Load Focus")
        case .restingHeartRate: String(localized: "Resting HR")
        case .hrv: String(localized: "Nightly HRV")
        case .hrvStatus: String(localized: "HRV")
        case .oxygenSaturation: String(localized: "Blood Oxygen")
        case .respiratoryRate: String(localized: "Respiratory Rate")
        case .wristTemperature: String(localized: "Wrist Temp")
        case .steps: String(localized: "Steps")
        case .activeEnergy: String(localized: "Active Energy")
        case .exerciseMinutes: String(localized: "Exercise")
        case .intensityMinutes: String(localized: "Intensity Minutes")
        case .distance: String(localized: "Distance")
        case .floors: String(localized: "Floors")
        case .standHours: String(localized: "Stand Hours")
        case .dayIntensity: String(localized: "Day Intensity")
        case .lastWorkout: String(localized: "Last Workout")
        case .weeklyTraining: String(localized: "Training Volume")
        case .sports: String(localized: "Sports", comment: "Card title: workout time per sport")
        case .strain: String(localized: "Load", comment: "Card title: the day's training load")
        case .recoveryTime: String(localized: "Recovery Time")
        case .vo2Max: String(localized: "VO₂ Max")
        case .heartRateRecovery: String(localized: "Recovery Heart Rate")
        case .weight: String(localized: "Weight")
        case .bloodPressure: String(localized: "Blood Pressure")
        case .mobility: String(localized: "Mobility")
        case .last30Days: String(localized: "Workouts Calendar")
        }
    }

    /// Shown when Apple Health has no data for this card.
    var missingDataHint: String {
        // A cuff, not a watch, measures it; the heart category's watch hint would send people the wrong way (#285).
        if self == .bloodPressure {
            return String(localized: "Measure with a blood pressure cuff that saves to Apple Health, or add a reading in the Health app.")
        }
        return switch category {
        case .heart: String(localized: "Recorded by Apple Watch or a watch that syncs to Apple Health.")
        case .sleep: String(localized: "Wear a watch to bed or track sleep in a sleep app.")
        case .activity: String(localized: "Recorded by your iPhone or watch.")
        case .training, .history: String(localized: "Record a workout on your watch or in a fitness app.")
        case .body: String(localized: "Weigh yourself on a smart scale that syncs to Apple Health, or add your weight in the Health app.")
        case .status: String(localized: "Needs heart rate and overnight vitals from Apple Watch or a compatible watch.")
        }
    }
}

/// How Overall Status and Day Progress name and mark their metrics.
nonisolated extension CardKind {
    var statusTitle: String {
        switch self {
        case .sleepScore: String(localized: "Sleep")
        default: title
        }
    }

    var statusSymbol: String {
        switch self {
        case .strain: "figure.run"
        case .resources: "bolt.fill"
        case .sleepScore: "moon.fill"
        default: symbol
        }
    }

    /// Fixed names for UI tests, whatever the language.
    var statusIdentifier: String {
        switch self {
        case .strain: "Strain"
        case .resources: "Resources"
        default: "Sleep"
        }
    }
}
