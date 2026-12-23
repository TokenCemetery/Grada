import SwiftUI

/// Switches to the Calendar tab, optionally with a metric selected. Inside the calendar's day sheet it
/// closes the sheet instead, since the calendar is already showing.
struct OpenCalendarAction {
    let action: (CalendarMetric?) -> Void
    func callAsFunction(_ metric: CalendarMetric? = nil) { action(metric) }
}

extension EnvironmentValues {
    @Entry var openCalendar = OpenCalendarAction { _ in }
    /// The same data source the Home cards use; set once in `RootView`.
    @Entry var healthSource: HealthDataSource = SampleDataSource()
    /// Imports and what follows them; set once in `GradaApp`. Nil in previews, which have nothing to refresh.
    @Entry var healthRefresh: HealthRefresh?
}
