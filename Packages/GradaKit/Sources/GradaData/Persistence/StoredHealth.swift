import Foundation
import GradaDomain
import SwiftData

/// One day's results from one source, made from its original data and rebuilt from it at any time (#339). `dayKey` and
/// `source` together are the identity.
@Model
nonisolated final class DaySummary {
    /// "yyyy-MM-dd" in `timeZone`.
    var dayKey: String
    /// The `HealthSource.id` this row came from.
    var source: String
    var day: Date
    /// The identifier of the time zone that decided what counts toward the day.
    var timeZone: String = ""
    /// The version of the source's conversion that made this row.
    var version: Int = 0
    var updatedAt: Date = Date.distantPast

    var restingHeartRate: Double?
    var hrv: Double?
    /// An `HRVMethod` raw value, for `hrv` and `overnightHRV`; nil without either.
    var hrvMethod: String?
    var oxygenSaturation: Double?
    var respiratoryRate: Double?
    var wristTemperature: Double?
    /// Measured while asleep in the night that ended on this day.
    var overnightHRV: Double?
    var sleepingHeartRate: Double?
    var bedtime: Date?
    var wakeTime: Date?
    var steps: Double?
    var activeEnergy: Double?
    var exerciseMinutes: Double?
    var distance: Double?
    var floors: Double?
    var vo2Max: Double?
    var bodyMass: Double?
    var bodyFat: Double?
    var leanBodyMass: Double?
    var height: Double?
    var bloodPressureSystolic: Double?
    var bloodPressureDiastolic: Double?
    var walkingSpeed: Double?
    var walkingStepLength: Double?
    var walkingAsymmetry: Double?
    var walkingSteadiness: Double?
    var standHours: Double?

    /// Seconds per sleep stage for the night that ended on this day.
    var sleepCore: Double?
    var sleepDeep: Double?
    var sleepREM: Double?
    var sleepAwake: Double?
    var sleepUnspecified: Double?

    /// Names of the apps and devices inside the source that this day's values came from, keyed by
    /// `DataKind.rawValue`, e.g. ["hrv": ["Oura"], "steps": ["Oleg’s iPhone", "Oleg’s Apple Watch"]].
    var origins: [String: [String]] = [:]

    init(day: Date, dayKey: String, source: String) {
        self.day = day
        self.dayKey = dayKey
        self.source = source
    }

    func value(for metric: QuantityMetric) -> Double? {
        self[keyPath: Self.keyPath(for: metric)]
    }

    func setValue(_ value: Double?, for metric: QuantityMetric) {
        self[keyPath: Self.keyPath(for: metric)] = value
    }

    var sleepNight: SleepNight? {
        guard sleepCore != nil || sleepDeep != nil || sleepREM != nil || sleepUnspecified != nil else { return nil }
        var stages: [SleepStage: TimeInterval] = [:]
        stages[.core] = sleepCore
        stages[.deep] = sleepDeep
        stages[.rem] = sleepREM
        stages[.awake] = sleepAwake
        return SleepNight(wakeDay: day, stages: stages, unspecified: sleepUnspecified ?? 0)
    }

    /// Each stored sleep field with what `night` puts there, for writing a night field by field.
    static func sleepFields(_ night: SleepNight?) -> [(ReferenceWritableKeyPath<DaySummary, Double?>, Double?)] {
        [(\.sleepCore, night?.stages[.core]), (\.sleepDeep, night?.stages[.deep]), (\.sleepREM, night?.stages[.rem]),
         (\.sleepAwake, night?.stages[.awake]), (\.sleepUnspecified, night.map(\.unspecified))]
    }

    static func keyPath(for metric: QuantityMetric) -> ReferenceWritableKeyPath<DaySummary, Double?> {
        switch metric {
        case .restingHeartRate: \.restingHeartRate
        case .hrv: \.hrv
        case .oxygenSaturation: \.oxygenSaturation
        case .respiratoryRate: \.respiratoryRate
        case .wristTemperature: \.wristTemperature
        case .steps: \.steps
        case .activeEnergy: \.activeEnergy
        case .exerciseMinutes: \.exerciseMinutes
        case .distance: \.distance
        case .floors: \.floors
        case .vo2Max: \.vo2Max
        case .bodyMass: \.bodyMass
        case .bodyFat: \.bodyFat
        case .leanBodyMass: \.leanBodyMass
        case .height: \.height
        case .bloodPressureSystolic: \.bloodPressureSystolic
        case .bloodPressureDiastolic: \.bloodPressureDiastolic
        case .walkingSpeed: \.walkingSpeed
        case .walkingStepLength: \.walkingStepLength
        case .walkingAsymmetry: \.walkingAsymmetry
        case .walkingSteadiness: \.walkingSteadiness
        }
    }
}

/// One sleep from one source, a night or a nap, with its timeline.
@Model
nonisolated final class SleepSession {
    var source: String
    /// The day it counts toward, "yyyy-MM-dd" in `timeZone`.
    var dayKey: String
    var start: Date
    var end: Date
    /// `[SleepPeriod]` as JSON, oldest first.
    var periods: Data
    /// The app or device inside the source that recorded it.
    var origin: String?
    var timeZone: String
    var version: Int

    init(_ recording: SleepRecording, periods: Data, source: String, dayKey: String, timeZone: String, version: Int) {
        self.source = source
        self.dayKey = dayKey
        start = recording.start
        end = recording.end
        self.periods = periods
        origin = recording.origin
        self.timeZone = timeZone
        self.version = version
    }
}

/// An imported workout; `healthID` is its ID in its source, e.g. the Apple Health sample UUID.
@Model
nonisolated final class WorkoutRecord {
    var healthID: String
    /// The `HealthSource.id` this workout came from.
    var source: String
    /// The version of the source's conversion that made this row.
    var version: Int = 0
    var start: Date
    var duration: TimeInterval
    /// Shown only when the type is unknown, and empty otherwise.
    var name: String
    var symbol: String
    var energyKcal: Double?
    var averageHeartRate: Double?
    /// The app or device inside the source that recorded it.
    var origin: String?
    /// Apple's `HKWorkoutActivityType` raw value, which names the workout in the current language; nil when unknown (#196).
    var activityType: Int?

    init(_ workout: WorkoutSummary) {
        healthID = workout.id
        start = workout.start
        duration = workout.duration
        name = workout.storedName ?? ""
        symbol = workout.symbol
        energyKcal = workout.energyKcal
        averageHeartRate = workout.averageHeartRate
        source = workout.source
        origin = workout.origin
        activityType = workout.activityType
    }

    /// Known by its type, so a language change doesn't split a sport in two; `name` is in the language it was imported
    /// in, used only for a workout whose type is unknown.
    var summary: WorkoutSummary {
        let type = activityType ?? WorkoutNames.rawType(symbol: symbol)
        return WorkoutSummary(id: healthID, start: start, duration: duration, storedName: type == nil ? name : nil,
                              symbol: type.map { WorkoutNames.type(rawType: $0).symbol } ?? symbol,
                              energyKcal: energyKcal, averageHeartRate: averageHeartRate, source: source, origin: origin, activityType: type)
    }
}

/// A plain copy of a `DaySummary`, so rows read on a background context can be used anywhere; SwiftData
/// models must stay on the context that fetched them.
nonisolated struct StoredDay {
    let dayKey: String
    let source: String
    let day: Date
    let metrics: [QuantityMetric: Double]
    let standHours: Double?
    let overnightHRV: Double?
    let sleepingHeartRate: Double?
    let bedtime: Date?
    let wakeTime: Date?
    let sleepNight: SleepNight?
    let origins: [String: [String]]

    init(_ summary: DaySummary) {
        dayKey = summary.dayKey
        source = summary.source
        day = summary.day
        // A source's "no reading" stays out of every card, colour and score, and the next source fills the day (#262).
        metrics = Dictionary(uniqueKeysWithValues: QuantityMetric.allCases.compactMap { metric in
            metric.reading(summary.value(for: metric)).map { (metric, $0) }
        })
        standHours = summary.standHours
        overnightHRV = QuantityMetric.hrv.reading(summary.overnightHRV)
        sleepingHeartRate = QuantityMetric.restingHeartRate.reading(summary.sleepingHeartRate)
        bedtime = summary.bedtime
        wakeTime = summary.wakeTime
        sleepNight = summary.sleepNight
        origins = summary.origins
    }

    func value(for metric: QuantityMetric) -> Double? { metrics[metric] }

    /// Whether any value is a reading, not a source's "no reading" or a value a later batch cleared (#280).
    var hasReading: Bool {
        !metrics.isEmpty || standHours != nil || overnightHRV != nil || sleepingHeartRate != nil || sleepNight != nil
    }

    /// The night's heart rate: the lowest while asleep, or for a Garmin night its daily resting heart rate, since
    /// Garmin's API has no sleeping minimum (#242). Read here rather than imported, so days already stored get it.
    var nightHeartRate: Double? {
        sleepingHeartRate ?? (source == GarminSource.sourceID && sleepNight != nil ? metrics[.restingHeartRate] : nil)
    }
}

/// Card data read from the imported store, so cards load instantly and work offline. Each source's
/// rows are merged in the order the user set for the data's `SourceGroup`, which is `sources`' order until they
/// change it (#277): per day and metric, the first source with a value wins.
/// Heart rate through the day isn't in the results; it's read live from the sources.
/// Reads and merges on whatever executor calls it, never the main actor's by itself: each read opens its own
/// `ModelContext` on `container`, because a context and its models belong to one actor.
nonisolated struct StoredHealthData: HealthDataSource {
    let container: ModelContainer
    /// The default order of preference. Stored data from sources not listed here comes after them.
    var sources: [any LiveHealthSource] = []
    var calendar: Calendar = .autoupdatingCurrent
    /// Read on each call, not once: the app keeps one value past midnight.
    var now: @Sendable () -> Date = { .now }
    /// Where `EnteredProfile` and `SourcePriority` are kept.
    /// `UserDefaults` is safe to use from any thread, but the SDK doesn't declare it `Sendable`.
    nonisolated(unsafe) var defaults: UserDefaults = .standard
    /// Rows from `loadedSince` on, set by `withDaysLoaded(_:)`; nil to fetch on each read. Fetching costs
    /// about the same per row whatever is read, so a calendar of years of days fetched once per metric was slow.
    var loadedRows: [String: [StoredDay]]?
    var loadedSince: Date = .distantFuture

    @concurrent func withDaysLoaded(_ days: Int) async throws -> HealthDataSource {
        var copy = self
        copy.loadedSince = lastDays(days).first!
        copy.loadedRows = try rows(since: copy.loadedSince)
        return copy
    }

    /// Each day from the first source with heart rate that day, as daily values are; later sources are asked only
    /// for the span of days still empty (#97).
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        var missing = calendar.dayStarts(in: interval)
        var values: [TimedValue] = []
        for source in ordered(.heartRate) {
            guard let first = missing.first, let last = missing.last else { break }
            let span = DateInterval(start: max(first, interval.start),
                                    end: min(calendar.dayStart(byAdding: 1, to: last), interval.end))
            let byDay = Dictionary(grouping: try await source.heartRate(in: span)) { calendar.startOfDay(for: $0.date) }
            for day in missing where byDay[day] != nil { values += byDay[day]! }
            missing.removeAll { byDay[$0] != nil }
        }
        return values.sorted { $0.date < $1.date }
    }

    /// From the first source with any record of it that day; read live, since only journal suggestions use it.
    func time(in activity: TimedActivity, on day: Date) async throws -> TimeInterval? {
        let start = calendar.startOfDay(for: day)
        let interval = DateInterval(start: start, end: calendar.dayStart(byAdding: 1, to: start))
        for source in sources {
            if let time = try await source.time(in: activity, during: interval) { return time }
        }
        return nil
    }

    /// From the first source with any record of it that day; read live, since only journal suggestions use it.
    func intake(_ intake: Intake, on day: Date) async throws -> Double? {
        let start = calendar.startOfDay(for: day)
        let interval = DateInterval(start: start, end: calendar.dayStart(byAdding: 1, to: start))
        for source in sources {
            if let amount = try await source.intake(intake, during: interval) { return amount }
        }
        return nil
    }

    /// From the first source with any record of it, read live and never stored: cycle data stays in Apple Health (#137).
    func menstrualFlow(days: Int) async throws -> [FlowDay] {
        let start = lastDays(days).first!
        let interval = DateInterval(start: start, end: calendar.dayStart(byAdding: days, to: start))
        for source in sources {
            if let flow = try await source.menstrualFlow(during: interval) { return flow }
        }
        return []
    }

    /// Like `menstrualFlow(days:)`: from the first source with any, read live and never stored (#138).
    func cycleSigns(days: Int) async throws -> [CycleSign] {
        let start = lastDays(days).first!
        let interval = DateInterval(start: start, end: calendar.dayStart(byAdding: days, to: start))
        for source in sources {
            if let signs = try await source.cycleSigns(during: interval) { return signs }
        }
        return []
    }

    /// Each sleep comes whole from the first source that has it, as nights do in `sleepNights(days:)`, so stages from
    /// different devices aren't mixed (#96). A later source's sleep that overlaps one already taken is the same sleep, so
    /// a nap doesn't hide a night.
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] {
        let start = interval.start, end = interval.end
        let sessions = try ModelContext(container).fetch(FetchDescriptor<SleepSession>(predicate: #Predicate { $0.start < end && $0.end > start }))
        let rank = rank(.sleep)
        var taken: [DateInterval] = []
        var periods: [SleepPeriod] = []
        for session in sessions.sorted(by: { rank($0.source) == rank($1.source) ? $0.start < $1.start : rank($0.source) < rank($1.source) })
        where !taken.contains(where: { $0.start < session.end && session.start < $0.end }) {
            taken.append(DateInterval(start: session.start, end: session.end))
            periods += try JSONDecoder().decode([SleepPeriod].self, from: session.periods).filter { $0.start < end && $0.end > start }
        }
        return periods.sorted { $0.start < $1.start }
    }

    /// Detail from the workout's own source. Sources without workout heart rate (Garmin, FIT files, which have no
    /// source) get it from the heart rate over the workout's time instead (#98).
    func workoutDetail(_ workout: WorkoutSummary) async throws -> WorkoutDetail {
        var detail = try await sources.first { $0.id == workout.source }?.workoutDetail(workout) ?? WorkoutDetail()
        if detail.heartRate.isEmpty {
            detail.heartRate = try await heartRate(in: DateInterval(start: workout.start, duration: workout.duration))
            detail.maxHeartRate = detail.maxHeartRate ?? detail.heartRate.map(\.value).max()
        }
        return detail
    }

    /// From the first source that has it, else as entered in Settings › Profile (#99).
    func age() async throws -> Int? {
        await sourceAge() ?? EnteredProfile.age(defaults: defaults, calendar: calendar, now: now())
    }

    func biologicalSex() async throws -> BiologicalSex? {
        await sourceSex() ?? EnteredProfile.sex(defaults: defaults)
    }

    /// Sources are main-actor objects (HealthKit's characteristics are read there), so these hop to it.
    @MainActor private func sourceAge() -> Int? { sources.lazy.compactMap { $0.age() }.first }
    @MainActor private func sourceSex() -> BiologicalSex? { sources.lazy.compactMap { $0.biologicalSex() }.first }

    /// Whether `age()` and `biologicalSex()` come from a source rather than from what was entered (#121).
    @MainActor func providesProfile() -> (age: Bool, sex: Bool) {
        (sources.contains { $0.age() != nil }, sources.contains { $0.biologicalSex() != nil })
    }

    func highestHeartRate(days: Int) async throws -> Double? {
        for source in ordered(.heartRate) {
            if let highest = try await source.highestHeartRate(days: days) { return highest }
        }
        return nil
    }

    func highestHeartRate(days: Int, before end: Date) async throws -> Double? {
        let interval = DateInterval(start: calendar.date(byAdding: .day, value: -days, to: end)!, end: end)
        for source in ordered(.heartRate) {
            if let highest = try await source.highestHeartRate(in: interval) { return highest }
        }
        return nil
    }

    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        // Blood pressure only from a source with both numbers that day, so a pair isn't mixed between sources (#135).
        if let partner = metric.bloodPressurePartner {
            return try merged(days: days, .body) { $0.metrics[partner] == nil ? nil : $0.metrics[metric] }
        }
        return try merged(days: days, SourceGroup(metric)) { $0.value(for: metric) }
    }

    func standHours(days: Int) async throws -> [DayValue] {
        try merged(days: days, .activity) { $0.standHours }
    }

    /// HRV and heart rate each come from the first source that has them, as daily values do: Garmin writes sleep and
    /// heart rate to Apple Health, but its HRV only comes from its files. Both follow the overnight vitals order, so
    /// when two sources have both they come from one device, as Recovery compares them and Data by Type names one
    /// origin for them. Bed and wake time come together from one source in the sleep order, so a night's timing isn't
    /// mixed between devices. Heart rate is `nightHeartRate`.
    func overnight(days: Int) async throws -> [OvernightVitals] {
        let rows = try rows(days: days)
        let (sleep, vitals) = (rank(.sleep), rank(.overnightVitals))
        return lastDays(days).map { day in
            let timing = first(in: rows, on: day, by: sleep) { $0.bedtime != nil || $0.wakeTime != nil }
            return OvernightVitals(wakeDay: day,
                                   hrv: first(in: rows, on: day, by: vitals) { $0.overnightHRV != nil }?.overnightHRV,
                                   heartRate: first(in: rows, on: day, by: vitals) { $0.nightHeartRate != nil }?.nightHeartRate,
                                   bedtime: timing?.bedtime, wakeTime: timing?.wakeTime)
        }
    }

    /// The row `overnight(days:)` takes each night's HRV from, by the same order, with the origins stored for it.
    func overnightHRVSources(days: Int) async throws -> [NightSource?] {
        let rows = try rows(days: days)
        let vitals = rank(.overnightVitals)
        return lastDays(days).map { day in
            first(in: rows, on: day, by: vitals) { $0.overnightHRV != nil }.map {
                NightSource(connection: $0.source, origins: $0.origins[DataKind.overnightHRV.rawValue] ?? [])
            }
        }
    }

    /// Each night comes whole from one source; stages from different devices aren't mixed.
    func sleepNights(days: Int) async throws -> [SleepNight] {
        let rows = try rows(days: days)
        let rank = rank(.sleep)
        return lastDays(days).compactMap { day in first(in: rows, on: day, by: rank) { $0.sleepNight != nil }?.sleepNight }
    }

    func workouts(days: Int) async throws -> [WorkoutSummary] {
        try workouts(since: lastDays(days).first!)
    }

    /// The value on the newest day that has one; on that day the first source in order wins, as for daily values.
    /// Fetches only the days that have one.
    func latest(_ metric: QuantityMetric) async throws -> Double? {
        let predicate: Predicate<DaySummary>
        switch metric {
        case .height: predicate = #Predicate { $0.height != nil }
        case .bodyMass: predicate = #Predicate { $0.bodyMass != nil }
        default: return try await daily(metric, days: 3650).last { $0.value != nil }?.value
        }
        let context = ModelContext(container)
        var newest = FetchDescriptor<DaySummary>(predicate: predicate, sortBy: [SortDescriptor(\.day, order: .reverse)])
        newest.fetchLimit = 1
        guard let key = try context.fetch(newest).first?.dayKey else { return nil }
        // By day key, not instant: the same day stored in another time zone starts at a different instant (#118).
        let sameDay = try context.fetch(FetchDescriptor<DaySummary>(predicate: #Predicate { $0.dayKey == key }))
            .filter { $0.value(for: metric) != nil }
        let rank = rank(SourceGroup(metric))
        return sameDay.min { rank($0.source) < rank($1.source) }?.value(for: metric)
    }

    /// Read live from each workout's own source, like the rest of a workout's detail.
    func heartRateRecovery(days: Int) async throws -> [DayValue] {
        let workouts = try await workouts(days: days)
        var values: [String: Double] = [:]
        for (sourceID, ofSource) in Dictionary(grouping: workouts, by: \.source) {
            guard let source = sources.first(where: { $0.id == sourceID }) else { continue }
            values.merge(try await source.heartRateRecovery(after: ofSource)) { first, _ in first }
        }
        return HeartRateRecovery.byDay(values, workouts: workouts, days: lastDays(days), calendar: calendar)
    }

    /// Read live from each workout's own source, like heart rate recovery.
    func workoutEfforts(days: Int) async throws -> [String: WorkoutEffort] {
        var efforts: [String: WorkoutEffort] = [:]
        for (sourceID, ofSource) in Dictionary(grouping: try await workouts(days: days), by: \.source) {
            guard let source = sources.first(where: { $0.id == sourceID }) else { continue }
            efforts.merge(try await source.effort(of: ofSource)) { first, _ in first }
        }
        return efforts
    }

    /// Per kind, the first source in its group's order with origins wins each day, as it does for the values.
    func origins() async throws -> [DataKind: [DataOrigin]] {
        var lastDay: [DataKind: [String: Date]] = [:]
        let ranks = Dictionary(uniqueKeysWithValues: SourceGroup.allCases.map { ($0, rank($0)) })
        for dayRows in try rows(since: .distantPast).values {
            for kind in DataKind.allCases {
                let rank = ranks[SourceGroup(kind)]!
                guard let row = dayRows.filter({ !($0.origins[kind.rawValue] ?? []).isEmpty })
                    .min(by: { rank($0.source) < rank($1.source) }) else { continue }
                for name in row.origins[kind.rawValue]! {
                    lastDay[kind, default: [:]][name] = max(lastDay[kind]?[name] ?? .distantPast, row.day)
                }
            }
        }
        for workout in try workouts(since: .distantPast) {
            guard let name = workout.origin else { continue }
            let day = calendar.startOfDay(for: workout.start)
            lastDay[.workouts, default: [:]][name] = max(lastDay[.workouts]?[name] ?? .distantPast, day)
        }
        return lastDay.mapValues { days in
            days.map { DataOrigin(name: $0, lastDay: $1) }.sorted { ($0.lastDay, $1.name) > ($1.lastDay, $0.name) }
        }
    }

    private func workouts(since start: Date) throws -> [WorkoutSummary] {
        let descriptor = FetchDescriptor<WorkoutRecord>(
            predicate: #Predicate { $0.start >= start },
            sortBy: [SortDescriptor(\.start, order: .reverse)]
        )
        var seen = Set<[String]>()
        let workouts = try ModelContext(container).fetch(descriptor).filter { seen.insert([$0.source, $0.healthID]).inserted }.map(\.summary)
        let rank = rank(.workouts)
        return SourceMerge.uniqueWorkouts(workouts) { lhs, rhs in
            rank(lhs.source) != rank(rhs.source) ? rank(lhs.source) < rank(rhs.source) : SourceMerge.mostDetail(lhs, rhs)
        }
    }

    func hourly(_ metric: QuantityMetric, on day: Date) async throws -> [TimedValue] {
        let start = calendar.startOfDay(for: day)
        let interval = DateInterval(start: start, end: calendar.dayStart(byAdding: 1, to: start))
        for source in ordered(SourceGroup(metric)) {
            let values = try await source.hourly(metric, in: interval)
            if !values.isEmpty { return values }
        }
        return []
    }

    func earliestDay() async throws -> Date? {
        var descriptor = FetchDescriptor<DaySummary>(sortBy: [SortDescriptor(\.day)])
        descriptor.fetchLimit = 1
        return try ModelContext(container).fetch(descriptor).first?.day
    }

    /// Newest rows first, a page at a time: a usable reading is nearly always on the first page, and a store of
    /// cleared rows is read through once.
    func hasReadings() async throws -> Bool {
        let context = ModelContext(container)
        // A day has a row per source, so the sort goes down to the source: pages of an unstable order could skip a row.
        var descriptor = FetchDescriptor<DaySummary>(sortBy: [SortDescriptor(\.day, order: .reverse),
                                                              SortDescriptor(\.dayKey), SortDescriptor(\.source)])
        descriptor.fetchLimit = 200
        var offset = 0
        while true {
            descriptor.fetchOffset = offset
            let page = try context.fetch(descriptor)
            if page.contains(where: { StoredDay($0).hasReading }) { return true }
            if page.count < descriptor.fetchLimit! { return false }
            offset += page.count
        }
    }

    /// For each day, the value from the first source in `group`'s order that has one.
    private func merged(days: Int, _ group: SourceGroup, _ value: (StoredDay) -> Double?) throws -> [DayValue] {
        let rows = try rows(days: days)
        let rank = rank(group)
        return lastDays(days).map { day in
            DayValue(day: day, value: first(in: rows, on: day, by: rank) { value($0) != nil }.flatMap(value))
        }
    }

    /// The best-ranked row on `day` that `matches`.
    private func first(in rows: [String: [StoredDay]], on day: Date, by rank: (String) -> SourceRank,
                       where matches: (StoredDay) -> Bool) -> StoredDay? {
        rows[DayKey.make(day, calendar: calendar)]?.filter(matches).min { rank($0.source) < rank($1.source) }
    }

    /// Rows by day key.
    private func rows(days: Int) throws -> [String: [StoredDay]] {
        let start = lastDays(days).first!
        // Extra days in `loadedRows` are harmless: callers look rows up by day.
        if let loadedRows, start >= loadedSince { return loadedRows }
        return try rows(since: start)
    }

    private func rows(since start: Date) throws -> [String: [StoredDay]] {
        // A day stored in a time zone further east starts before `start` as an instant (#118).
        let from = calendar.dayStart(byAdding: -1, to: start)
        let fetched = try ModelContext(container).fetch(FetchDescriptor<DaySummary>(predicate: #Predicate { $0.day >= from })).map(StoredDay.init)
        var seen = Set<[String]>()
        return Dictionary(grouping: fetched.filter { seen.insert([$0.dayKey, $0.source]).inserted }, by: \.dayKey)
    }

    /// Lower first: a listed source's position, then sources not listed by ID.
    private typealias SourceRank = (Int, String)

    /// Each source's rank in `group`: listed sources in the user's order, then any others by ID.
    private func rank(_ group: SourceGroup) -> (String) -> SourceRank {
        let order = SourcePriority.order(group, of: sources.map(\.id), defaults: defaults)
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return { (position[$0] ?? order.count, $0) }
    }

    /// The live sources in `group`'s order.
    private func ordered(_ group: SourceGroup) -> [any LiveHealthSource] {
        SourcePriority.order(group, of: sources.map(\.id), defaults: defaults).compactMap { id in
            sources.first { $0.id == id }
        }
    }

    private func lastDays(_ count: Int) -> [Date] {
        calendar.dayStarts(count, endingOn: now())
    }
}
