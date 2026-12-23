import Foundation
import GradaDomain
import Observation
import os

/// Why an import from Garmin failed, and on which request; `Grada/Text` words it.
public nonisolated struct GarminSyncError {
    /// Raw values are for the log only.
    public enum Request: String, CaseIterable {
        case dailySummaries, sleep, hrv, activities, heartRate
    }

    public enum Cause {
        case garmin(GarminClient.Failure)
        /// Names the field, so a change in Garmin's JSON can be found from a screenshot. `path` is empty at the top level.
        case unexpectedData(path: String, detail: String)
        /// The system's own error, such as no connection.
        case other(any Error)

        public init(_ error: any Error) {
            if let failure = error as? GarminClient.Failure {
                self = .garmin(failure)
                return
            }
            let context: DecodingError.Context
            switch error as? DecodingError {
            case .typeMismatch(_, let found), .valueNotFound(_, let found), .keyNotFound(_, let found), .dataCorrupted(let found): context = found
            case nil: self = .other(error); return
            @unknown default: self = .other(error); return
            }
            let path = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            self = .unexpectedData(path: path, detail: context.debugDescription)
        }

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

    public let request: Request
    public let cause: Cause
}

/// Data read straight from Garmin Connect with the user's own Personal API key, for what Garmin's Apple Health
/// sync leaves out: overnight HRV, resting heart rate, blood oxygen and respiration. Opt-in; works only while a
/// key is saved. Calls go from this iPhone to Garmin, with no server in between.
@Observable
public final class GarminSource: HealthSource, GarminConnection {
    /// Stored with every value from this source, so it must never change.
    nonisolated static let sourceID = "garminConnect"
    /// Shown in Settings › Data Source and on each metric's "Data from".
    nonisolated static let originName = "Garmin Connect (direct)"
    public var id: String { Self.sourceID }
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

    public var isAvailable: Bool { isConnected && !needsReconnect }
    /// Garmin publishes no rate limits, and Apple Health changes can trigger imports many times an hour.
    public var refreshInterval: TimeInterval { 15 * 60 }

    @ObservationIgnored private let keyStore: any GarminKeyStoring
    @ObservationIgnored private let client: GarminClient
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let logger = Logger(subsystem: "Grada", category: "Garmin")
    /// When live reads are made, for the days they cover and each cached day's age; tests hold it still, since a slow
    /// machine can take longer than `failureRetry` between two reads.
    @ObservationIgnored var clock: () -> Date = { .now }
    /// Intraday heart rate, and each night's sleep by wake day, by start of day. Cleared when the key changes,
    /// since it may be another account's.
    @ObservationIgnored private var heartRateDays: [Date: CachedDay<[TimedValue]>] = [:]
    @ObservationIgnored private var sleepDays: [Date: CachedDay<[Date: SleepPeriod]>] = [:]
    /// `values` is nil if the request failed. Sleep is requested for several days at once, so each of them holds
    /// the same request.
    private struct CachedDay<Value> {
        let fetched: Date
        let values: Task<Value?, Never>
        var failed = false
    }
    /// How long a failed day's request waits before it's sent again, so an offline phone doesn't retry on every card.
    nonisolated static let failureRetry: TimeInterval = 60
    private static let needsReconnectKey = "garmin.needsReconnect"
    private static let lastSyncKey = "garmin.lastSync"

    /// Days per request, within Garmin's documented maximums: 1 year for daily summaries, 31 days for sleep.
    /// HRV has no documented maximum; it accepted a year when probed (#92).
    nonisolated static let dailyChunk = 365, sleepChunk = 31, hrvChunk = 365, activityPage = 100
    /// How far back `earliestSampleDate` looks for the first day with data.
    nonisolated static let maxHistoryYears = 10

    init(keyStore: any GarminKeyStoring = GarminKeyStore(), transport: GarminClient.Transport? = nil,
         calendar: Calendar = .autoupdatingCurrent, defaults: UserDefaults = .standard) {
        self.keyStore = keyStore
        self.calendar = calendar
        self.defaults = defaults
        client = transport.map { GarminClient(key: { keyStore.key }, transport: $0) } ?? GarminClient(key: { keyStore.key })
        isConnected = keyStore.key != nil
        needsReconnect = defaults.bool(forKey: Self.needsReconnectKey)
        lastSync = defaults.object(forKey: Self.lastSyncKey) as? Date
    }

    /// With the key in the Keychain and requests sent to Garmin.
    public convenience init() {
        self.init(keyStore: GarminKeyStore())
    }

    /// Saves `key` once Garmin accepts it; a key Garmin refuses, or that can't be checked, isn't kept.
    public func connect(key: String) async throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = keyStore.key
        try keyStore.save(key)
        client.reset()
        do {
            try await client.verify()
        } catch {
            // Puts back the key that was there, so a new key that fails, e.g. while offline, doesn't also lose a
            // working one.
            if let previous { try? keyStore.save(previous) } else { keyStore.delete() }
            client.reset()
            isConnected = previous != nil
            throw error
        }
        isConnected = true
        needsReconnect = false
        heartRateDays = [:]
        sleepDays = [:]
    }

    /// Removes the key from the Keychain. Data already imported stays.
    func disconnect() {
        keyStore.delete()
        client.reset()
        isConnected = false
        needsReconnect = false
        lastSync = nil
        lastError = nil
        heartRateDays = [:]
        sleepDays = [:]
    }

    public func requestAuthorization() async throws {}

    /// Garmin has no "first day" endpoint: looks back a year at a time until a year has no data.
    public func earliestSampleDate() async throws -> Date? {
        var end = calendar.startOfDay(for: .now)
        var earliest: Date?
        for _ in 0..<Self.maxHistoryYears {
            let start = calendar.dayStart(byAdding: -(Self.dailyChunk - 1), to: end)
            let days = try await call(.dailySummaries) { try await dailies(from: start, to: end) }
            guard let first = days.filter(\.hasData).compactMap({ GarminData.parseDay($0.calendarDate, calendar: calendar) }).min() else { break }
            earliest = first
            end = calendar.dayStart(byAdding: -1, to: start)
        }
        return earliest
    }

    public func batch(for days: DateInterval) async throws -> HealthBatch {
        let first = days.start
        let last = calendar.dayStart(byAdding: -1, to: days.end)
        var dailies: [GarminData.Daily] = [], sleep: [GarminData.Sleep] = [], hrv: [GarminData.HRV] = []
        for (start, end) in chunks(from: first, to: last, days: Self.dailyChunk) {
            dailies += try await call(.dailySummaries) { try await self.dailies(from: start, to: end) }
        }
        for (start, end) in chunks(from: first, to: last, days: Self.sleepChunk) {
            sleep += try await call(.sleep) { try await self.sleep(from: start, to: end) }
        }
        for (start, end) in chunks(from: first, to: last, days: Self.hrvChunk) {
            hrv += try await call(.hrv) { try await self.hrv(from: start, to: end) }
        }
        let activities = try await call(.activities) { try await self.activities(from: first, to: last) }
        lastSync = .now
        lastError = nil
        return GarminData.batch(days: days, dailies: dailies, sleep: sleep, hrv: hrv, activities: activities, calendar: calendar)
    }

    /// Garmin's intraday heart rate as 5-minute averages, one request per day, for days Apple Health has none (#95, #97).
    /// Days Garmin can't return right now are left out, and nothing is fetched while disconnected, so an offline
    /// phone leaves those cards empty instead of failing them.
    public func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        guard isAvailable else { return [] }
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

    /// One day's heart rate, nil if the request failed. Requests start at once, so a window's days load in
    /// parallel, and cards built in parallel share a request in flight.
    private func heartRate(on day: Date) -> Task<[TimedValue]?, Never> {
        let now = clock()
        if let cached = heartRateDays[day], isCurrent(cached, day: day, now: now) { return cached.values }
        let values = Task { () -> [TimedValue]? in
            do {
                let data = try await call(.heartRate) { try await client.get("/wellness-service/wellness/dailyHeartRate", ["date": key(day)]) }
                return try data.map { GarminData.heartRate(try JSONDecoder().decode(GarminData.DailyHeartRate.self, from: $0)) } ?? []
            } catch {
                if heartRateDays[day]?.fetched == now { heartRateDays[day]?.failed = true }
                return nil
            }
        }
        heartRateDays[day] = CachedDay(fetched: now, values: values)
        return values
    }

    /// Each night's bed-to-wake period, without stages: Garmin's API has no stage timeline (#96). Cached and left out
    /// on failure as heart rate is, with one request per `sleepChunk` days of nights not yet cached.
    public func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] {
        guard isAvailable else { return [] }
        let now = clock()
        // A night that overlaps the interval ends on its first day through the day after its last.
        var days: [Date] = []
        var day = calendar.startOfDay(for: interval.start)
        let last = min(calendar.dayStart(byAdding: 1, to: calendar.startOfDay(for: interval.end)), calendar.startOfDay(for: now))
        while day <= last {
            days.append(day)
            day = calendar.dayStart(byAdding: 1, to: day)
        }
        let stale = days.filter { day in sleepDays[day].map { !isCurrent($0, day: day, now: now) } ?? true }
        // Only runs of consecutive stale days are requested, so a failed request can't replace a day still current.
        var runs: [[Date]] = []
        for day in stale {
            if let previous = runs.last?.last, calendar.dayStart(byAdding: 1, to: previous) == day {
                runs[runs.count - 1].append(day)
            } else {
                runs.append([day])
            }
        }
        for run in runs {
            for (start, end) in chunks(from: run.first!, to: run.last!, days: Self.sleepChunk) {
                let chunk = run.filter { $0 >= start && $0 <= end }
                let nights = Task { () -> [Date: SleepPeriod]? in
                    do {
                        return GarminData.sleepPeriods(try await call(.sleep) { try await sleep(from: start, to: end) }, calendar: calendar)
                    } catch {
                        for day in chunk where sleepDays[day]?.fetched == now { sleepDays[day]?.failed = true }
                        return nil
                    }
                }
                for day in chunk { sleepDays[day] = CachedDay(fetched: now, values: nights) }
            }
        }
        var periods: [SleepPeriod] = []
        for day in days {
            if let night = await sleepDays[day]?.values.value?[day], night.start < interval.end, night.end > interval.start {
                periods.append(night)
            }
        }
        return periods
    }

    /// Watches can sync hours late, so a day is final only a full day after it ends; until then it's fetched again
    /// after `refreshInterval`, and after a failure after `failureRetry`.
    private func isCurrent<Value>(_ cached: CachedDay<Value>, day: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(cached.fetched)
        let final = cached.fetched >= calendar.dayStart(byAdding: 2, to: day)
        return cached.failed ? age < Self.failureRetry : final || age < refreshInterval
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

    private func dailies(from start: Date, to end: Date) async throws -> [GarminData.Daily] {
        let data = try await client.get("/usersummary-service/v2/dailysummaries", ["startDate": key(start), "endDate": key(end)])
        return try data.map { try JSONDecoder().decode(GarminData.DailySummaries.self, from: $0).data } ?? []
    }

    private func sleep(from start: Date, to end: Date) async throws -> [GarminData.Sleep] {
        let data = try await client.get("/sleep-service/sleep/dailySleepSummariesByDate", ["startDate": key(start), "endDate": key(end)])
        return try data.map { try JSONDecoder().decode([GarminData.Sleep].self, from: $0) } ?? []
    }

    private func hrv(from start: Date, to end: Date) async throws -> [GarminData.HRV] {
        let data = try await client.get("/hrv-service/hrv/daily/\(key(start))/\(key(end))")
        return try data.map { try JSONDecoder().decode(GarminData.HRVSummaries.self, from: $0).hrvSummaries } ?? []
    }

    /// All activities that started between the two days, a page at a time.
    private func activities(from start: Date, to end: Date) async throws -> [GarminData.Activity] {
        var activities: [GarminData.Activity] = []
        while true {
            let data = try await client.get("/activitylist-service/activities/search/activities", [
                "startDate": key(start), "endDate": key(end),
                "start": "\(activities.count)", "limit": "\(Self.activityPage)",
            ])
            let page = try data.map { try JSONDecoder().decode([GarminData.Activity].self, from: $0) } ?? []
            // A page with nothing new means Garmin ignored `start`; asking again would loop forever.
            let known = Set(activities.compactMap(\.activityId))
            guard page.contains(where: { $0.activityId.map { !known.contains($0) } ?? true }) else { return activities }
            activities += page
            if page.count < Self.activityPage { return activities }
        }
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

    static func parseDay(_ calendarDate: String?, calendar: Calendar) -> Date? {
        guard let calendarDate else { return nil }
        let parts = calendarDate.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func batch(days: DateInterval, dailies: [Daily], sleep: [Sleep], hrv: [HRV], activities: [Activity],
                      calendar: Calendar) -> HealthBatch {
        var batch = HealthBatch(days: days)
        let origin = [GarminSource.originName]
        func add(_ metric: QuantityMetric, _ value: Double?, on day: Date) {
            guard let value else { return }
            batch.daily[metric, default: []].append(DayValue(day: day, value: value))
            batch.origins[DataKind(metric), default: [:]][day] = origin
        }

        // Blood oxygen and respiration: the overnight averages, else the day's.
        var overnightSpO2: [Date: Double] = [:], overnightRespiration: [Date: Double] = [:]
        var vitals: [Date: OvernightVitals] = [:]
        for night in sleep {
            let start = night.sleepStartTimestampGMT.map { Date(timeIntervalSince1970: $0 / 1000) }
            let end = night.sleepEndTimestampGMT.map { Date(timeIntervalSince1970: $0 / 1000) }
            guard let day = end.map({ SleepNight.wakeDay(forEnd: $0, calendar: calendar) }) ?? parseDay(night.calendarDate, calendar: calendar),
                  days.holds(day) else { continue }
            var stages: [SleepStage: TimeInterval] = [:]
            stages[.deep] = night.deepSleepSeconds
            stages[.core] = night.lightSleepSeconds
            stages[.rem] = night.remSleepSeconds
            stages[.awake] = night.awakeSleepSeconds
            let staged = [SleepStage.deep, .core, .rem].contains { (stages[$0] ?? 0) > 0 }
            let unspecified = staged ? 0 : night.sleepTimeSeconds ?? 0
            guard staged || unspecified > 0 else { continue }
            batch.sleepNights.append(SleepNight(wakeDay: day, stages: stages, unspecified: unspecified))
            batch.origins[.sleep, default: [:]][day] = origin
            vitals[day] = OvernightVitals(wakeDay: day, bedtime: start, wakeTime: end)
            overnightSpO2[day] = night.averageSpO2Value
            overnightRespiration[day] = night.averageRespirationValue
        }

        for night in hrv {
            guard let value = night.lastNightAvg, let day = parseDay(night.calendarDate, calendar: calendar), days.holds(day) else { continue }
            vitals[day, default: OvernightVitals(wakeDay: day)].hrv = value
            batch.origins[.overnightHRV, default: [:]][day] = origin
        }
        batch.overnight = vitals.values.sorted { $0.wakeDay < $1.wakeDay }

        for summary in dailies {
            guard let day = parseDay(summary.calendarDate, calendar: calendar), days.holds(day) else { continue }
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

    /// Each night's bed-to-wake period by the day it ended, as `batch` keys its nights.
    static func sleepPeriods(_ sleep: [Sleep], calendar: Calendar) -> [Date: SleepPeriod] {
        var periods: [Date: SleepPeriod] = [:]
        for night in sleep {
            guard let start = night.sleepStartTimestampGMT.map({ Date(timeIntervalSince1970: $0 / 1000) }),
                  let end = night.sleepEndTimestampGMT.map({ Date(timeIntervalSince1970: $0 / 1000) }), start < end
            else { continue }
            periods[SleepNight.wakeDay(forEnd: end, calendar: calendar)] = SleepPeriod(start: start, end: end, stage: nil)
        }
        return periods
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
