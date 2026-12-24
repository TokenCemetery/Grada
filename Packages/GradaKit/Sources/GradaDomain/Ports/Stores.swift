import Foundation

/// The goals screens read and change. Injected as `EnvironmentValues.goals`; like the other stores here, the
/// observable state still drives views through the protocol.
@MainActor
public protocol GoalsStore: AnyObject {
    /// Every stored goal change, kept up to date with the store.
    var history: GoalHistory { get }

    func calibration() async throws -> [GoalMetric: GoalCalibration]
    /// First-run setup also accepts an empty result after a failed read. Existing goals keep their ownership.
    func finishCalibration(_ calibration: [GoalMetric: GoalCalibration]) throws
    /// Replaces the activity goals supplied by a preset, starting today.
    func start(with goals: [GoalMetric: Double], reason: GoalEntry.Reason) throws
    /// The user's own value, holding for a week before automatic adjustment continues from it.
    func edit(_ metric: GoalMetric, to value: Double) throws
}

/// The Home layout: the saved cards and their positions. Injected as `EnvironmentValues.homeCards`.
@MainActor
public protocol HomeCardsStore: AnyObject {
    /// The saved cards this version knows, in Home's order.
    var cards: [CardID] { get }
    /// Whether nothing is stored, not even a card this version doesn't know.
    var isEmpty: Bool { get }

    /// Reads the store itself, so cards that arrived a moment ago count.
    func hasSavedCards() throws -> Bool
    /// Saves the persona's cards as a fresh Home.
    func seed(_ persona: CardPersona) throws
    /// Adds `card` after every saved card.
    func add(_ card: CardID)
    /// Deletes `removed` and numbers the cards that remain in their order.
    func delete(_ removed: [CardID])
    /// Numbers `ordered` from 0 in their order.
    func reorder(_ ordered: [CardID])
    /// Keeps the first of each kind and variant.
    func removeDuplicates()
}

/// The journal's logged tags. Injected as `EnvironmentValues.journal`.
@MainActor
public protocol JournalEntriesStore: AnyObject {
    /// Every logged tag of every day, kept up to date with the store.
    var entries: [LoggedTag] { get }

    /// The day's entries by tag.
    func entries(on day: Date) -> [JournalTag: LoggedTag]
    /// Marks the tag for the day, or removes it if it's already marked.
    func toggle(_ tag: JournalTag, on day: Date)
    func setAmount(_ amount: Double, for tag: JournalTag, on day: Date)
}

/// What the reports suggested for each day, for later reports to follow up on. Injected as `EnvironmentValues.dayPlans`.
@MainActor
public protocol DayPlansStore: AnyObject, Sendable {
    func plan(for day: Date, calendar: Calendar) -> DayPlan?
    /// Saves the morning part if it is new or supersedes the saved one, by `DayPlan.replaceMorning`. Returns the day's
    /// plan either way.
    @discardableResult
    func saveMorning(_ plan: DayPlan, for day: Date, goals: GoalHistory, calendar: Calendar) -> DayPlan
    /// Saved each time the evening report loads, so it's the latest one the user saw.
    func saveBedtime(_ bedtime: Date, for day: Date, calendar: Calendar)
}

/// For previews: no goals, and nothing kept.
@MainActor
public final class NoGoals: GoalsStore {
    public init() {}

    public var history: GoalHistory { GoalHistory() }
    public func calibration() async throws -> [GoalMetric: GoalCalibration] { [:] }
    public func finishCalibration(_ calibration: [GoalMetric: GoalCalibration]) throws {}
    public func start(with goals: [GoalMetric: Double], reason: GoalEntry.Reason) throws {}
    public func edit(_ metric: GoalMetric, to value: Double) throws {}
}

/// For previews: no cards, and nothing kept.
@MainActor
public final class NoHomeCards: HomeCardsStore {
    public init() {}

    public var cards: [CardID] { [] }
    public var isEmpty: Bool { true }
    public func hasSavedCards() throws -> Bool { false }
    public func seed(_ persona: CardPersona) throws {}
    public func add(_ card: CardID) {}
    public func delete(_ removed: [CardID]) {}
    public func reorder(_ ordered: [CardID]) {}
    public func removeDuplicates() {}
}

/// For previews: no tags, and nothing kept.
@MainActor
public final class NoJournal: JournalEntriesStore {
    public init() {}

    public var entries: [LoggedTag] { [] }
    public func entries(on day: Date) -> [JournalTag: LoggedTag] { [:] }
    public func toggle(_ tag: JournalTag, on day: Date) {}
    public func setAmount(_ amount: Double, for tag: JournalTag, on day: Date) {}
}

/// For previews and tests: plans kept in memory. Unlike the `No…` stores it keeps what it's given, since reports read
/// back what they saved.
@MainActor
public final class InMemoryDayPlans: DayPlansStore {
    private var plans: [String: DayPlan] = [:]

    public init() {}

    public func plan(for day: Date, calendar: Calendar) -> DayPlan? {
        plans[DayKey.make(day, calendar: calendar)]
    }

    @discardableResult
    public func saveMorning(_ plan: DayPlan, for day: Date, goals: GoalHistory, calendar: Calendar) -> DayPlan {
        var saved = self.plan(for: day, calendar: calendar) ?? DayPlan()
        saved.replaceMorning(with: plan, goals: goals, on: day)
        plans[DayKey.make(day, calendar: calendar)] = saved
        return saved
    }

    public func saveBedtime(_ bedtime: Date, for day: Date, calendar: Calendar) {
        plans[DayKey.make(day, calendar: calendar), default: DayPlan()].bedtime = bedtime
    }
}
