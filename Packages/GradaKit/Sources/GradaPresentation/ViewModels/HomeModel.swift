import Foundation
import GradaDomain
import Observation
import os

/// Loads Home's cards, and decides when: the view forwards what happened, and only the cards it affects reload.
@Observable
public final class HomeModel {
    /// Failed only without an earlier value; a card that has one keeps it. A card not here hasn't loaded yet.
    public private(set) var states: [CardID: LoadState<CardSnapshot>] = [:]
    /// The values of the cards that have one.
    var snapshots: [CardID: CardSnapshot] { states.compactMapValues(\.value) }
    /// No day with any reading and no workout in the last year, as of the last reload; false until one has
    /// checked (#280).
    private(set) var hasNoData = false
    /// Refreshes running now: launch and a return to the app can overlap a pull to refresh.
    private var refreshes = 0
    public var isRefreshing: Bool { refreshes > 0 }

    private let source: HealthDataSource
    private let home: any HomeCardsStore
    private let goals: any GoalsStore
    private let imports: any HealthImports
    private let healthRefresh: any HealthRefreshing
    /// The longest history any card reads (VO₂ max), so one fetch of stored rows serves every card (#121).
    public static let cardDays = 90
    private let logger = Logger(subsystem: "Grada", category: "HomeModel")
    /// The latest reload that asked for each card. Reloads overlap (imports, goals, the profile, pull to refresh),
    /// and one that started earlier, with older data or goals, can finish later (#168).
    @ObservationIgnored private(set) var latestReload: [CardID: Int] = [:]
    @ObservationIgnored private var reloads = 0
    /// What the latest event started, for tests to wait on.
    @ObservationIgnored private(set) var eventWork: Task<Void, Never>?
    /// As the view last passed them: they're a setting, which views read.
    @ObservationIgnored private var topCards = TopCards.initial
    /// Whether Home has built its cards since launch. Home's first-load task runs again whenever its tab appears.
    @ObservationIgnored private var didFirstLoad = false

    public init(source: HealthDataSource, home: any HomeCardsStore, goals: any GoalsStore, imports: any HealthImports,
         healthRefresh: any HealthRefreshing) {
        self.source = source
        self.home = home
        self.goals = goals
        self.imports = imports
        self.healthRefresh = healthRefresh
    }

    /// With no stored goals or cards and nothing to import, for previews and tests.
    public convenience init(source: HealthDataSource) {
        self.init(source: source, home: NoHomeCards(), goals: NoGoals(), imports: NoHealthImports(),
                  healthRefresh: NoHealthRefresh())
    }

    /// Every card Home shows or draws from: the top cards', then the grid's.
    private var shownCards: [CardID] { topCards.shown.flatMap(\.cards) + home.cards }

    /// Nothing imported yet and nothing importing: an empty read can't tell denied access from missing records, so
    /// Home points to both instead of waiting for data that may never come (#280). `hasNoData` is only set once a
    /// reload has finished, and cards whose reads fail with access denied never load, so it doesn't wait for them.
    public var showsEmptyGuide: Bool {
        hasNoData && !isRefreshing && imports.historyProgress == nil && imports.importing.isEmpty
    }

    // MARK: - Events

    /// Loads once per launch: Home appears each time its tab is chosen, with nothing new to show (#268).
    public func appeared(topCards: TopCards) async {
        self.topCards = topCards
        guard !didFirstLoad else { return }
        // Data already imported first: the import can take minutes on launch while the history imports or the
        // permission sheet waits, and Health Status has no other way in (#178).
        await reloadShown()
        // Leaving the tab cancels the task; the next visit then loads again.
        if !Task.isCancelled { didFirstLoad = true }
        await refresh(.newData)
    }

    public func pulledToRefresh() async {
        await refresh(.userRefresh)
    }

    /// A backstop for changes the sources didn't report; cards reload only if it finds any (#268).
    public func returnedToApp() {
        eventWork = Task { await refresh(.appReturned) }
    }

    /// Midnight, also when it passed while the app was suspended: "Today" and "last n days" mean other days now.
    public func timeChanged() {
        eventWork = Task {
            await healthRefresh.reviewGoals()
            await reloadShown()
        }
    }

    public func cardsChanged(from old: [CardID], to new: [CardID]) {
        home.removeDuplicates()
        loadMissing(new.filter { !old.contains($0) })
    }

    public func topCardsChanged(_ topCards: TopCards) {
        self.topCards = topCards
        loadMissing(topCards.shown.flatMap(\.cards))
    }

    /// New Health data was saved.
    public func importsChanged() { eventWork = Task { await reloadShown() } }

    public func goalsChanged() { eventWork = Task { await reloadShown() } }

    /// Age and sex entered in Settings › Profile change many cards' zones and ratings.
    public func enteredProfileChanged() { eventWork = Task { await reloadShown() } }

    private func loadMissing(_ cards: [CardID]) {
        let missing = cards.filter { states[$0]?.value == nil }
        if !missing.isEmpty { eventWork = Task { await reload(missing, goals: goals.history) } }
    }

    private func reloadShown() async { await reload(shownCards, goals: goals.history) }

    private func refresh(_ reason: RecentImportReason) async {
        refreshes += 1
        defer { refreshes -= 1 }
        // The import, then the goal reviews it may complete (#311).
        await healthRefresh.refresh(reason)
        // Other refreshes reload through revision and goal changes. Pull-to-refresh always reads afresh (#268).
        if reason == .userRefresh {
            imports.clearReadCache()
            await reloadShown()
        }
    }

    // MARK: - Profile

    /// What Apple Health says about the user, for the read-only profile in Settings.
    public func loadProfile() async -> HealthProfile {
        do { return try await HealthProfile.load(from: source) }
        catch {
            logger.error("Loading profile failed: \(error.localizedDescription)")
            return HealthProfile()
        }
    }

    /// Whether a source such as Apple Health provides age and sex, so what's entered in Settings › Profile isn't used.
    public func sourcesProvideProfile() -> (age: Bool, sex: Bool) {
        source.providesProfile()
    }

    // MARK: - Loading

    /// Rebuilds the cards from data already imported.
    public func reload(_ cards: [CardID], goals: GoalHistory) async {
        reloads += 1
        let reload = reloads
        for card in cards { latestReload[card] = reload }
        var builder: SnapshotBuilder
        do { builder = SnapshotBuilder(source: try await source.withDaysLoaded(Self.cardDays)) }
        catch {
            // Each card then fetches for itself.
            logger.error("Loading stored days failed: \(error.localizedDescription)")
            builder = SnapshotBuilder(source: source)
        }
        builder.goals = goals
        await withTaskGroup(of: (CardID, LoadState<CardSnapshot>?).self) { group in
            for card in Set(cards) {
                group.addTask { [logger, builder] in
                    (card, await LoadState.reading(card.kind.rawValue, logger: logger) {
                        try await builder.snapshot(for: card.kind, variant: card.variant)
                    })
                }
            }
            for await (card, state) in group where latestReload[card] == reload {
                // After a failure the last good snapshot stays; the next refresh retries.
                guard let state, !state.isFailed || states[card]?.value == nil else { continue }
                states[card] = state
            }
        }
        do {
            let empty = try await Self.isEmpty(source)
            // An older reload finishing late mustn't overwrite a newer answer.
            if reload == reloads { hasNoData = empty }
        } catch {
            logger.error("Checking for any data failed: \(error.localizedDescription)")
        }
    }

    /// Reloads Home's cards when the detail screen of `kind` worked out something else for `day` than Home shows.
    /// Live data such as heart rate can arrive without an import that reloads Home (#268), and the other cards read
    /// it too, so all of them reload. Does nothing while they agree, or for a past day.
    func reloadIfOutdated(_ kind: CardKind, shown snapshot: CardSnapshot, on day: Date, goals: GoalHistory) async {
        guard Calendar.current.isDateInToday(day) else { return }
        // Detail screens show the current variant; a 7-day card differs from it without being old. Day Intensity's
        // only card is saved as 7-day but shows the same as its detail screen.
        let card = CardID(kind: kind, variant: kind == .dayIntensity ? .week : .current)
        guard let onHome = snapshots[card], !onHome.showsSame(as: snapshot) else { return }
        await reload(Array(snapshots.keys), goals: goals)
    }

    /// Off the main thread, like the cards' reads. Empty until a usable reading is stored, a workout is, or the
    /// sources have heart rate or sleep from the last day, which is read live and not stored (#280). A live read
    /// that fails, with Health access denied or a source offline, has nothing to show, so it doesn't hide the guide.
    @concurrent nonisolated static func isEmpty(_ source: HealthDataSource, now: Date = .now) async throws -> Bool {
        guard try await !source.hasReadings(), try await source.workouts(days: 365).isEmpty else { return false }
        let lastDay = DateInterval(start: now.addingTimeInterval(-24 * 3600), end: now)
        guard (try? await source.heartRate(in: lastDay))?.isEmpty ?? true else { return false }
        return (try? await source.sleepPeriods(in: lastDay))?.isEmpty ?? true
    }
}
