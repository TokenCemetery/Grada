import Foundation
import GradaDomain

nonisolated extension SourceGroup {
    public var title: String {
        switch self {
        case .sleep: String(localized: "Sleep", bundle: .module)
        case .heartRate: String(localized: "Heart Rate", bundle: .module)
        case .overnightVitals: String(localized: "HRV and Overnight Vitals", bundle: .module)
        case .activity: String(localized: "Activity", bundle: .module)
        case .workouts: String(localized: "Workouts", bundle: .module)
        case .body: String(localized: "Body", bundle: .module)
        }
    }

    /// Everything the group's order applies to: its `DataKind`s, and what follows it without a kind of its own (#341).
    public var contents: [String] {
        let kinds = DataKind.allCases.filter { SourceGroup($0) == self }.map(\.title)
        return switch self {
        // Its one kind has the group's own name, so name what a night holds instead.
        case .sleep: [String(localized: "Sleep Stages", bundle: .module), String(localized: "Bedtime and Wake-Up Time", bundle: .module)]
        case .heartRate: [String(localized: "Heart Rate Through the Day", bundle: .module)] + kinds
        case .overnightVitals, .activity, .workouts, .body: kinds
        }
    }
}
