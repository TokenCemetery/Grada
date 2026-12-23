import GradaData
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
    /// The same data source the Home cards use; set once in `RootView`.
    @Entry var healthSource: HealthDataSource = SampleDataSource()
    /// Imports and what follows them; set once in `GradaApp`. Nil in previews, which have nothing to refresh.
    @Entry var healthRefresh: HealthRefresh?
    /// Import state and actions for screens; set once in `GradaApp`. Does nothing in previews and with sample data (#312).
    @Entry var healthImports: any HealthImports = NoHealthImports()
}

extension HomeModel {
    /// With empty stores in memory and nothing to import, for previews and tests.
    convenience init(source: HealthDataSource) {
        let stores = try! DataStores.inMemory()
        let goals = stores.goalStore(source: source)
        self.init(source: source, home: stores.homeStore(), goals: goals, imports: NoHealthImports(),
                  healthRefresh: HealthRefresh(importer: nil, goals: goals, source: source))
    }
}

extension View {
    /// The stores `GradaApp` creates, empty and in memory, for previews.
    func previewStores() -> some View {
        let stores = try! DataStores.inMemory()
        return environment(stores.goalStore(source: SampleDataSource()))
            .environment(stores.homeStore())
            .environment(stores.journalStore())
    }
}
