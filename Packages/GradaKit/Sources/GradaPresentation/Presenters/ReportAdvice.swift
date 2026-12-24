import Foundation
import GradaDomain

/// Journal's Recommendations card: the half of the day that's current, then the advice that holds all day. Until
/// the evening report's time it's the morning's follow-ups, focus and training; from then on the evening's
/// follow-up, tonight's bedtime, what drained Resources and what tomorrow needs. Past days have none of it.
public enum ReportAdvice {
    public enum Row: Equatable {
        /// How earlier advice went, from the report that judged it.
        case followUp(String, DailyReport.Kind)
        /// A small heading above it for the focus and training, e.g. "Tonight".
        case recommendation(Recommendation, caption: String?)
        case resources(String)
        case tomorrow(String)
    }

    /// Nil reports are still loading.
    public static func rows(morning: DailyReport?, evening: DailyReport?) -> [Row] {
        var rows: [Row] = []
        var advice = Recommendations.dailyFirst((morning?.recommendations ?? []) + (evening?.recommendations ?? [])) { $0.readsSame(as: $1) }
        if let evening, evening.isEvening {
            rows += evening.followUps.map { .followUp($0, .evening) }
            if let focus = evening.focus { rows.append(.recommendation(focus, caption: String(localized: "Tonight", bundle: .module))) }
            if let recap = evening.resourcesRecap { rows.append(.resources(recap)) }
            if let tomorrow = evening.tomorrow { rows.append(.tomorrow(tomorrow)) }
        } else if let morning {
            rows += morning.followUps.map { .followUp($0, .morning) }
            if var focus = morning.focus {
                // A steps focus and the Steps card's advice are one goal: the focus takes the card's, which keeps
                // the target and adds what's left, so the walking advice and its pace show once (#282).
                if focus.dailyOrder == Recommendations.stepsOrder, let index = advice.firstIndex(where: { $0.dailyOrder == Recommendations.stepsOrder }) {
                    focus = advice.remove(at: index)
                }
                rows.append(.recommendation(focus, caption: String(localized: "Today's Focus", bundle: .module)))
            }
            if let training = morning.training { rows.append(.recommendation(training, caption: String(localized: "Training", bundle: .module))) }
        }
        // Both reports take Strain's, so each is listed once.
        rows += advice.map { .recommendation($0, caption: nil) }
        return rows
    }
}
