import Foundation
import GradaDomain

nonisolated extension TagEffect {
    /// One line for under the tag: the changes beyond the usual variation, or what's still missing.
    static func caption(_ rows: [Row]) -> String {
        guard rows.contains(where: { $0.change != .notEnough }) else {
            let logged = rows.map(\.nightsWith).max() ?? 0
            return logged < minimumNights ? String(localized: "Night after: \(logged) of \(minimumNights) days logged")
                : String(localized: "Night after: needs more nights to compare")
        }
        let changes = rows.compactMap { row -> String? in
            guard case .changed(let difference) = row.change else { return nil }
            let shown = row.metric.shownSize(difference)
            let size = switch row.metric {
            case .hrv: String(localized: "\(Int(shown)) ms")
            case .sleepingHeartRate: String(localized: "\(Int(shown)) bpm")
            case .sleep, .rem, .deep, .awake: DurationText.hoursMinutes(shown)
            }
            return "\(row.metric.title) \(difference > 0 ? "↑" : "↓") \(size)"
        }
        return changes.isEmpty ? String(localized: "Night after: no clear change")
            : String(localized: "Night after: \(changes.joined(separator: " · "))")
    }
}

nonisolated extension TagEffect.Metric {
    var title: String {
        switch self {
        case .hrv: String(localized: "HRV")
        case .sleepingHeartRate: String(localized: "Sleeping HR")
        case .sleep: String(localized: "Sleep")
        case .rem: String(localized: "REM")
        case .deep: String(localized: "Deep sleep")
        case .awake: String(localized: "Awake", comment: "Sleep stage: time awake during the night")
        }
    }
}
