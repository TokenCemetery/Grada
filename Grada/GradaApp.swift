import GradaData
import GradaDomain
import GradaPresentation
import GradaUI
import os
import SwiftUI
import UserNotifications

@main
struct GradaApp: App {
    @State private var homeModel: HomeModel
    @State private var calendarModel: CalendarModel
    private let healthSource: HealthDataSource
    private let healthRefresh: HealthRefresh
    private let healthImports: any HealthImports
    private let goalStore: GoalStore
    private let homeStore: HomeStore
    private let journalStore: JournalStore
    private let dayPlanStore: DayPlanStore
    private let appDefaults: UserDefaults
#if DEBUG && targetEnvironment(simulator)
    private let healthSeeder = SimulatorHealthSeeder()
#endif

    init() {
        let stores = Self.makeStores()
        let homeStore = stores.homeStore()
        let dayPlans = DayPlanStore(defaults: .standard)
        let (home, calendar, source, goals, refresh, imports) = Self.makeModels(stores: stores, homeStore: homeStore,
                                                                                dayPlans: dayPlans)
        _homeModel = State(initialValue: home)
        _calendarModel = State(initialValue: calendar)
        healthSource = source
        healthRefresh = refresh
        healthImports = imports
        goalStore = goals
        self.homeStore = homeStore
        journalStore = stores.journalStore()
        dayPlanStore = dayPlans
        appDefaults = Self.setupDefaults()
        // Set before launch finishes, so a tap that launched the app still reaches it.
        UNUserNotificationCenter.current().delegate = NotificationRouter.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .defaultAppStorage(appDefaults)
                .environment(homeModel)
                .environment(calendarModel)
                .environment(\.goals, goalStore)
                .environment(\.homeCards, homeStore)
                .environment(\.journal, journalStore)
                .environment(\.dayPlans, dayPlanStore)
                .environment(\.healthSource, healthSource)
                .environment(\.healthRefresh, healthRefresh)
                .environment(\.healthImports, healthImports)
#if DEBUG && targetEnvironment(simulator)
                .environment(\.healthSeeder, healthSeeder)
#endif
        }
    }

    /// See `DataStores`. If the stores on disk can't be opened, the app still launches with an in-memory store
    /// rather than crashing on every launch (#124).
    private static func makeStores() -> DataStores {
        do {
            if !isTestHost && !isFreshSetupTest { return try DataStores.open() }
        } catch {
            Logger(subsystem: "Grada", category: "Storage").fault("Stores unavailable, using memory: \(error.localizedDescription)")
        }
        do {
            return try DataStores.inMemory()
        } catch {
            preconditionFailure("SwiftData can't create an in-memory store: \(error)")
        }
    }

    /// How far imports got, which must describe the store they went into. An in-memory store starts empty on every
    /// launch, so its progress does too; saved progress would skip the history it no longer has, and progress saved
    /// against it would skip history the disk store never got.
    private static func importProgressDefaults(stores: DataStores) -> UserDefaults {
        guard stores.isInMemory else { return .standard }
        let suite = "Grada.inMemoryImport"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        return UserDefaults(suiteName: suite) ?? .standard
    }

    /// Unit tests run inside the app. Skipping iCloud and HealthKit setup there keeps CI from
    /// stalling on the main actor for minutes before the tests can start.
    private static var isTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    private static var isFreshSetupTest: Bool {
#if DEBUG
        ProcessInfo.processInfo.arguments.contains("-FreshSetup")
#else
        false
#endif
    }

    private static func setupDefaults() -> UserDefaults {
        guard isFreshSetupTest, let defaults = UserDefaults(suiteName: "Grada.freshSetupTest") else { return .standard }
        defaults.removePersistentDomain(forName: "Grada.freshSetupTest")
        return defaults
    }

    private static func makeModels(stores: DataStores, homeStore: HomeStore, dayPlans: DayPlanStore)
        -> (HomeModel, CalendarModel, HealthDataSource, GoalStore, HealthRefresh, any HealthImports) {
#if DEBUG
        if (isTestHost && !isFreshSetupTest) || ProcessInfo.processInfo.arguments.contains("-SampleData") {
            let source = SampleDataSource()
            let goals = stores.goalStore(source: source)
            let refresh = HealthRefresh(importer: nil, goals: goals, source: source)
            let imports = NoHealthImports()
            let home = HomeModel(source: source, home: homeStore, goals: goals, imports: imports, healthRefresh: refresh)
            return (home, CalendarModel(source: source), source, goals, refresh, imports)
        }
#endif
        let reader = HealthKitReader()
        // The default order, which Settings › Data Sources › Priority changes per group (#277). Apple Health first:
        // Garmin direct fills what its Apple Health sync leaves out, such as overnight HRV.
        let importer = stores.healthImporter(sources: [reader, GarminSource()],
                                             fitFiles: FITFileSource(deviceLabel: FITImport.deviceLabel),
                                             defaults: importProgressDefaults(stores: stores))
        // Started here, not from a view: iOS may relaunch the app in the background with no UI.
        Task { await importer.startBackgroundUpdates() }
        // One cache for every screen, the notifications and the widgets, so each read is made once (#258).
        let source = CachedHealthSource(base: stores.healthData(sources: importer.liveSources),
                                        cache: importer.readCache)
        let goals = stores.goalStore(source: source)
        let notifier = ReportNotifier(source: source, goals: goals, dayPlans: dayPlans)
        let widgets = WidgetPublisher(source: source, goals: goals)
        // Goals settle before the report and widgets show them, with or without a screen (#311).
        let refresh = HealthRefresh(importer: importer, goals: goals, source: source) {
            await notifier.update()
            await widgets.update()
        }
        let home = HomeModel(source: source, home: homeStore, goals: goals, imports: importer, healthRefresh: refresh)
        return (home, CalendarModel(source: source), source, goals, refresh, importer)
    }
}

extension EnvironmentValues {
    /// Imports and what follows them; set once in `GradaApp`. Nil in previews, which have nothing to refresh.
    @Entry var healthRefresh: HealthRefresh?
}

struct RootView: View {
    @AppStorage(SettingsKey.appearance) private var appearance: Appearance = .system
    @AppStorage(SettingsKey.calendarMetric) private var calendarMetric: CalendarMetric = .health
    @AppStorage(SettingsKey.colorBlindPalette) private var colorBlind = false
    @Environment(\.healthImports) private var imports
    @Environment(\.healthRefresh) private var healthRefresh
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.goals) private var goals
    @Environment(\.homeCards) private var home
    @AppStorage(SettingsKey.didSeedHomeCards) private var didSeedHomeCards = false
    @AppStorage("didStartCalibration") private var didStartCalibration = false
    @State private var tab = Tab.home
    /// On an existing install with no goals, let Apple Health ask before presenting calibration.
    @State private var isAuthorized = false

    private enum Tab { case home, calendar, journal, settings }

    /// Only on a fresh install: someone who removed every card keeps an empty Home.
    private var choosesCards: Bool { !didSeedHomeCards && home.isEmpty }

    /// Fresh installs, and goals still due once Apple Health has been answered.
    private var showsOnboarding: Bool { choosesCards || (isAuthorized && goals.history.isEmpty) }

    var body: some View {
        // In place of the tabs rather than a sheet: Apple Health's permission sheet dismisses a sheet it appears over,
        // which would start onboarding over.
        Group {
            if showsOnboarding {
                OnboardingView(welcomes: choosesCards && !didStartCalibration, choosesGoals: goals.history.isEmpty,
                               choosesCards: choosesCards) {
                    didStartCalibration = true
                }
            } else {
                tabs
            }
        }
        .animation(.default, value: showsOnboarding)
        // Initial too: a tap that launched the app can arrive before this view first draws.
        .onChange(of: NotificationRouter.shared.journalRequests, initial: true) { _, requests in
            if requests > 0 { tab = .journal }
        }
        .environment(\.openCalendar, OpenCalendarAction { metric in
            if let metric { calendarMetric = metric }
            tab = .calendar
        })
        .environment(\.journalRequests, NotificationRouter.shared.journalRequests)
        .preferredColorScheme(appearance.colorScheme)
        .onChange(of: colorBlind) { WidgetPublisher.setColorBlind(colorBlind) }
        // Imports publish after calibration. Setup, edits and weekly reviews can also change targets on their own.
        .onChange(of: goals.history) { previous, current in
            guard previous.isEmpty || GoalMetric.allCases.contains(where: { metric in
                guard let latest = current.latestChange(metric)?.entry,
                      latest.reason != .learning, latest.reason != .calibrated else { return false }
                return previous.latestChange(metric)?.entry != latest
            }) else { return }
            Task { await healthRefresh?.publish() }
        }
        // Cards that iCloud brings from another device count as chosen.
        .onChange(of: home.isEmpty, initial: true) { _, isEmpty in
            if !isEmpty { didSeedHomeCards = true }
        }
        // On every return too: asks again if the permission sheet timed out in the background (#128). A fresh install
        // asks from onboarding instead, once it has said what Grada reads and why.
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active, !choosesCards { Task { await authorizeAndImport() } }
        }
        // Cards that iCloud brings before onboarding has asked skip it, so ask here instead.
        .onChange(of: choosesCards) { _, chooses in
            if !chooses, !didStartCalibration, scenePhase == .active { Task { await authorizeAndImport() } }
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            HomeView()
                .tabItem { Label("Home", systemImage: "house") }
                .tag(Tab.home)
            CalendarView()
                .tabItem { Label("Calendar", systemImage: "calendar") }
                .tag(Tab.calendar)
            JournalView()
                .tabItem { Label("Journal", systemImage: "book") }
                .tag(Tab.journal)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
    }

    private func authorizeAndImport() async {
        await imports.authorize()
        isAuthorized = true
        guard !goals.history.isEmpty else { return }
        // Skipped at launch while the permission sheet was still due.
        await imports.startBackgroundUpdates()
        // Home refreshes on its own, but isn't there yet when a notification opened Journal. Goal reviews wait for one
        // import of recent days (#329).
        if tab != .home { await healthRefresh?.refresh(.appReturned) }
        await imports.importHistoryIfNeeded()
    }
}
