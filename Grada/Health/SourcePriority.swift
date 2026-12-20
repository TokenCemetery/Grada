import Foundation

/// Groups of data whose order of sources the user sets in Settings › Data Source › Priority (#277). Readings that
/// belong together share a group, so one device supplies them: a night's stages and timing, or the vitals Recovery
/// compares. Heart rate while asleep has no `DataKind` of its own: it shares `.overnightHRV` and its order, so the
/// night's HRV and heart rate come from one device. Raw values are stored by `SourcePriority`, so they must never
/// change.
nonisolated enum SourceGroup: String, CaseIterable, Identifiable {
    case sleep, heartRate, overnightVitals, activity, workouts, body

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sleep: String(localized: "Sleep")
        case .heartRate: String(localized: "Heart Rate")
        case .overnightVitals: String(localized: "HRV and Overnight Vitals")
        case .activity: String(localized: "Activity")
        case .workouts: String(localized: "Workouts")
        case .body: String(localized: "Body")
        }
    }

    init(_ kind: DataKind) {
        self = switch kind {
        case .sleep: .sleep
        case .restingHeartRate: .heartRate
        case .hrv, .overnightHRV, .oxygenSaturation, .respiratoryRate, .wristTemperature: .overnightVitals
        case .steps, .activeEnergy, .exerciseMinutes, .distance, .floors, .standHours: .activity
        case .workouts, .vo2Max: .workouts
        case .bodyMass, .bodyFat, .leanBodyMass, .height, .bloodPressureSystolic, .bloodPressureDiastolic,
             .walkingSpeed, .walkingStepLength, .walkingAsymmetry, .walkingSteadiness: .body
        }
    }

    init(_ metric: QuantityMetric) { self.init(DataKind(metric)) }
}

/// The user's order of sources per `SourceGroup`, kept on this device as `HealthSource.id`s. Groups the user never
/// reordered follow the order sources are listed in, so nothing changes until they move one.
nonisolated enum SourcePriority {
    static let key = "sourcePriority"

    /// `known`, in the user's order for `group`: the sources they ranked first, then the rest as listed. A source
    /// they never ranked, such as a newly added connection, comes last, so adding one doesn't change any number;
    /// a ranked source that's no longer known is skipped.
    static func order(_ group: SourceGroup, of known: [String], defaults: UserDefaults) -> [String] {
        let saved = saved(defaults)[group.rawValue, default: []].filter(known.contains)
        return saved + known.filter { !saved.contains($0) }
    }

    static func set(_ order: [String], for group: SourceGroup, defaults: UserDefaults) {
        var all = saved(defaults)
        all[group.rawValue] = order
        defaults.set(all, forKey: key)
    }

    private static func saved(_ defaults: UserDefaults) -> [String: [String]] {
        defaults.dictionary(forKey: key) as? [String: [String]] ?? [:]
    }
}
