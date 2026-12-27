import Foundation

/// Something `StoredHealthData` reads intraday data, workout screens and the profile from live rather than from
/// storage. A source serves only what it has: every read defaults to nothing (#122). `StoredHealthData` takes heart
/// rate per day, and hourly values (one day), the profile and max heart rate from the first source with any,
/// the profile falling back to `EnteredProfile`; workout detail from the workout's own source, with heart rate over its time when that source has none;
/// activity time, intake and menstrual flow from the first source with any; heart rate recovery and effort from each
/// workout's own source.
@MainActor
public protocol LiveHealthSource: AnyObject, Sendable {
    /// Stored with every value from this source, so it must never change once shipped.
    nonisolated var id: String { get }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue]
    func hourly(_ metric: QuantityMetric, in interval: DateInterval) async throws -> [TimedValue]
    func workoutDetail(_ summary: WorkoutSummary) async throws -> WorkoutDetail
    /// Highest heart rate recorded in the last `days` days. Apple Health's is the highest reached on at least 3 days
    /// (`HealthKitReader.highestHeartRateDays`), so one artefact reading doesn't set it (#241).
    func highestHeartRate(days: Int) async throws -> Double?
    /// Highest heart rate recorded in `interval`, read the same way, for a past day that mustn't see later readings.
    func highestHeartRate(in interval: DateInterval) async throws -> Double?
    func age() -> Int?
    func biologicalSex() -> BiologicalSex?
    /// Seconds of `activity` in `interval`; nil without any record of it.
    func time(in activity: TimedActivity, during interval: DateInterval) async throws -> TimeInterval?
    /// Total `intake` in `interval`: drinks, or milligrams of caffeine; nil without any record of it.
    func intake(_ intake: Intake, during interval: DateInterval) async throws -> Double?
    /// Heart rate recovery in bpm by workout ID, for those of `workouts` that have one (#131).
    func heartRateRecovery(after workouts: [WorkoutSummary]) async throws -> [String: Double]
    /// Effort ratings by workout ID, for those of `workouts` that have one (#134).
    func effort(of workouts: [WorkoutSummary]) async throws -> [String: WorkoutEffort]
    /// Days with menstrual flow logged in `interval`, oldest first; nil without any record of it (#137).
    func menstrualFlow(during interval: DateInterval) async throws -> [FlowDay]?
    /// Basal body temperatures, ovulation tests and cervical mucus logged in `interval`, oldest first; nil without
    /// any record of them (#138).
    func cycleSigns(during interval: DateInterval) async throws -> [CycleSign]?
}

extension LiveHealthSource {
    public func heartRate(in interval: DateInterval) async throws -> [TimedValue] { [] }
    public func hourly(_ metric: QuantityMetric, in interval: DateInterval) async throws -> [TimedValue] { [] }
    public func workoutDetail(_ summary: WorkoutSummary) async throws -> WorkoutDetail { WorkoutDetail() }
    public func highestHeartRate(days: Int) async throws -> Double? { nil }
    public func highestHeartRate(in interval: DateInterval) async throws -> Double? { nil }
    public func age() -> Int? { nil }
    public func biologicalSex() -> BiologicalSex? { nil }
    public func time(in activity: TimedActivity, during interval: DateInterval) async throws -> TimeInterval? { nil }
    public func intake(_ intake: Intake, during interval: DateInterval) async throws -> Double? { nil }
    public func heartRateRecovery(after workouts: [WorkoutSummary]) async throws -> [String: Double] { [:] }
    public func effort(of workouts: [WorkoutSummary]) async throws -> [String: WorkoutEffort] { [:] }
    public func menstrualFlow(during interval: DateInterval) async throws -> [FlowDay]? { nil }
    public func cycleSigns(during interval: DateInterval) async throws -> [CycleSign]? { nil }
}

/// A source that keeps its original data in a store of its own and makes results from it, without a network connection
/// (#339). Results are what cards read: normalized days, sleeps and workouts, which can be rebuilt at any time.
@MainActor
public protocol ResultSource: LiveHealthSource {
    /// False when the store on disk couldn't be opened: nothing may be imported or rebuilt until a launch that opens it.
    var isStoreOpen: Bool { get }
    /// Asks for all results again if the conversion changed since they were made, or if they are `missing`.
    func prepareResults(missing: Bool) async throws
    /// Whether every result of this source must go before new ones are saved, as they belong to another account.
    func mustClearResults() async throws -> Bool
    func resultsCleared() async throws
    /// Days whose stored data changed since their results were saved, newest first; with `days`, only those in it.
    func pendingResults(in days: DateInterval?) async throws -> [ResultDays]
    /// The results for `days`, from stored data only.
    func results(for days: ResultDays) async throws -> HealthBatch
    /// `batch` is saved, so its days are no longer pending, unless their data changed after `batch.revision`.
    func resultsSaved(_ batch: HealthBatch) async throws
}

extension ResultSource {
    public var isStoreOpen: Bool { true }
    public func mustClearResults() async throws -> Bool { false }
    public func resultsCleared() async throws {}
}

/// Consecutive days that share a time zone.
public nonisolated struct ResultDays: Equatable, Sendable {
    /// Start of the first day ..< start of the day after the last, in `timeZone`.
    public let days: DateInterval
    public let timeZone: TimeZone

    public init(days: DateInterval, timeZone: TimeZone) {
        self.days = days
        self.timeZone = timeZone
    }
}

/// How far a source's import got. Kept with the source's data, not in the app's settings, so the two can't disagree.
public nonisolated struct ImportProgress: Codable, Equatable, Sendable {
    /// Oldest day imported so far; lets an interrupted history import resume.
    public var importedFrom: Date?
    public var historyDone = false
    /// The history import reads everything again instead of relying on reported changes.
    public var rereadsHistory = false
    /// The day the recent days were last imported through, so a refresh after days away also imports the days between.
    public var recentThrough: Date?
    /// Each finished month's `HealthSource.monthlyTotals` when it was last imported, keyed "yyyy-MM".
    public var monthTotals: [String: [String: Double]] = [:]
    /// The day finished months were last checked for changes the source didn't report.
    public var monthsChecked: Date?

    public init() {}
}

/// What `HealthSource.fetch` reads.
public nonisolated enum ReadScope: Equatable, Sendable {
    /// What changed since the last read, for sources that report changes.
    case changes
    /// All data of the days asked for, whatever was reported.
    case everything
    /// Only the kinds of data behind these `HealthSource.monthlyTotals` keys.
    case totals(Set<String>)
}

/// Somewhere Grada imports health data from: Apple Health, or a direct connection to a device's service.
/// Results are stored per source and merged when cards read them, in the order sources are listed.
@MainActor
public protocol HealthSource: ResultSource {
    /// Shown to the user, e.g. while its history imports.
    var name: String { get }
    var isAvailable: Bool { get }
    /// Shortest time between imports of recent days, for sources that charge a network call per import.
    var refreshInterval: TimeInterval { get }
    var progress: ImportProgress { get set }
    func requestAuthorization() async throws
    /// Whether `requestAuthorization()` would show a permission sheet, which needs the app on screen.
    func needsAuthorizationSheet() async -> Bool
    /// Date of the oldest data the source can import.
    func earliestSampleDate() async throws -> Date?
    /// Reads the original data of `days` (start of day ..< start of day) into the source's own store. All of it is saved,
    /// or none.
    func fetch(_ days: DateInterval, scope: ReadScope) async throws
    /// One number per kind of data for each month that starts before `end` and has data, keyed by the month's start. A
    /// number changes when data for its month is added or removed, so months that changed after their import can
    /// be imported again (#191).
    func monthlyTotals(before end: Date) async throws -> [Date: [String: Double]]
    /// Calls `onChange` when the source gets new data; `onChange` must call its completion handler when done.
    func observeChanges(_ onChange: @escaping @Sendable (_ completion: @escaping @Sendable () -> Void) -> Void) async throws
}

extension HealthSource {
    public var refreshInterval: TimeInterval { 0 }
    public func needsAuthorizationSheet() async -> Bool { false }
    /// Sources without totals are never checked for months that filled in late.
    public func monthlyTotals(before end: Date) async throws -> [Date: [String: Double]] { [:] }

    /// Sources without change notifications are refreshed when the app asks for recent data.
    public func observeChanges(_ onChange: @escaping @Sendable (_ completion: @escaping @Sendable () -> Void) -> Void) async throws {}
}
