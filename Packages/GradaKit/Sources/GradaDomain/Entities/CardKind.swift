import Foundation

public nonisolated enum CardSize: Sendable {
    /// One column.
    case square
    /// Two columns with a square beside it when one is available, otherwise the full width.
    case wide
    /// Like wide, but two squares tall: two stacked squares sit beside it when available.
    case big
}

public nonisolated enum CardCategory: CaseIterable, Sendable {
    case status, sleep, heart, activity, training, body, history

    /// Also colors the icon on the widgets.
    public var tint: CardTint {
        switch self {
        case .status: .green
        case .sleep: .indigo
        case .heart: .red
        case .activity: .green
        case .training: .orange
        case .body: .purple
        case .history: .teal
        }
    }
}

/// What a card's chart shows. The raw value is persisted, so don't rename cases.
public nonisolated enum CardVariant: String, CaseIterable, Sendable {
    /// Today against the goal or the personal normal range.
    case current
    /// The last 7 days, today last.
    case week
    /// The last 28 days, today last, against the 28 days before.
    case fourWeeks
}

/// One card on Home: a metric and the variant it shows. A metric can sit on Home once per variant.
public nonisolated struct CardID: Hashable, Identifiable, Sendable {
    public let kind: CardKind
    public var variant: CardVariant = .current

    public init(kind: CardKind, variant: CardVariant = .current) {
        self.kind = kind
        self.variant = variant
    }

    public var id: Self { self }

    /// Every card the user can add, one per metric and variant.
    public static var gallery: [CardID] {
        CardKind.gallery.flatMap { kind in kind.variants.map { CardID(kind: kind, variant: $0) } }
    }
}

/// Every card the home screen can show. The raw value is persisted, so don't rename cases.
public nonisolated enum CardKind: String, CaseIterable, Identifiable, Sendable {
    case healthStatus, recovery, resources, healthAge
    case sleepDuration, sleepStages, sleepNeed, sleepConsistency, sleepScore
    case heartRate, restingHeartRate, hrv, hrvStatus, oxygenSaturation, respiratoryRate, wristTemperature
    case steps, activeEnergy, exerciseMinutes, intensityMinutes, distance, floors, standHours, dayIntensity
    case lastWorkout, weeklyTraining, sports, strain, recoveryTime, vo2Max, racePredictor, trainingReadiness, loadFocus
    case heartRateRecovery
    case weight
    case bloodPressure
    case mobility
    case last30Days

    public var id: String { rawValue }

    /// Cards the user can add or remove. Health status is pinned on top.
    public static var gallery: [CardKind] { allCases.filter { $0 != .healthStatus && !$0.isRetired } }

    /// Cards no longer offered. HRV (the 7-night status) replaced them, and Health status already flags a
    /// single night's HRV or resting heart rate. Saved copies disappear from Home; the cases stay because
    /// the raw value is persisted.
    public var isRetired: Bool { self == .restingHeartRate || self == .hrv }

    /// The card that shows a retired card's input now: HRV for nightly HRV, and Heart Rate, which shows and
    /// charts resting heart rate, for Resting HR.
    public var replacement: CardKind? {
        switch self {
        case .hrv: .hrvStatus
        case .restingHeartRate: .heartRate
        default: nil
        }
    }

    /// Cards where today and the last 7 days answer different questions offer both; the rest only Current.
    public var variants: [CardVariant] {
        switch self {
        case .steps, .activeEnergy, .exerciseMinutes, .distance, .floors, .standHours, .hrvStatus, .wristTemperature:
            [.current, .week]
        case .sleepDuration, .recovery, .dayIntensity:
            [.week]
        case .weeklyTraining, .sports:
            [.week, .fourWeeks]
        default:
            [.current]
        }
    }

    /// The variant matching what the card showed before variants existed, so cards saved then keep their look.
    public var defaultVariant: CardVariant {
        switch self {
        case .exerciseMinutes, .distance, .standHours, .sleepDuration, .wristTemperature, .recovery, .hrvStatus, .dayIntensity,
             .weeklyTraining, .sports:
            .week
        default:
            .current
        }
    }

    public var symbol: String {
        switch self {
        case .healthStatus: "checkmark.shield"
        case .recovery: "arrow.clockwise.heart"
        case .resources: "battery.75percent"
        case .heartRate: "heart.circle"
        case .sleepDuration, .sleepStages: "moon.zzz"
        case .sleepNeed: "bed.double"
        case .sleepConsistency: "clock.arrow.circlepath"
        case .sleepScore: "moon.stars"
        case .healthAge: "hourglass"
        case .racePredictor: "flag.checkered"
        case .trainingReadiness: "gauge.with.dots.needle.67percent"
        case .loadFocus: "chart.bar.xaxis"
        case .restingHeartRate: "heart"
        case .hrv: "waveform.path.ecg"
        case .hrvStatus: "waveform.path.ecg.rectangle"
        case .oxygenSaturation: "drop"
        case .respiratoryRate: "lungs"
        case .wristTemperature: "thermometer.medium"
        case .steps: "figure.walk"
        case .activeEnergy: "flame"
        case .exerciseMinutes: "figure.run"
        case .intensityMinutes: "bolt.circle"
        case .distance: "point.topleft.down.to.point.bottomright.curvepath"
        case .floors: "stairs"
        case .standHours: "figure.stand"
        case .dayIntensity: "figure.walk.motion"
        case .lastWorkout: "stopwatch"
        case .weeklyTraining: "chart.bar"
        case .sports: "chart.pie"
        case .strain: "bolt.horizontal.circle"
        case .recoveryTime: "timer"
        case .vo2Max: "bolt.heart"
        case .heartRateRecovery: "arrow.down.heart"
        case .weight: "scalemass"
        case .bloodPressure: "heart.text.square"
        case .mobility: "figure.walk.motion"
        case .last30Days: "calendar"
        }
    }

    public var category: CardCategory {
        switch self {
        case .healthStatus, .recovery, .resources, .healthAge: .status
        case .sleepDuration, .sleepStages, .sleepNeed, .sleepConsistency, .sleepScore: .sleep
        case .heartRate, .restingHeartRate, .hrv, .hrvStatus, .oxygenSaturation, .respiratoryRate, .wristTemperature: .heart
        case .steps, .activeEnergy, .exerciseMinutes, .intensityMinutes, .distance, .floors, .standHours, .dayIntensity: .activity
        case .lastWorkout, .weeklyTraining, .sports, .strain, .recoveryTime, .vo2Max, .racePredictor, .trainingReadiness, .loadFocus,
             .heartRateRecovery: .training
        case .weight: .body
        case .bloodPressure: .heart
        case .mobility: .activity
        case .last30Days: .history
        }
    }

    /// Scores color their value by how good it is; plain metrics stay neutral.
    public var isScore: Bool {
        switch self {
        case .healthStatus, .recovery, .resources, .hrvStatus: true
        default: false
        }
    }

    /// Wide cards whose value sits on the title row, just left of the icon, leaving the full width below for details.
    public var valueBesideTitle: Bool {
        switch self {
        case .racePredictor: true
        default: false
        }
    }

    public var size: CardSize {
        switch self {
        case .healthStatus, .sleepStages, .lastWorkout, .racePredictor, .loadFocus, .sports: .wide
        case .last30Days: .big
        default: .square
        }
    }
}
