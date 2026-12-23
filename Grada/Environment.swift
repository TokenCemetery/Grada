import GradaDomain
import SwiftUI

/// Switches to the Calendar tab, optionally with a metric selected. Inside the calendar's day sheet it
/// closes the sheet instead, since the calendar is already showing.
struct OpenCalendarAction {
    let action: (CalendarMetric?) -> Void
    func callAsFunction(_ metric: CalendarMetric? = nil) { action(metric) }
}

extension EnvironmentValues {
    @Entry var openCalendar = OpenCalendarAction { _ in }
    /// Grows with each tapped report notification; set in `RootView`.
    @Entry var journalRequests = 0
    /// The same data source the Home cards use; set once in `GradaApp`.
    @Entry var healthSource: HealthDataSource = SampleDataSource()
    /// Import state and actions for screens; set once in `GradaApp`. Does nothing in previews and with sample data (#312).
    @Entry var healthImports: any HealthImports = NoHealthImports()
    /// The stores `GradaApp` creates; empty in previews.
    @Entry var goals: any GoalsStore = NoGoals()
    @Entry var homeCards: any HomeCardsStore = NoHomeCards()
    @Entry var journal: any JournalEntriesStore = NoJournal()
#if DEBUG && targetEnvironment(simulator)
    /// Nil in previews.
    @Entry var healthSeeder: (any HealthSeeding)?
#endif
}
