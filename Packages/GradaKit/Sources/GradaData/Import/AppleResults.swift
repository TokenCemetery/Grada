import Foundation
import GradaDomain
import HealthKit

/// An Apple Health type Grada stores the samples of.
nonisolated struct AppleType: Hashable, Sendable {
    /// The HealthKit identifier.
    let id: String
    /// Empty for categories.
    let unit: String
    /// The daily metric it feeds, if any.
    let metric: QuantityMetric?
    /// Days after a sample whose results it can change. A reading decides which app is preferred for as long as
    /// `SourceMerge.preferredByDay` looks back; sleep and heart rate can belong to the night that ends the next day.
    let reach: Int

    static func quantity(_ metric: QuantityMetric) -> AppleType {
        AppleType(id: metric.identifier.rawValue, unit: metric.unit.unitString, metric: metric,
                  reach: metric.isCumulative ? 0 : SourceMerge.coverageDays)
    }

    static let heartRate = AppleType(id: HKQuantityTypeIdentifier.heartRate.rawValue, unit: "count/min", metric: nil, reach: 1)
    static let sleep = AppleType(id: HKCategoryTypeIdentifier.sleepAnalysis.rawValue, unit: "", metric: nil, reach: 1)
    static let standHour = AppleType(id: HKCategoryTypeIdentifier.appleStandHour.rawValue, unit: "", metric: nil, reach: 0)

    static let all = QuantityMetric.allCases.map(quantity) + [heartRate, sleep, standHour]
}

/// Makes results from stored Apple Health data. Every choice between apps is made per day or per sleep, so a day's
/// results don't depend on which other days are converted with it (#339).
nonisolated enum AppleResults {
    typealias Total = (dayKey: String, values: [String: Double], origins: [String: [String]])

    static func batch(days: DateInterval, workoutSpan: DateInterval, calendar: Calendar, totals: [Total],
                      samples: (AppleType, _ from: Date, _ to: Date) throws -> [AppleSample],
                      workouts: (_ from: Date, _ to: Date) throws -> [AppleWorkoutData]) throws -> HealthBatch {
        var batch = HealthBatch(days: days)
        let dayStarts = calendar.dayStarts(in: days)
        guard let first = dayStarts.first else { return batch }
        batch.hrvMethod = .sdnn

        for total in totals {
            guard let day = DayKey.date(total.dayKey, calendar: calendar) else { continue }
            for metric in QuantityMetric.allCases where metric.isCumulative {
                let kind = DataKind(metric)
                if let value = total.values[kind.rawValue] { batch.daily[metric, default: []].append(DayValue(day: day, value: value)) }
                if let names = total.origins[kind.rawValue] { batch.origins[kind, default: [:]][day] = names }
            }
        }

        // The app of a reading depends on the days before it. A week more, as Walking Steadiness covers seven days.
        let coverageStart = calendar.dayStart(byAdding: -(SourceMerge.coverageDays + 7), to: first)
        // The next day too: an evening's sleep ends in the morning, and a sample counts toward the day it's about.
        let end = calendar.dayStart(byAdding: 1, to: days.end)
        var hrvSamples: [AppleSample] = []
        for metric in QuantityMetric.allCases where !metric.isCumulative {
            var readings = try samples(.quantity(metric), coverageStart, end)
            if metric == .hrv { hrvSamples = readings }
            if let partner = metric.bloodPressurePartner {
                readings = paired(readings, with: try samples(.quantity(partner), coverageStart, end))
            }
            let names = appNames(readings)
            for (value, app) in SourceMerge.preferredByDay(dailyReadings(readings, of: metric, calendar: calendar), days: dayStarts, calendar: calendar) {
                guard let app, value.value != nil else { continue }
                batch.daily[metric, default: []].append(value)
                batch.origins[DataKind(metric), default: [:]][value.day] = [names[app] ?? app]
            }
        }

        let hours = Dictionary(grouping: try samples(.standHour, first, days.end)) { calendar.startOfDay(for: $0.start) }
        for day in dayStarts {
            guard let hours = hours[day] else { continue }
            // Two watches can both record an hour.
            let stood = Set(hours.filter { Int($0.value) == HKCategoryValueAppleStandHour.stood.rawValue }.map(\.start))
            batch.standHours.append(DayValue(day: day, value: Double(stood.count)))
            batch.origins[.standHours, default: [:]][day] = Set(hours.map(\.origin)).sorted()
        }

        try addNights(to: &batch, calendar: calendar, first: first, end: end, hrv: hrvSamples, samples: samples)

        batch.workoutSpan = workoutSpan
        batch.workouts = try workouts(workoutSpan.start, workoutSpan.end).map { workout in
            WorkoutSummary(id: workout.uuid, start: workout.start, duration: workout.duration,
                           symbol: WorkoutNames.type(rawType: workout.activityType).symbol, energyKcal: workout.energyKcal,
                           averageHeartRate: workout.averageHeartRate,
                           origin: AppleSample.originName(app: workout.app.name, device: workout.deviceName), activityType: workout.activityType)
        }
        return batch
    }

    /// Sleeps, the night of each day, and the HRV and lowest heart rate of that night.
    private static func addNights(to batch: inout HealthBatch, calendar: Calendar, first: Date, end: Date, hrv: [AppleSample],
                                  samples: (AppleType, Date, Date) throws -> [AppleSample]) throws {
        // Two days before the first, so a sleep that began the evening before is read from its start.
        let sleepStart = calendar.dayStart(byAdding: -2, to: first)
        let sleepSamples = try samples(.sleep, sleepStart, end)
        var origins: [String: String] = [:]
        for sample in sleepSamples { origins[sample.app.id] = sample.origin }
        let byApp = Dictionary(grouping: sleepSamples, by: \.app.id).mapValues { $0.compactMap(sleepPeriod) }
        let sleeps = SleepTimeline.recordings(byApp, calendar: calendar).map { app, recording in
            var recording = recording
            recording.origin = origins[app]
            return recording
        }.filter { $0.wakeDay >= first && $0.wakeDay < batch.days.end }
        guard !sleeps.isEmpty else { return }
        batch.sleepSessions = sleeps
        for (day, recordings) in Dictionary(grouping: sleeps, by: \.wakeDay).sorted(by: { $0.key < $1.key }) {
            guard let night = SleepTimeline.night(recordings) else { continue }
            batch.sleepNights.append(night.night)
            batch.origins[.sleep, default: [:]][day] = night.origin.map { [$0] }
        }

        let heartRate = Dictionary(grouping: try samples(.heartRate, sleepStart, end), by: \.app.id).mapValues(fiveMinuteAverages)
        let values = Dictionary(grouping: hrv, by: \.app.id).mapValues { samples in
            samples.sorted { $0.start < $1.start }.map { TimedValue(date: $0.start, value: $0.value) }
        }
        let (nights, sources) = OvernightVitals.make(hrv: values, heartRate: heartRate,
                                                     allHeartRate: SourceMerge.heartRate(heartRate, calendar: calendar),
                                                     sleep: sleeps.flatMap(\.periods).sorted { $0.start < $1.start }, calendar: calendar)
        batch.overnight = nights
        let names = Dictionary(hrv.map { ($0.app.id, $0.origin) }, uniquingKeysWith: { _, last in last })
        // Heart rate from other apps, on nights without the HRV app's, can't be named after one app.
        for night in nights { if let app = sources[night.wakeDay], let name = names[app] { batch.origins[.overnightHRV, default: [:]][night.wakeDay] = [name] } }
    }

    private static func appNames(_ samples: [AppleSample]) -> [String: String] {
        Dictionary(samples.map { ($0.app.id, $0.app.name) }, uniquingKeysWith: { _, last in last })
    }

    /// Each app's reading per day: the average, or the day's last for body measurements, as a scale shows it.
    static func dailyReadings(_ samples: [AppleSample], of metric: QuantityMetric, calendar: Calendar) -> [String: [DayValue]] {
        Dictionary(grouping: samples, by: \.app.id).mapValues { samples in
            Dictionary(grouping: samples) { sample in
                switch metric {
                // Measured through the night, or over the week before.
                case .wristTemperature: SleepNight.wakeDay(forEnd: sample.end, calendar: calendar)
                case .walkingSteadiness: calendar.startOfDay(for: sample.end)
                default: calendar.startOfDay(for: sample.start)
                }
            }.map { day, samples in
                let value = metric.usesLatestReading
                    ? samples.max { ($0.end, $0.uuid.uuidString) < ($1.end, $1.uuid.uuidString) }!.value
                    // Sorted, as adding in another order can round differently.
                    : samples.map(\.value).sorted().reduce(0, +) / Double(samples.count)
                return DayValue(day: day, value: value * metric.unitScale)
            }
        }
    }

    /// The readings whose other number the same app measured at the same time (#135).
    private static func paired(_ readings: [AppleSample], with partners: [AppleSample]) -> [AppleSample] {
        struct Key: Hashable { let app: String; let start: Date }
        let partners = Set(partners.map { Key(app: $0.app.id, start: $0.start) })
        return readings.filter { partners.contains(Key(app: $0.app.id, start: $0.start)) }
    }

    static func fiveMinuteAverages(_ samples: [AppleSample]) -> [TimedValue] {
        let bucket: TimeInterval = 5 * 60
        return Dictionary(grouping: samples) { ($0.start.timeIntervalSince1970 / bucket).rounded(.down) * bucket }
            .map { TimedValue(date: Date(timeIntervalSince1970: $0.key), value: $0.value.map(\.value).sorted().reduce(0, +) / Double($0.value.count)) }
            .sorted { $0.date < $1.date }
    }

    private static func sleepPeriod(_ sample: AppleSample) -> SleepPeriod? {
        let stage: SleepStage?
        switch HKCategoryValueSleepAnalysis(rawValue: Int(sample.value)) {
        case .asleepCore: stage = .core
        case .asleepDeep: stage = .deep
        case .asleepREM: stage = .rem
        case .awake: stage = .awake
        case .asleepUnspecified: stage = nil
        default: return nil // inBed overlaps the asleep samples
        }
        return SleepPeriod(start: sample.start, end: sample.end, stage: stage)
    }

    /// Keys of the days whose results `spans` can change, up to today. `reach` is `AppleType.reach`.
    static func affectedDays(_ spans: [(start: Date, end: Date)], reach: Int, calendar: Calendar, now: Date) -> Set<String> {
        // By quarter hour, which every time zone's midnight falls on: finding the day of each of a million samples is slow.
        let quarter: TimeInterval = 15 * 60, day = 96
        var quarters = Set<Int>()
        for span in spans {
            let first = Int((span.start.timeIntervalSince1970 / quarter).rounded(.down))
            let last = Int((span.end.timeIntervalSince1970 / quarter).rounded(.down))
            quarters.insert(first)
            // A sample lasts a week at most; a wrong end mustn't mark years.
            var next = first
            while next < min(last, first + 8 * day) {
                next = min(next + day, last)
                quarters.insert(next)
            }
        }
        let today = calendar.startOfDay(for: now)
        var keys = Set<String>()
        var covered = Date.distantPast
        for start in Set(quarters.map { calendar.startOfDay(for: Date(timeIntervalSince1970: Double($0) * quarter)) }).sorted() {
            // Data dated ahead of the clock still counts for its own day.
            let last = max(start, min(calendar.dayStart(byAdding: reach, to: start), today))
            var day = max(start, covered)
            while day <= last {
                keys.insert(DayKey.make(day, calendar: calendar))
                day = calendar.dayStart(byAdding: 1, to: day)
            }
            covered = day
        }
        return keys
    }
}
