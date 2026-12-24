import Foundation
import GradaDomain

nonisolated extension TagEffect {
    /// One line for under the tag: the changes beyond the usual variation, or what's still missing.
    static func caption(_ rows: [Row]) -> String {
        guard rows.contains(where: { $0.change != .notEnough }) else {
            let logged = rows.map(\.nightsWith).max() ?? 0
            return logged < minimumNights ? String(localized: "Night after: \(logged) of \(minimumNights) days logged", bundle: .module)
                : String(localized: "Night after: needs more nights to compare", bundle: .module)
        }
        let changes = rows.compactMap { row -> String? in
            guard case .changed(let difference) = row.change else { return nil }
            let shown = row.metric.shownSize(difference)
            let size = switch row.metric {
            case .hrv: String(localized: "\(Int(shown)) ms", bundle: .module)
            case .sleepingHeartRate: String(localized: "\(Int(shown)) bpm", bundle: .module)
            case .sleep, .rem, .deep, .awake: DurationText.hoursMinutes(shown)
            }
            return "\(row.metric.title) \(difference > 0 ? "↑" : "↓") \(size)"
        }
        return changes.isEmpty ? String(localized: "Night after: no clear change", bundle: .module)
            : String(localized: "Night after: \(changes.joined(separator: " · "))", bundle: .module)
    }
}

nonisolated extension TagEffect.Metric {
    var title: String {
        switch self {
        case .hrv: String(localized: "HRV", bundle: .module)
        case .sleepingHeartRate: String(localized: "Sleeping HR", bundle: .module)
        case .sleep: String(localized: "Sleep", bundle: .module)
        case .rem: String(localized: "REM", bundle: .module)
        case .deep: String(localized: "Deep sleep", bundle: .module)
        case .awake: String(localized: "Awake", bundle: .module, comment: "Sleep stage: time awake during the night")
        }
    }
}
