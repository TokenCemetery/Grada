import CoreData
import Foundation
import GradaDomain
import Observation
import os
import SwiftData

nonisolated extension GarminSyncError.Cause {
    /// The same in every language, and without a system error's details, which can hold the request's URL.
    var logDescription: String {
        switch self {
        case .garmin(let failure): return "\(failure)"
        case .unexpectedData(let path, let detail): return "unexpected data at \(path.isEmpty ? "top level" : path): \(detail)"
        case .other(let error):
            let error = error as NSError
            return "\(error.domain) \(error.code)"
        }
    }
}

/// Data read straight from Garmin Connect with the user's own Personal API key, for what Garmin's Apple Health
/// sync leaves out: overnight HRV, resting heart rate, blood oxygen and respiration. Opt-in; works only while a
/// key is saved. Calls go from this iPhone to Garmin, with no server in between. Everything Garmin returns is stored as
/// it came; `GarminData` picks what results need from it (#339).
@Observable
public final class GarminSource: HealthSource, GarminConnection {
    /// Stored with every value from this source, so it must never change.
    nonisolated static let sourceID = "garminConnect"
    /// Shown in Settings › Data Sources › Data by Type and on each metric's "Data from".
    nonisolated static let originName = "Garmin Connect (direct)"
    public nonisolated var id: String { Self.sourceID }
    public var name: String { "Garmin Connect" }

    public private(set) var isConnected: Bool
    /// Garmin refused the key: it expired or was deleted. Imports stop until the user saves a new one.
    public private(set) var needsReconnect: Bool {
        didSet { defaults.set(needsReconnect, forKey: Self.needsReconnectKey) }
    }
    public private(set) var lastSync: Date? {
        didSet { defaults.set(lastSync, forKey: Self.lastSyncKey) }
    }
    /// Why the last import from Garmin failed, naming the request; nil once one succeeds.
    public private(set) var lastError: GarminSyncError?

    public let isStoreOpen: Bool
    public var isAvailable: Bool { isStoreOpen && isConnected && !needsReconnect }
    /// Garmin publishes no rate limits, and Apple Health changes can trigger imports many times an hour.
    public var refreshInterval: TimeInterval { 15 * 60 }

    @ObservationIgnored private let keyStore: any GarminKeyStoring
    @ObservationIgnored private let client: GarminClient
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let logger = Logger(subsystem: "Grada", category: "Garmin")
    @ObservationIgnored private let store: GarminStore
    @ObservationIgnored private let account: ConnectedAccount<GarminStore>
    /// When heart rate is read, for the days it covers and each stored day's age; tests hold it still, since a slow
    /// machine can take longer than `failureRetry` between two reads.
    @ObservationIgnored var clock: () -> Date = { .now }
    /// Heart rate requests sent, by start of day, so cards built in parallel share one and a failed one waits.
    @ObservationIgnored private var heartRateRequests: [Date: (sent: Date, values: Task<[TimedValue]?, Never>)] = [:]
    /// How long a failed day's request waits before it's sent again, so an offline phone doesn't retry on every card.
    nonisolated static let failureRetry: TimeInterval = 60
    private static let needsReconnectKey = "garmin.needsReconnect"
    private static let lastSyncKey = "garmin.lastSync"

    /// Days per request, within Garmin's documented maximums: 1 year for daily summaries, 31 days for sleep.
    /// HRV has no documented maximum; it accepted a year when probed (#92).
    nonisolated static let dailyChunk = 365, sleepChunk = 31, hrvChunk = 365, activityPage = 100
    /// How far back `earliestSampleDate` looks for the first day with data.
    nonisolated static let maxHistoryYears = 10

    init(container: ModelContainer, keyStore: any GarminKeyStoring = GarminKeyStore(), transport: GarminClient.Transport? = nil,
         calendar: Calendar = .autoupdatingCurrent, defaults: UserDefaults = .standard, isStoreOpen: Bool = true) {
        self.isStoreOpen = isStoreOpen
        store = GarminStore(modelContainer: container)
        account = ConnectedAccount(store: store, container: container)
        self.keyStore = keyStore
        self.calendar = calendar
        self.defaults = defaults
        client = transport.map { GarminClient(key: { keyStore.key }, transport: $0) } ?? GarminClient(key: { keyStore.key })
        isConnected = keyStore.key != nil
        needsReconnect = defaults.bool(forKey: Self.needsReconnectKey)
        lastSync = defaults.object(forKey: Self.lastSyncKey) as? Date
    }

    public var progress: ImportProgress {
        get { account.progress }
        set { account.progress = newValue }
    }

    /// Saves `key` once Garmin accepts it and its account is known; a key Garmin refuses, or that can't be checked, isn't kept.
    public func connect(key: String) async throws {
        // Without its store, the key's account would be forgotten by the next launch.
        guard isStoreOpen else { throw CocoaError(.persistentStoreOpen) }
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = keyStore.key
        do {
            try keyStore.save(key)
            keyChanged()
            try await client.verify()
            _ = try await currentAccount()
        } catch {
            // Puts back the key that was there, so a new key that fails, e.g. while offline, doesn't also lose a
            // working one.
            if let previous { try? keyStore.save(previous) } else { keyStore.delete() }
            keyChanged()
            isConnected = previous != nil
            throw error
        }
        isConnected = true
        needsReconnect = false
        heartRateRequests = [:]
    }

    private func keyChanged() {
        client.reset()
        account.credentialsChanged()
    }

    /// The key's account, to save under: a known one continues its history, another one starts its own (#339).
    private func currentAccount() async throws -> String {
        let previous = account.id
        let current = try await account.current(calendar: calendar, now: clock(), serviceID: client.accountID, profileID: profileID)
        if let previous, previous != current { heartRateRequests = [:] }
        return current
    }

    /// Garmin's profile ID of the account behind the key, from whichever small response has it; nil if none does. Throws
    /// if that can't be told, as a guess could mix two accounts.
    private func profileID() async throws -> String? {
        let today = calendar.startOfDay(for: clock())
        let day: Result<Data?, any Error>
        do { day = .success(try await client.get(Self.heartRatePath, ["date": key(today)])) } catch { day = .failure(error) }
        if let id = GarminJSON.profileID((try? day.get()) ?? nil) { return id }
        if let id = GarminJSON.profileID(try await client.get(hrvPath(from: calendar.dayStart(byAdding: -27, to: today), to: today))) { return id }
        _ = try day.get()
        return nil
    }

    /// Removes the key from the Keychain. Data already imported stays, as the last account's.
    func disconnect() {
        keyStore.delete()
        keyChanged()
        isConnected = false
        needsReconnect = false
        lastSync = nil
        lastError = nil
        heartRateRequests = [:]
    }

    public func requestAuthorization() async throws {}

    /// Garmin has no "first day" endpoint: looks back a year at a time until a year has no data.
    public func earliestSampleDate() async throws -> Date? {
        // First, as the importer goes on from this account's progress.
        _ = try await call(.dailySummaries) { try await currentAccount() }
        var end = calendar.startOfDay(for: .now)
        var earliest: Date?
        for _ in 0..<Self.maxHistoryYears {
            let start = calendar.dayStart(byAdding: -(Self.dailyChunk - 1), to: end)
            let days = try await call(.dailySummaries) { try await dailies(from: start, to: end) }.elements.compactMap {
                try? JSONDecoder().decode(GarminData.Daily.self, from: $0.payload)
            }
            guard let first = days.filter(\.hasData).compactMap({ $0.calendarDate.flatMap { DayKey.date($0, calendar: calendar) } }).min() else { break }
            earliest = first
            end = calendar.dayStart(byAdding: -1, to: start)
        }
        return earliest
    }

    public func fetch(_ days: DateInterval, scope: ReadScope) async throws {
        let account = try await call(.dailySummaries) { try await currentAccount() }
        let first = days.start
        let last = calendar.dayStart(byAdding: -1, to: days.end)
        var reads: [GarminRead] = []
        for (start, end) in chunks(from: first, to: last, days: Self.dailyChunk) {
            reads.append(try await call(.dailySummaries) { try await dailies(from: start, to: end) })
        }
        for (start, end) in chunks(from: first, to: last, days: Self.sleepChunk) {
            reads.append(try await call(.sleep) { try await sleep(from: start, to: end) })
        }
        for (start, end) in chunks(from: first, to: last, days: Self.hrvChunk) {
            reads.append(try await call(.hrv) { try await hrv(from: start, to: end) })
        }
        reads.append(try await call(.activities) { try await activities(from: first, to: last) })
        try await save(reads, account: account)
        lastSync = .now
        lastError = nil
    }

    private func save(_ reads: [GarminRead], account: String) async throws {
        let (store, calendar, now) = (store, calendar, clock())
        do {
            try await offMainActor { try await store.save(reads, account: account, calendar: calendar, now: now) }
        } catch let error as AccountMismatch {
            // The next import looks up whose key this is again.
            self.account.recheck()
            throw error
        }
    }

    public func prepareResults(missing: Bool) async throws {
        let (store, calendar) = (store, calendar)
        try await offMainActor { try await store.prepareResults(missing: missing, calendar: calendar) }
    }

    public func mustClearResults() async throws -> Bool {
        let store = store
        return try await offMainActor { try await store.mustClearResults() }
    }

    public func resultsCleared() async throws {
        let store = store
        try await offMainActor { try await store.resultsCleared() }
    }

    public func pendingResults(in days: DateInterval?) async throws -> [ResultDays] {
        let (store, calendar) = (store, calendar)
        return try await offMainActor { try await store.pendingResults(in: days, calendar: calendar) }
    }

    public func results(for days: ResultDays) async throws -> HealthBatch {
        let (store, calendar) = (store, calendar)
        return try await offMainActor { try await store.results(for: days, calendar: calendar) }
    }

    public func resultsSaved(_ batch: HealthBatch) async throws {
        let (store, calendar) = (store, calendar)
        try await offMainActor { try await store.resultsSaved(batch, calendar: calendar) }
    }

    /// Garmin's intraday heart rate as 5-minute averages, for days Apple Health has none (#95, #97). Each day is requested
    /// once and then read from the store, also while disconnected. Days Garmin can't return right now are left out, so an
    /// offline phone leaves those cards empty instead of failing them.
    public func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        var days: [Task<[TimedValue]?, Never>] = []
        var day = calendar.startOfDay(for: interval.start)
        let now = clock()
        while day < interval.end, day <= now {
            days.append(heartRate(on: day))
            day = calendar.dayStart(byAdding: 1, to: day)
        }
        var values: [TimedValue] = []
        for day in days { values += await day.value ?? [] }
        return values.filter { interval.start <= $0.date && $0.date < interval.end }
    }

    /// One day's heart rate. Requests start at once, so a window's days load in parallel.
    private func heartRate(on day: Date) -> Task<[TimedValue]?, Never> {
        let now = clock()
        // A request in flight is shared; a finished one is asked again only once it's old, or after `failureRetry`.
        if let request = heartRateRequests[day], now.timeIntervalSince(request.sent) < Self.failureRetry { return request.values }
        let (store, key) = (store, key(day))
        let values = Task { () -> [TimedValue]? in
            let stored = try? await offMainActor { try await store.heartRate(on: key) }
            if let stored, isCurrent(stored.updatedAt, day: day, now: now) { return Self.heartRate(stored.payload) }
            guard isAvailable else { return stored.flatMap { Self.heartRate($0.payload) } }
            do {
                let account = try await call(.heartRate) { try await currentAccount() }
                // A day without any comes back empty, and is stored so it isn't asked for again.
                let data = try await call(.heartRate) { () -> Data in
                    let data = try await client.get(Self.heartRatePath, ["date": key]) ?? Data("{}".utf8)
                    _ = try JSONDecoder().decode(GarminData.DailyHeartRate.self, from: data)
                    return data
                }
                try await save([GarminRead(kind: .heartRate, first: key, last: key,
                                           elements: [GarminElement(identity: key, dayKey: key, payload: data)],
                                           envelope: GarminJSON.envelope(data, without: "heartRateValues"))], account: account)
                return Self.heartRate(data)
            } catch {
                return stored.flatMap { Self.heartRate($0.payload) }
            }
        }
        heartRateRequests[day] = (now, values)
        return values
    }

    private static let heartRatePath = "/wellness-service/wellness/dailyHeartRate"

    private static func heartRate(_ payload: Data) -> [TimedValue]? {
        (try? JSONDecoder().decode(GarminData.DailyHeartRate.self, from: payload)).map(GarminData.heartRate)
    }

    /// Watches can sync hours late, so a day is final only a full day after it ends; until then it's fetched again
    /// after `refreshInterval`.
    private func isCurrent(_ fetched: Date, day: Date, now: Date) -> Bool {
        fetched >= calendar.dayStart(byAdding: 2, to: day) || now.timeIntervalSince(fetched) < refreshInterval
    }

    // Not read live. Workout detail: `StoredHealthData` uses the heart rate over the workout's time. Hourly totals:
    // Garmin has none yet.
    public func hourly(_ metric: QuantityMetric, in interval: DateInterval) async throws -> [TimedValue] { [] }
    public func workoutDetail(_ summary: WorkoutSummary) async throws -> WorkoutDetail { WorkoutDetail() }
    public func highestHeartRate(days: Int) async throws -> Double? { nil }
    public func age() -> Int? { nil }
    public func biologicalSex() -> BiologicalSex? { nil }

    /// Keeps why `request` failed for Settings, and marks the connection as needing a new key when Garmin refuses this one.
    private func call<T>(_ name: GarminSyncError.Request, _ request: () async throws -> T) async throws -> T {
        do {
            return try await request()
        } catch {
            if case GarminClient.Failure.keyRejected = error { needsReconnect = true }
            let failure = GarminSyncError(request: name, cause: .init(error))
            lastError = failure
            logger.error("Garmin \(name.rawValue, privacy: .public) failed: \(failure.cause.logDescription, privacy: .public)")
            throw error
        }
    }

    private func dailies(from start: Date, to end: Date) async throws -> GarminRead {
        let data = try await client.get("/usersummary-service/v2/dailysummaries", ["startDate": key(start), "endDate": key(end)])
        return try read(.daily, data, under: "data", from: start, to: end) { try $0.decode(GarminData.DailySummaries.self, from: $1).data } id: {
            ($0.calendarDate, $0.calendarDate)
        }
    }

    private func sleep(from start: Date, to end: Date) async throws -> GarminRead {
        let data = try await client.get("/sleep-service/sleep/dailySleepSummariesByDate", ["startDate": key(start), "endDate": key(end)])
        return try read(.sleep, data, under: nil, from: start, to: end) { try $0.decode([GarminData.Sleep].self, from: $1) } id: {
            let day = $0.day(calendar: calendar)
            return ($0.id.map(String.init) ?? day, day)
        }
    }

    private func hrv(from start: Date, to end: Date) async throws -> GarminRead {
        let data = try await client.get(hrvPath(from: start, to: end))
        return try read(.hrv, data, under: "hrvSummaries", from: start, to: end) { try $0.decode(GarminData.HRVSummaries.self, from: $1).hrvSummaries } id: {
            ($0.calendarDate, $0.calendarDate)
        }
    }

    private func hrvPath(from start: Date, to end: Date) -> String { "/hrv-service/hrv/daily/\(key(start))/\(key(end))" }

    /// All activities that started between the two days, a page at a time.
    private func activities(from start: Date, to end: Date) async throws -> GarminRead {
        var all = GarminRead(kind: .activity, first: key(start), last: key(end))
        while true {
            let data = try await client.get("/activitylist-service/activities/search/activities", [
                "startDate": key(start), "endDate": key(end),
                "start": "\(all.elements.count)", "limit": "\(Self.activityPage)",
            ])
            let page = try read(.activity, data, under: nil, from: start, to: end) { try $0.decode([GarminData.Activity].self, from: $1) } id: {
                ($0.activityId.map(String.init), ($0.startTimeLocal ?? $0.startTimeGMT).map { String($0.prefix(10)) })
            }.elements
            // A page with nothing new means Garmin ignored `start`; asking again would loop forever.
            let known = Set(all.elements.map(\.identity))
            guard page.contains(where: { !known.contains($0.identity) }) else {
                all.isComplete = page.isEmpty
                return all
            }
            all.elements += page
            if page.count < Self.activityPage { return all }
        }
    }

    /// Splits a response into its records. Decoding them first fails the import, naming the field, if Garmin changed what
    /// Grada relies on.
    private func read<Record>(_ kind: GarminRecordKind, _ data: Data?, under list: String?, from start: Date, to end: Date,
                              decode: (JSONDecoder, Data) throws -> [Record],
                              id: (Record) -> (identity: String?, dayKey: String?)) throws -> GarminRead {
        var read = GarminRead(kind: kind, first: key(start), last: key(end))
        guard let data else { return read }
        let records = try decode(JSONDecoder(), data)
        let payloads = GarminJSON.elements(data, key: list)
        guard payloads.count == records.count else { throw GarminClient.Failure.http(200) }
        read.elements = zip(records, payloads).map { record, payload in
            let (identity, dayKey) = id(record)
            // A record that names neither is kept once.
            return GarminElement(identity: identity ?? "unnamed-\(payload.base64EncodedString())", dayKey: dayKey ?? "", payload: payload)
        }
        read.envelope = list.flatMap { GarminJSON.envelope(data, without: $0) }
        return read
    }

    /// Consecutive ranges of at most `days` days covering `first` through `last`, both inclusive.
    private func chunks(from first: Date, to last: Date, days: Int) -> [(Date, Date)] {
        var chunks: [(Date, Date)] = []
        var start = first
        while start <= last {
            let end = min(last, calendar.dayStart(byAdding: days - 1, to: start))
            chunks.append((start, end))
            start = calendar.dayStart(byAdding: 1, to: end)
        }
        return chunks
    }

    private func key(_ day: Date) -> String { DayKey.make(day, calendar: calendar) }
}

/// Garmin's JSON and how it maps onto Grada's data. Field names from Garmin's Personal API spec, checked
/// against real responses in #92. Every field is optional: days without data come back with most fields missing.
nonisolated enum GarminData {
    struct DailySummaries: Decodable { var data: [Daily] }

    struct Daily: Decodable {
        var calendarDate: String?
        var movement: Movement?
        var calories: Calories?
        var heartRate: HeartRate?
        var intensityMinutes: IntensityMinutes?
        var respiration: Average?
        var pulseOx: Average?

        struct Movement: Decodable { var steps: Steps? }
        struct Steps: Decodable { var value: Double?; var distanceInMeters: Double? }
        struct Calories: Decodable { var burnedActive: Double? }
        struct HeartRate: Decodable { var restingValue: Double? }
        struct IntensityMinutes: Decodable { var moderate: Double?; var vigorous: Double? }
        struct Average: Decodable { var avgValue: Double? }

        /// Garmin returns an entry for every day asked for, even days the watch wasn't worn.
        var hasData: Bool { (movement?.steps?.value ?? 0) > 0 || heartRate?.restingValue != nil }
    }

    struct Sleep: Decodable {
        var id: Int64?
        var calendarDate: String?
        /// Milliseconds since 1970.
        var sleepStartTimestampGMT: Double?
        var sleepEndTimestampGMT: Double?
        var sleepTimeSeconds: Double?
        var deepSleepSeconds: Double?
        var lightSleepSeconds: Double?
        var remSleepSeconds: Double?
        var awakeSleepSeconds: Double?
        var averageSpO2Value: Double?
        var averageRespirationValue: Double?
        var sleepNeed: Need?
        /// For the day after.
        var nextSleepNeed: Need?

        struct Need: Decodable { var calendarDate: String? }

        /// The day Garmin files it under. A day without sleep names it only in its sleep need; without it, the empty
        /// record would stay after the night syncs.
        func day(calendar: Calendar) -> String? {
            calendarDate ?? sleepNeed?.calendarDate ?? nextSleepNeed?.calendarDate
                .flatMap { DayKey.date($0, calendar: calendar) }
                .map { DayKey.make(calendar.dayStart(byAdding: -1, to: $0), calendar: calendar) }
        }
    }

    struct HRVSummaries: Decodable { var hrvSummaries: [HRV] }

    /// `calendarDate` is the morning the night ended.
    struct HRV: Decodable {
        var calendarDate: String?
        /// RMSSD, ms: not comparable with Apple Health's SDNN.
        var lastNightAvg: Double?
    }

    struct Activity: Decodable {
        var activityId: Int64?
        /// "yyyy-MM-dd HH:mm:ss" on the watch's clock.
        var startTimeLocal: String?
        /// "yyyy-MM-dd HH:mm:ss" in UTC.
        var startTimeGMT: String?
        /// Seconds.
        var duration: Double?
        var calories: Double?
        var averageHR: Double?
        var activityType: ActivityType?

        struct ActivityType: Decodable { var typeKey: String? }
    }

    /// `heartRateValues` rows are laid out by `heartRateValueDescriptors`: a timestamp in milliseconds since 1970
    /// and beats per minute, null while the watch wasn't worn.
    struct DailyHeartRate: Decodable {
        var heartRateValueDescriptors: [Descriptor]?
        var heartRateValues: [[Double?]]?

        struct Descriptor: Decodable { var key: String; var index: Int }
    }

    /// Garmin's readings, about every 2 minutes, averaged per 5 minutes as Apple Health's are.
    static func heartRate(_ day: DailyHeartRate) -> [TimedValue] {
        let time = day.heartRateValueDescriptors?.first { $0.key == "timestamp" }?.index ?? 0
        let bpm = day.heartRateValueDescriptors?.first { $0.key == "heartrate" }?.index ?? 1
        let bucket: TimeInterval = 5 * 60
        let readings = (day.heartRateValues ?? []).compactMap { row -> (start: TimeInterval, value: Double)? in
            guard row.indices.contains(time), row.indices.contains(bpm), let ms = row[time], let value = row[bpm], value > 0
            else { return nil }
            return ((ms / 1000 / bucket).rounded(.down) * bucket, value)
        }
        return Dictionary(grouping: readings, by: \.start)
            .map { TimedValue(date: Date(timeIntervalSince1970: $0.key), value: $0.value.map(\.value).reduce(0, +) / Double($0.value.count)) }
            .sorted { $0.date < $1.date }
    }

    static func batch(days: DateInterval, dailies: [Daily], sleep: [Sleep], hrv: [HRV], activities: [Activity],
                      calendar: Calendar) -> HealthBatch {
        var batch = HealthBatch(days: days)
        batch.hrvMethod = .rmssd
        let origin = [GarminSource.originName]
        func add(_ metric: QuantityMetric, _ value: Double?, on day: Date) {
            guard let value else { return }
            batch.daily[metric, default: []].append(DayValue(day: day, value: value))
            batch.origins[DataKind(metric), default: [:]][day] = origin
        }

        // Blood oxygen and respiration: the overnight averages, else the day's.
        var overnightSpO2: [Date: Double] = [:], overnightRespiration: [Date: Double] = [:]
        var vitals: [Date: OvernightVitals] = [:]
        var nights: [Date: (length: TimeInterval, night: SleepNight)] = [:]
        for night in sleep {
            let start = night.sleepStartTimestampGMT.map { Date(timeIntervalSince1970: $0 / 1000) }
            let end = night.sleepEndTimestampGMT.map { Date(timeIntervalSince1970: $0 / 1000) }
            guard let day = end.map({ SleepNight.wakeDay(forEnd: $0, calendar: calendar) }) ?? night.calendarDate.flatMap({ DayKey.date($0, calendar: calendar) }),
                  days.holds(day) else { continue }
            var stages: [SleepStage: TimeInterval] = [:]
            stages[.deep] = night.deepSleepSeconds
            stages[.core] = night.lightSleepSeconds
            stages[.rem] = night.remSleepSeconds
            stages[.awake] = night.awakeSleepSeconds
            let staged = [SleepStage.deep, .core, .rem].contains { (stages[$0] ?? 0) > 0 }
            let unspecified = staged ? 0 : night.sleepTimeSeconds ?? 0
            guard staged || unspecified > 0 else { continue }
            // From bed to wake, without stages: Garmin's API has no stage timeline (#96).
            if let start, let end, start < end {
                batch.sleepSessions.append(SleepRecording(wakeDay: day, periods: [SleepPeriod(start: start, end: end, stage: nil)],
                                                          origin: GarminSource.originName))
            }
            // Garmin files an evening sleep under its own day, but it counts toward the next, as the night after it does.
            // The longest is the night, as in `SleepTimeline.night`.
            var length = night.sleepTimeSeconds ?? 0
            if let start, let end { length = end.timeIntervalSince(start) }
            if let longest = nights[day], longest.length >= length { continue }
            nights[day] = (length, SleepNight(wakeDay: day, stages: stages, unspecified: unspecified))
            batch.origins[.sleep, default: [:]][day] = origin
            vitals[day] = OvernightVitals(wakeDay: day, bedtime: start, wakeTime: end)
            overnightSpO2[day] = night.averageSpO2Value
            overnightRespiration[day] = night.averageRespirationValue
        }
        batch.sleepNights = nights.values.map(\.night).sorted { $0.wakeDay < $1.wakeDay }

        for night in hrv {
            guard let value = night.lastNightAvg, let day = night.calendarDate.flatMap({ DayKey.date($0, calendar: calendar) }), days.holds(day) else { continue }
            vitals[day, default: OvernightVitals(wakeDay: day)].hrv = value
            batch.origins[.overnightHRV, default: [:]][day] = origin
        }
        batch.overnight = vitals.values.sorted { $0.wakeDay < $1.wakeDay }

        for summary in dailies {
            guard let day = summary.calendarDate.flatMap({ DayKey.date($0, calendar: calendar) }), days.holds(day) else { continue }
            add(.steps, summary.movement?.steps?.value, on: day)
            add(.distance, summary.movement?.steps?.distanceInMeters.map { $0 / 1000 }, on: day)
            add(.activeEnergy, summary.calories?.burnedActive, on: day)
            add(.restingHeartRate, summary.heartRate?.restingValue, on: day)
            let intensity = summary.intensityMinutes
            add(.exerciseMinutes, intensity?.moderate == nil && intensity?.vigorous == nil ? nil
                : (intensity?.moderate ?? 0) + (intensity?.vigorous ?? 0), on: day)
            add(.oxygenSaturation, overnightSpO2.removeValue(forKey: day) ?? summary.pulseOx?.avgValue, on: day)
            add(.respiratoryRate, overnightRespiration.removeValue(forKey: day) ?? summary.respiration?.avgValue, on: day)
        }
        // Nights whose day had no daily summary.
        for (day, value) in overnightSpO2 { add(.oxygenSaturation, value, on: day) }
        for (day, value) in overnightRespiration { add(.respiratoryRate, value, on: day) }

        batch.workouts = activities.compactMap { workout($0) }.filter { days.holds($0.start) }
        return batch
    }

    private static let gmt: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static func workout(_ activity: Activity) -> WorkoutSummary? {
        guard let id = activity.activityId, let start = activity.startTimeGMT.flatMap({ gmt.date(from: $0) }), let duration = activity.duration, duration > 0 else { return nil }
        let type = activityType(activity.activityType?.typeKey)
        return WorkoutSummary(id: "garmin-\(id)", start: start, duration: duration,
                              symbol: type.symbol, energyKcal: activity.calories, averageHeartRate: activity.averageHR,
                              source: GarminSource.sourceID, origin: GarminSource.originName, activityType: type.rawValue)
    }

    /// Garmin's activity type keys Grada names; others become a generic workout.
    static func activityType(_ key: String?) -> WorkoutActivityType {
        guard let key else { return .other }
        if key.contains("running") { return .running }
        if key.contains("cycling") || key.contains("biking") || key.contains("ride") { return .cycling }
        if key.contains("swimming") { return .swimming }
        if key.contains("rowing") { return .rowing }
        if key.contains("cross_country") || key.contains("backcountry") { return .crossCountrySkiing }
        if key.contains("skiing") || key.contains("snowboarding") { return .downhillSkiing }
        return switch key {
        case "walking", "casual_walking", "speed_walking": .walking
        case "hiking": .hiking
        case "elliptical": .elliptical
        case "strength_training": .traditionalStrengthTraining
        case "yoga": .yoga
        case "hiit": .highIntensityIntervalTraining
        default: .other
        }
    }
}

private extension DateInterval {
    /// Start inclusive, end exclusive, as `HealthBatch.days` is.
    nonisolated func holds(_ date: Date) -> Bool { date >= start && date < end }
}
