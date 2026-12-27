import Foundation

/// One calendar day's value; `value` is nil when Apple Health has nothing for that day.
public nonisolated struct DayValue: Equatable, Sendable {
    public let day: Date
    public let value: Double?

    public init(day: Date, value: Double?) {
        self.day = day
        self.value = value
    }
}

/// Quantity metrics read from Apple Health, in the units the app displays.
public nonisolated enum QuantityMetric: CaseIterable, Sendable {
    case restingHeartRate, hrv, oxygenSaturation, respiratoryRate, wristTemperature
    case steps, activeEnergy, exerciseMinutes, distance, floors, vo2Max
    /// From smart scales or entered by hand (#132): kilograms, percent, kilograms, centimeters.
    case bodyMass, bodyFat, leanBodyMass, height
    /// Cuff readings (#135), millimetres of mercury, averaged per day.
    case bloodPressureSystolic, bloodPressureDiastolic
    /// iPhone's mobility metrics (#136), averaged per day: m/s, centimeters, percent, percent.
    case walkingSpeed, walkingStepLength, walkingAsymmetry, walkingSteadiness

    /// The other number of a blood pressure reading, which must come from the same app and day.
    public var bloodPressurePartner: QuantityMetric? {
        switch self {
        case .bloodPressureSystolic: .bloodPressureDiastolic
        case .bloodPressureDiastolic: .bloodPressureSystolic
        default: nil
        }
    }

    /// Body measurements keep the day's last reading, as a scale shows it, rather than averaging weighings.
    public var usesLatestReading: Bool {
        switch self {
        case .bodyMass, .bodyFat, .leanBodyMass, .height: true
        default: false
        }
    }

    /// Summed per day (steps) vs averaged per day (heart rate).
    public var isCumulative: Bool {
        switch self {
        case .steps, .activeEnergy, .exerciseMinutes, .distance, .floors: true
        default: false
        }
    }

    /// A value of 0 or below is a source's "no reading", not a measurement (#246, #249, #262): no one has a resting
    /// heart rate, HRV, blood oxygen, breathing rate or VO₂ max of 0. Totals, wrist temperature (a deviation) and
    /// walking asymmetry can be 0.
    var zeroIsNoReading: Bool {
        switch self {
        case .restingHeartRate, .hrv, .oxygenSaturation, .respiratoryRate, .vo2Max: true
        default: false
        }
    }

    /// `value`, or nil when it's a source's "no reading" (`zeroIsNoReading`).
    public func reading(_ value: Double?) -> Double? {
        guard let value, zeroIsNoReading, value <= 0 else { return value }
        return nil
    }

    /// Smallest half-width of the normal range, so normal day-to-day noise isn't flagged.
    public var minimumHalfWidth: Double {
        switch self {
        case .restingHeartRate: 3
        case .hrv: 6
        case .oxygenSaturation: 1.5
        case .respiratoryRate: 1
        case .wristTemperature: 0.4
        default: 0
        }
    }
}

/// Time Apple Health records for an activity, read live for journal suggestions.
public nonisolated enum TimedActivity: Sendable {
    /// Mindful sessions, such as Mindfulness or a meditation app.
    case mindfulness
    /// Time in daylight, measured by Apple Watch.
    case daylight
}

/// What Apple Health records someone drank on a day, read live for journal suggestions (#130).
public nonisolated enum Intake: Sendable {
    /// Alcoholic drinks, as logged in a drink-tracking or nutrition app.
    case alcoholicDrinks
    /// Caffeine in milligrams.
    case caffeine
}

public nonisolated enum SleepStage: String, CaseIterable, Codable, Sendable {
    case awake, rem, core, deep
}

/// Sleep that ended on `wakeDay`. Durations in seconds.
public nonisolated struct SleepNight: Equatable, Sendable {
    public let wakeDay: Date
    public var stages: [SleepStage: TimeInterval]
    /// Asleep time not split into stages (e.g. from apps without stage tracking).
    public var unspecified: TimeInterval

    public init(wakeDay: Date, stages: [SleepStage: TimeInterval], unspecified: TimeInterval) {
        self.wakeDay = wakeDay
        self.stages = stages
        self.unspecified = unspecified
    }

    public var asleep: TimeInterval {
        unspecified + (stages[.core] ?? 0) + (stages[.deep] ?? 0) + (stages[.rem] ?? 0)
    }

    /// The day a stretch of sleep ending at `end` counts toward. Sleep ending after 18:00 belongs to the
    /// next morning, so a night that starts before midnight stays in one piece.
    public static func wakeDay(forEnd end: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: end.addingTimeInterval(6 * 3600))
    }

    /// Sleep at least this far from the rest of the day's sleep is a separate sleep, such as a nap. Within a
    /// night, watches record waking as awake samples, so a gap this long means the night had ended.
    static let separateSleepGap: TimeInterval = 2 * 3600

    /// The night's main sleep out of everything that counts toward one `wakeDay`: the longest stretch of
    /// samples with no gap of `separateSleepGap`. Naps and evening dozes would otherwise add to the night's
    /// totals and move its bed and wake times (#101).
    public static func mainSleep<T>(_ items: [T], start: (T) -> Date, end: (T) -> Date) -> [T] {
        separateSleeps(items, start: start, end: end).max { $0.span.duration < $1.span.duration }?.items ?? []
    }

    /// `items` split into stretches with no gap of `separateSleepGap`, earliest first.
    public static func separateSleeps<T>(_ items: [T], start: (T) -> Date, end: (T) -> Date) -> [(items: [T], span: DateInterval)] {
        let sorted = items.sorted { start($0) < start($1) }
        var stretches: [(items: [T], start: Date, end: Date)] = []
        for item in sorted {
            if let last = stretches.last, start(item).timeIntervalSince(last.end) < separateSleepGap {
                stretches[stretches.count - 1].items.append(item)
                stretches[stretches.count - 1].end = max(last.end, end(item))
            } else {
                stretches.append(([item], start(item), end(item)))
            }
        }
        return stretches.map { ($0.items, DateInterval(start: $0.start, end: max($0.start, $0.end))) }
    }
}

/// IDs stored with every value a source saved, so they must never change.
public nonisolated enum HealthSourceID {
    public static let appleHealth = "appleHealth"
}

public nonisolated struct WorkoutSummary: Hashable, Sendable {
    /// The workout's ID in its source, e.g. the Apple Health sample UUID; stable across devices.
    public let id: String
    public let start: Date
    public let duration: TimeInterval
    /// The name it was saved with, in the language it was imported in; only for a workout whose type is unknown.
    public var storedName: String?
    public let symbol: String
    public let energyKcal: Double?
    public let averageHeartRate: Double?
    /// The `HealthSource.id` the workout came from.
    public var source: String = HealthSourceID.appleHealth
    /// The app or device inside the source that recorded it, e.g. "Garmin Connect · Forerunner 265".
    public var origin: String?
    /// Apple's `HKWorkoutActivityType` raw value, which names it (see `WorkoutActivityType`); nil when unknown (#196).
    public var activityType: Int?

    public init(id: String, start: Date, duration: TimeInterval, storedName: String? = nil, symbol: String,
                energyKcal: Double?, averageHeartRate: Double?, source: String = HealthSourceID.appleHealth,
                origin: String? = nil, activityType: Int? = nil) {
        self.id = id
        self.start = start
        self.duration = duration
        self.storedName = storedName
        self.symbol = symbol
        self.energyKcal = energyKcal
        self.averageHeartRate = averageHeartRate
        self.source = source
        self.origin = origin
        self.activityType = activityType
    }
}

/// What a workout's own screen needs beyond its summary, read live from Apple Health on this device.
public nonisolated struct WorkoutDetail: Equatable, Sendable {
    /// Heart rate readings during the workout, oldest first.
    public var heartRate: [TimedValue] = []
    public var maxHeartRate: Double?
    /// Total distance in meters, as Apple Health sums it.
    public var distance: Double?
    /// Distance covered so far, in meters, at the end of each distance sample, oldest first.
    public var distanceTrack: [TimedValue] = []
    /// Meters climbed.
    public var elevationGain: Double?
    /// The GPS route, if the workout recorded one.
    public var route: [RoutePoint] = []
    /// How far heart rate fell in the minute after the workout, in bpm (#131).
    public var heartRateRecovery: Double?
    /// How hard the workout was, 1–10, from Apple Health on iOS 18 and later (#134).
    public var effort: WorkoutEffort?

    public init(heartRate: [TimedValue] = [], maxHeartRate: Double? = nil, distance: Double? = nil,
                distanceTrack: [TimedValue] = [], elevationGain: Double? = nil, route: [RoutePoint] = [],
                heartRateRecovery: Double? = nil, effort: WorkoutEffort? = nil) {
        self.heartRate = heartRate
        self.maxHeartRate = maxHeartRate
        self.distance = distance
        self.distanceTrack = distanceTrack
        self.elevationGain = elevationGain
        self.route = route
        self.heartRateRecovery = heartRateRecovery
        self.effort = effort
    }
}

/// A workout's effort rating on Apple's 1–10 scale: the user's own, or else Apple's estimate (#134).
public nonisolated struct WorkoutEffort: Equatable, Sendable {
    public let score: Double
    public let isEstimate: Bool

    public init(score: Double, isEstimate: Bool) {
        self.score = score
        self.isEstimate = isEstimate
    }
}

public nonisolated struct RoutePoint: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// A value at a point in time, e.g. the average heart rate of a 5-minute interval starting at `date`.
public nonisolated struct TimedValue: Equatable, Sendable {
    public let date: Date
    public let value: Double

    public init(date: Date, value: Double) {
        self.date = date
        self.value = value
    }
}

/// A stretch of sleep in one stage. `stage` is nil for asleep time without stage detail.
public nonisolated struct SleepPeriod: Equatable, Codable, Sendable {
    public let start: Date
    public let end: Date
    public let stage: SleepStage?

    public init(start: Date, end: Date, stage: SleepStage?) {
        self.start = start
        self.end = end
        self.stage = stage
    }
}

/// One sleep as one device recorded it: a night or a nap.
public nonisolated struct SleepRecording: Equatable, Sendable {
    /// The day it counts toward; see `SleepNight.wakeDay`.
    public let wakeDay: Date
    /// Oldest first and never overlapping.
    public let periods: [SleepPeriod]
    /// The app or device inside the source that recorded it.
    public var origin: String?
    public let start: Date
    public let end: Date

    /// `periods` must not be empty.
    public init(wakeDay: Date, periods: [SleepPeriod], origin: String? = nil) {
        self.wakeDay = wakeDay
        self.periods = periods
        self.origin = origin
        start = periods.map(\.start).min()!
        end = periods.map(\.end).max()!
    }

    /// Time per stage, with asleep time that has no stage kept apart.
    public var night: SleepNight {
        var night = SleepNight(wakeDay: wakeDay, stages: [:], unspecified: 0)
        for period in periods {
            let duration = period.end.timeIntervalSince(period.start)
            if let stage = period.stage { night.stages[stage, default: 0] += duration } else { night.unspecified += duration }
        }
        return night
    }
}

/// How a device turns heartbeats into one HRV number. The two aren't comparable.
public nonisolated enum HRVMethod: String, Sendable {
    /// Apple Health's.
    case sdnn
    /// Garmin's.
    case rmssd
    /// From a file whose device doesn't say.
    case unknown
}

/// Vitals measured while asleep, for the night that ended on `wakeDay`. Daytime readings are
/// left out: they move with stress, caffeine and activity, which makes them noisy for recovery.
public nonisolated struct OvernightVitals: Equatable, Sendable {
    public let wakeDay: Date
    /// Average HRV (SDNN, ms) of readings taken while asleep.
    public var hrv: Double?
    /// Lowest 5-minute average heart rate while asleep. Read from the store, a Garmin night has its daily resting
    /// heart rate here instead, as Garmin's API has no sleeping minimum (`StoredDay.nightHeartRate`).
    public var heartRate: Double?
    /// When the night's sleep started and ended, for sleep consistency.
    public var bedtime: Date?
    public var wakeTime: Date?

    public init(wakeDay: Date, hrv: Double? = nil, heartRate: Double? = nil, bedtime: Date? = nil,
                wakeTime: Date? = nil) {
        self.wakeDay = wakeDay
        self.hrv = hrv
        self.heartRate = heartRate
        self.bedtime = bedtime
        self.wakeTime = wakeTime
    }

    /// Groups readings by the night they fall in. All arrays must be sorted by time; awake periods are skipped.
    static func make(hrv: [TimedValue], heartRate: [TimedValue], sleep: [SleepPeriod], calendar: Calendar) -> [OvernightVitals] {
        let nights = Dictionary(grouping: sleep.filter { $0.stage != .awake }) { SleepNight.wakeDay(forEnd: $0.end, calendar: calendar) }
            .mapValues { SleepNight.mainSleep($0, start: \.start, end: \.end) }
        let asleep = nights.values.flatMap { $0 }.sorted { $0.start < $1.start }
        let hrvByNight = byNight(hrv, asleep, calendar)
        let heartRateByNight = byNight(heartRate, asleep, calendar)
        return nights.keys.sorted().map { day in
            OvernightVitals(
                wakeDay: day,
                hrv: Baseline.average(hrvByNight[day] ?? []),
                heartRate: heartRateByNight[day]?.min(),
                bedtime: nights[day]?.map(\.start).min(),
                wakeTime: nights[day]?.map(\.end).max()
            )
        }
    }

    /// Each night's HRV and heart rate from one app, so a night's values come from one device: the app with the most
    /// days of HRV in the `SourceMerge.coverageDays` before the night's day ends, chosen per night so the result
    /// doesn't depend on how many days are read at once (#261). Heart rate comes from that app when it has some that
    /// night, else from every app (`allHeartRate`), so an app with HRV on only a few nights doesn't leave the others
    /// without one. `hrv` and `heartRate` are by app ID, sorted by time; `hrv` should reach back `coverageDays`
    /// before the first night so its choice is made from the same days as any other read. `sources` names the app
    /// a night's values came from; nights with heart rate only from every app have none.
    public static func make(hrv: [String: [TimedValue]], heartRate: [String: [TimedValue]], allHeartRate: [TimedValue],
                     sleep: [SleepPeriod], calendar: Calendar) -> (nights: [OvernightVitals], sources: [Date: String]) {
        let fromAll = make(hrv: [], heartRate: allHeartRate, sleep: sleep, calendar: calendar)
        let byApp = hrv.mapValues { values in
            Dictionary(make(hrv: values, heartRate: [], sleep: sleep, calendar: calendar).map { ($0.wakeDay, $0) },
                       uniquingKeysWith: { first, _ in first })
        }
        let heartRateByApp = heartRate.mapValues { values in
            Dictionary(make(hrv: [], heartRate: values, sleep: sleep, calendar: calendar).map { ($0.wakeDay, $0.heartRate) },
                       uniquingKeysWith: { first, _ in first })
        }
        let hrvDays = hrv.mapValues { Set($0.map { calendar.startOfDay(for: $0.date) }) }
        var sources: [Date: String] = [:]
        let nights = fromAll.map { night -> OvernightVitals in
            let end = calendar.dayStart(byAdding: 1, to: night.wakeDay)
            let start = calendar.dayStart(byAdding: -SourceMerge.coverageDays, to: end)
            let counts = hrvDays.mapValues { days in days.filter { $0 >= start && $0 < end }.count }.filter { $0.value > 0 }
            // Most days first, then by ID, as `SourceMerge.preferredByDay` orders apps.
            guard let main = counts.keys.max(by: { (counts[$0]!, $1) < (counts[$1]!, $0) }) else { return night }
            let ownHRV = byApp[main]?[night.wakeDay]?.hrv
            let ownHeartRate = heartRateByApp[main]?[night.wakeDay] ?? nil
            var result = night
            result.hrv = ownHRV
            result.heartRate = ownHeartRate ?? night.heartRate
            if ownHRV != nil || ownHeartRate != nil { sources[night.wakeDay] = main }
            return result
        }
        return (nights, sources)
    }

    /// One pass over both sorted lists, since a year of 5-minute heart rate is ~100k values.
    private static func byNight(_ values: [TimedValue], _ periods: [SleepPeriod], _ calendar: Calendar) -> [Date: [Double]] {
        var result: [Date: [Double]] = [:]
        var index = 0
        for value in values {
            while index < periods.count, periods[index].end <= value.date { index += 1 }
            guard index < periods.count, periods[index].start <= value.date else { continue }
            result[SleepNight.wakeDay(forEnd: periods[index].end, calendar: calendar), default: []].append(value.value)
        }
        return result
    }
}

/// The kinds of imported data Grada keeps origins for, in the order Settings › Data Sources › Data by Type lists them.
/// Raw values are stored with each day, so they must never change.
public nonisolated enum DataKind: String, CaseIterable, Identifiable, Sendable {
    case restingHeartRate, hrv, overnightHRV, oxygenSaturation, respiratoryRate, wristTemperature, vo2Max
    case bodyMass, bodyFat, leanBodyMass, height
    case bloodPressureSystolic, bloodPressureDiastolic
    case walkingSpeed, walkingStepLength, walkingAsymmetry, walkingSteadiness
    case sleep
    case steps, activeEnergy, exerciseMinutes, distance, floors, standHours
    case workouts

    public var id: String { rawValue }

    public init(_ metric: QuantityMetric) {
        self = switch metric {
        case .restingHeartRate: .restingHeartRate
        case .hrv: .hrv
        case .oxygenSaturation: .oxygenSaturation
        case .respiratoryRate: .respiratoryRate
        case .wristTemperature: .wristTemperature
        case .steps: .steps
        case .activeEnergy: .activeEnergy
        case .exerciseMinutes: .exerciseMinutes
        case .distance: .distance
        case .floors: .floors
        case .vo2Max: .vo2Max
        case .bodyMass: .bodyMass
        case .bodyFat: .bodyFat
        case .leanBodyMass: .leanBodyMass
        case .height: .height
        case .bloodPressureSystolic: .bloodPressureSystolic
        case .bloodPressureDiastolic: .bloodPressureDiastolic
        case .walkingSpeed: .walkingSpeed
        case .walkingStepLength: .walkingStepLength
        case .walkingAsymmetry: .walkingAsymmetry
        case .walkingSteadiness: .walkingSteadiness
        }
    }
}

/// Where one night's overnight HRV came from: the connection Grada imported it through (its `LiveHealthSource.id`)
/// and the apps or devices that connection named for it. Names are shown as stored; no device is inferred (#286).
public nonisolated struct NightSource: Hashable, Sendable {
    public let connection: String
    public let origins: [String]

    public init(connection: String, origins: [String]) {
        self.connection = connection
        self.origins = origins
    }
}

/// An app or device whose data Grada used, and the last day it did.
public nonisolated struct DataOrigin: Hashable, Sendable {
    public let name: String
    public let lastDay: Date

    public init(name: String, lastDay: Date) {
        self.name = name
        self.lastDay = lastDay
    }
}

/// Biological sex as Apple Health records it; zone tables like VO₂ max fitness depend on it.
public nonisolated enum BiologicalSex: String, Sendable { case female, male }

/// Birth date and sex entered in Settings › Profile, for when Apple Health can't provide them (#99), and the
/// name notifications greet with (#221). Kept in this device's settings.
public nonisolated enum EnteredProfile {
    /// Seconds since 1970; 0 when not entered.
    public static let birthDateKey = "profile.birthDate"
    /// A `BiologicalSex` raw value; empty when not entered.
    public static let sexKey = "profile.sex"
    /// Empty when not entered. Apple Health has no name, and asking for Contacts isn't worth a greeting.
    public static let nameKey = "profile.name"

    /// Nil when not entered or only spaces.
    public static func name(defaults: UserDefaults = .standard) -> String? {
        let name = defaults.string(forKey: nameKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }

    public static func age(defaults: UserDefaults = .standard, calendar: Calendar = .current, now: Date) -> Int? {
        let seconds = defaults.double(forKey: birthDateKey)
        guard seconds != 0 else { return nil }
        return calendar.dateComponents([.year], from: Date(timeIntervalSince1970: seconds), to: now).year
    }

    public static func sex(defaults: UserDefaults = .standard) -> BiologicalSex? {
        defaults.string(forKey: sexKey).flatMap(BiologicalSex.init(rawValue:))
    }
}
