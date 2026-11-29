import Foundation

/// Journal's Recommendations card: the half of the day that's current, then the advice that holds all day. Until
/// the evening report's time it's the morning's follow-ups, focus and training; from then on the evening's
/// follow-up, tonight's bedtime, what drained Resources and what tomorrow needs. Past days have none of it.
enum ReportAdvice {
    enum Row: Equatable {
        /// How earlier advice went, from the report that judged it.
        case followUp(String, DailyReport.Kind)
        /// A small heading above it for the focus and training, e.g. "Tonight".
        case recommendation(Recommendation, caption: String?)
        case resources(String)
        case tomorrow(String)
    }

    /// Nil reports are still loading.
    static func rows(morning: DailyReport?, evening: DailyReport?) -> [Row] {
        var rows: [Row] = []
        if let evening, evening.isEvening {
            rows += evening.followUps.map { .followUp($0, .evening) }
            if let focus = evening.focus { rows.append(.recommendation(focus, caption: String(localized: "Tonight"))) }
            if let recap = evening.resourcesRecap { rows.append(.resources(recap)) }
            if let tomorrow = evening.tomorrow { rows.append(.tomorrow(tomorrow)) }
        } else if let morning {
            rows += morning.followUps.map { .followUp($0, .morning) }
            if let focus = morning.focus { rows.append(.recommendation(focus, caption: String(localized: "Today's Focus"))) }
            if let training = morning.training { rows.append(.recommendation(training, caption: String(localized: "Training"))) }
        }
        // Both reports take Strain's, so each is listed once.
        rows += Recommendations.dailyFirst((morning?.recommendations ?? []) + (evening?.recommendations ?? []))
            .map { .recommendation($0, caption: nil) }
        return rows
    }
}
