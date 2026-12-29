#if os(iOS)
import GradaDomain
import SwiftUI

/// Switches to the Calendar tab, optionally with a metric selected. Inside the calendar's day sheet it
/// closes the sheet instead, since the calendar is already showing.
public struct OpenCalendarAction {
    let action: (CalendarMetric?) -> Void

    public init(action: @escaping (CalendarMetric?) -> Void) {
        self.action = action
    }

    func callAsFunction(_ metric: CalendarMetric? = nil) { action(metric) }
}

extension EnvironmentValues {
    @Entry public var openCalendar = OpenCalendarAction { _ in }
    /// Grows with each tapped report notification; set in `RootView`.
    @Entry public var journalRequests = 0
    /// The same data source the Home cards use; set once in `GradaApp`.
    @Entry public var healthSource: HealthDataSource = SampleDataSource()
    /// Import state and actions for screens; set once in `GradaApp`. Does nothing in previews and with sample data (#312).
    @Entry public var healthImports: any HealthImports = NoHealthImports()
    /// The stores `GradaApp` creates; empty in previews.
    @Entry public var goals: any GoalsStore = NoGoals()
    @Entry public var homeCards: any HomeCardsStore = NoHomeCards()
    @Entry public var journal: any JournalEntriesStore = NoJournal()
    @Entry public var dayPlans: any DayPlansStore = InMemoryDayPlans()
    /// Nil in previews, or if its store can't be opened.
    @Entry public var zeppCapture: (any ZeppCapturing)?
#if DEBUG && targetEnvironment(simulator)
    /// Nil in previews.
    @Entry public var healthSeeder: (any HealthSeeding)?
#endif
}
#endif
