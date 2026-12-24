import Foundation
import GradaDomain
import Observation
import os

/// Loads what one metric's detail screen shows. Each section has its own load state, so one failed read doesn't
/// hide the others.
@Observable
public final class MetricDetailViewModel {
    public let route: MetricRoute
    public var period: TrendPeriod = .month
    public private(set) var snapshot: LoadState<CardSnapshot> = .loading
    /// Loaded as nil while calibrating or without data.
    public private(set) var trend: LoadState<Trend?> = .loading
    public private(set) var extraTrends: LoadState<[Trend]> = .loading
    /// Loaded as nil when the card has no breakdown, or nothing to show for the day.
    public private(set) var breakdown: LoadState<Breakdown?> = .loading
    /// Loaded as nil when nothing the card uses has a known origin.
    public private(set) var origins: LoadState<[(kind: DataKind, origins: [DataOrigin])]?> = .loading
    /// Loaded as nil when no night has a reading. Stays loading for cards that don't show HRV sources.
    public private(set) var hrvSources: LoadState<HRVSourceSummary?> = .loading

    var kind: CardKind { route.kind }
    public var day: Date { calendar.startOfDay(for: route.day ?? .now) }
    public var breakdownTitle: String {
        if case .loaded(let breakdown?) = breakdown { breakdown.title }
        else { Breakdown.failedTitle(for: kind, day: day, source: source, calendar: calendar) }
    }

    private let baseSource: HealthDataSource
    private let goals: any GoalsStore
    private let homeModel: HomeModel
    private let calendar: Calendar
    private let logger = Logger(subsystem: "Grada", category: "MetricDetailViewModel")
    /// As it looked at the end of the shown day.
    private var source: HealthDataSource { PastDaySource.asOf(day, base: baseSource, calendar: calendar) }

    /// Cards comparing last night's HRV with the nights before it (#286).
    private static let showsHRVSources: Set<CardKind> = [.healthStatus, .recovery]

    public init(route: MetricRoute, source: HealthDataSource, goals: any GoalsStore, homeModel: HomeModel,
         calendar: Calendar = .autoupdatingCurrent) {
        self.route = route
        baseSource = source
        self.goals = goals
        self.homeModel = homeModel
        self.calendar = calendar
    }

    /// The card and where its data came from: everything that doesn't follow the period.
    public func load() async {
        var builder = SnapshotBuilder.forDay(day, source: baseSource, calendar: calendar)
        builder.goals = goals.history
        if let state = await LoadState.reading(kind.rawValue, logger: logger, { try await builder.snapshot(for: kind) }) {
            snapshot = state
            if let shown = state.value {
                // Its own task, so going back doesn't cancel Home's reload.
                let (homeModel, kind, day, goals) = (homeModel, kind, day, builder.goals)
                Task { await homeModel.reloadIfOutdated(kind, shown: shown, on: day, goals: goals) }
            }
        }
        if let state = await LoadState.reading("origins", logger: logger, {
            let all = try await baseSource.origins()
            let used = kind.dataKinds.compactMap { kind in all[kind].map { (kind: kind, origins: $0) } }
            return used.isEmpty ? nil : used
        }) {
            origins = state
        }
        guard Self.showsHRVSources.contains(kind) else { return }
        if let state = await LoadState.reading("HRV sources", logger: logger, {
            // The night the card shows and the baseline nights before it, as the card compares them: until last
            // night has data the card shows the one before, and Health Status's baseline is then a night shorter.
            let previous = try await builder.showsPreviousNight(kind)
            let baseline = SnapshotBuilder.baselineNights - (previous && kind == .healthStatus ? 1 : 0)
            let all = try await source.overnightHRVSources(days: SnapshotBuilder.baselineNights + 2)
            return HRVSourceSummary.make(all, showsPreviousNight: previous, baselineNights: baseline)
        }) {
            hrvSources = state
        }
    }

    /// The trends and the breakdown for `period`. The previous period's stay until each is in.
    public func loadPeriod() async {
        let (period, day, source, history) = (period, day, source, goals.history)
        var builder = TrendBuilder(source: source, calendar: calendar)
        builder.goals = history
        // Reads don't all stop when cancelled, so an earlier period's can finish after a later one's.
        guard let state = await LoadState.reading("trend", logger: logger, { try await builder.trend(for: kind, period: period) }),
              period == self.period else { return }
        trend = state
        if let state = await LoadState.reading("extra trends", logger: logger, {
            try await builder.extraTrends(for: kind, period: period)
        }), period == self.period {
            extraTrends = state
        }
        if let state = await LoadState.reading("breakdown", logger: logger, {
            try await Breakdown.load(for: kind, day: day, period: period, source: source, calendar: calendar, goals: history)
        }), period == self.period {
            breakdown = state
        }
    }
}
