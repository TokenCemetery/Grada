import Foundation
import GradaDomain
import Observation
import os

/// Journal's shown day and what health data says about it: both reports, the cycle day, suggested tags and how
/// tags change the night after. Loads while the screen shows, and again when something a value depends on changes.
@Observable
public final class JournalViewModel {
    /// Start of the shown day.
    public var day: Date {
        didSet {
            if day != oldValue { reload([.reports, .cycleDay, .suggestions]) }
        }
    }
    public private(set) var morning: LoadState<DailyReport> = .loading
    public private(set) var evening: LoadState<DailyReport> = .loading
    /// The days `morning` and `evening` are for: another day's stay on screen, dimmed, while the shown day's load.
    private var morningDay: Date?
    private var eveningDay: Date?
    /// The last 90 nights, for how Alcohol and Caffeine change the night after.
    public private(set) var nights: LoadState<[Date: [TagEffect.Metric: Double]]> = .loading
    private var loadedSuggestions: (day: Date, items: LoadState<[JournalSuggestion]>) = (.distantPast, .loading)
    private var loadedCycleDay: (day: Date, number: LoadState<Int?>) = (.distantPast, .loading)

    /// What loads on its own; a newer load of one replaces the one running.
    enum Section: CaseIterable { case reports, nights, cycleDay, suggestions }
    /// The latest load of each section, for tests to wait on.
    @ObservationIgnored private(set) var loads: [Section: Task<Void, Never>] = [:]
    @ObservationIgnored private var isShown = false
    /// What the latest suggestions load was told about the day before.
    @ObservationIgnored private var suggestedAfterAlcohol = false

    private let source: HealthDataSource
    private let goals: any GoalsStore
    private let journal: any JournalEntriesStore
    private let dayPlans: any DayPlansStore
    private let imports: any HealthImports
    private let calendar: Calendar
    private let reportCache = ReportCache()
    private let logger = Logger(subsystem: "Grada", category: "JournalViewModel")

    public init(source: HealthDataSource, goals: any GoalsStore, journal: any JournalEntriesStore,
         dayPlans: any DayPlansStore, imports: any HealthImports, calendar: Calendar = .autoupdatingCurrent) {
        self.source = source
        self.goals = goals
        self.journal = journal
        self.dayPlans = dayPlans
        self.imports = imports
        self.calendar = calendar
        day = calendar.startOfDay(for: .now)
    }

    public var today: Date { calendar.startOfDay(for: .now) }
    public var morningIsStale: Bool { morningDay != nil && morningDay != day }
    public var eveningIsStale: Bool { eveningDay != nil && eveningDay != day }
    public var hasShownDaysReports: Bool { morningDay == day && eveningDay == day }

    /// Tags health data suggests for the shown day; loading while another day's are held.
    public var suggestions: LoadState<[JournalSuggestion]> { loadedSuggestions.day == day ? loadedSuggestions.items : .loading }

    /// The shown day's cycle day from periods logged in Apple Health; read-only (#137).
    public var cycleDay: LoadState<Int?> { loadedCycleDay.day == day ? loadedCycleDay.number : .loading }

    /// Each compared tag's line on the night after, from every logged day and the loaded nights. A day with only
    /// removed tags still gets a key: it was journaled (#239).
    public var effectCaptions: [JournalTag: String] {
        guard let nights = nights.value else { return [:] }
        var logged: [String: Set<JournalTag>] = [:]
        for entry in journal.entries {
            var tags = logged[entry.dayKey] ?? []
            if let tag = entry.tag { tags.insert(tag) }
            logged[entry.dayKey] = tags
        }
        return TagEffect.effects(logged: logged, nights: nights, calendar: calendar).mapValues(TagEffect.caption)
    }

    private var alcoholDayBefore: Bool {
        let key = DayKey.make(calendar.dayStart(byAdding: -1, to: day), calendar: calendar)
        return journal.entries.contains { $0.dayKey == key && $0.tag == .alcohol }
    }

    // MARK: - Events

    public func appeared() {
        isShown = true
        reload(Section.allCases)
    }

    public func disappeared() {
        isShown = false
        for load in loads.values { load.cancel() }
    }

    /// New Health data was saved.
    public func importsChanged() { reload(Section.allCases) }

    public func goalsChanged() { reload([.reports]) }

    public func journalChanged() {
        if alcoholDayBefore != suggestedAfterAlcohol { reload([.suggestions]) }
    }

    /// Left on the day that was today, the screen would log the new day's tags on yesterday (#160).
    public func calendarDayChanged() {
        if day == calendar.dayStart(byAdding: -1, to: today) { day = today }
    }

    public func showToday() { day = today }

    // MARK: - Loading

    /// Nothing while the screen is hidden: appearing loads everything.
    private func reload(_ sections: [Section]) {
        guard isShown else { return }
        for section in sections {
            loads[section]?.cancel()
            if section == .suggestions { suggestedAfterAlcohol = alcoholDayBefore }
            loads[section] = Task {
                // Two changes at once replace the first load before it starts; it then reads nothing.
                guard !Task.isCancelled else { return }
                await load(section)
            }
        }
    }

    private func load(_ section: Section) async {
        let day = day
        switch section {
        case .reports:
            await loadReports()
        case .nights:
            let state = await LoadState.reading("nights", logger: logger) { try await TagEffect.nights(source: source) }
            guard let state, !Task.isCancelled else { return }
            nights = state
        case .cycleDay:
            let state = await LoadState.reading("cycle day", logger: logger) {
                try await Cycle.day(on: day, source: source, calendar: calendar, now: .now)
            }
            guard let state, !Task.isCancelled else { return }
            loadedCycleDay = (day, state)
        case .suggestions:
            let state = await LoadState.reading("suggestions", logger: logger) {
                try await JournalSuggestion.load(day: day, alcoholDayBefore: suggestedAfterAlcohol, source: source,
                                                 calendar: calendar)
            }
            guard let state, !Task.isCancelled else { return }
            loadedSuggestions = (day, state)
        }
    }

    /// Both reports at once, each shown as soon as it's in; then the day before, so the previous-day button finds
    /// it ready (#257).
    private func loadReports() async {
        let day = day
        let inputs = ReportCache.Inputs(revision: imports.revision, goals: goals.history, today: today)
        await withTaskGroup(of: (DailyReport.Kind, LoadState<DailyReport>?).self) { group in
            for kind in [DailyReport.Kind.morning, .evening] {
                group.addTask { (kind, await self.report(kind, day: day, inputs: inputs)) }
            }
            for await (kind, state) in group where !Task.isCancelled {
                guard let state else { continue }
                switch kind {
                case .morning: (morning, morningDay) = (state, day)
                case .evening: (evening, eveningDay) = (state, day)
                }
            }
        }
        guard !Task.isCancelled else { return }
        let previous = calendar.dayStart(byAdding: -1, to: day)
        for kind in [DailyReport.Kind.morning, .evening] {
            _ = await report(kind, day: previous, inputs: inputs)
        }
    }

    private func report(_ kind: DailyReport.Kind, day: Date, inputs: ReportCache.Inputs) async -> LoadState<DailyReport>? {
        await LoadState.reading(kind == .morning ? "morning report" : "evening report", logger: logger) {
            try await reportCache.report(kind, day: day, inputs: inputs, source: source, dayPlans: dayPlans,
                                         calendar: calendar)
        }
    }
}
