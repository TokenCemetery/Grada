import Foundation
import CoreLocation
import HealthKit
import os

/// Reads raw data from Apple Health for a date range. Garmin, Oura and others arrive here
/// through their own Apple Health sync.
final class HealthKitReader: HealthSource {
    let store = HKHealthStore()
    /// Derived heart rate recovery by workout ID; see `heartRateRecovery(after:)`.
    private var recoveryCache: [String: Double] = [:]
    private let calendar = Calendar.autoupdatingCurrent
    private let logger = Logger(subsystem: "Grada", category: "HealthKitReader")

    nonisolated static let sourceID = "appleHealth"
    var id: String { Self.sourceID }
    var name: String { "Apple Health" }

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    var isAvailable: Bool { Self.isAvailable }

    /// Every type the app reads.
    static let readTypes: [HKSampleType] =
        QuantityMetric.allCases.map { HKQuantityType($0.identifier) } + [
            HKQuantityType(.heartRate),
            HKCategoryType(.sleepAnalysis),
            HKCategoryType(.appleStandHour),
            HKObjectType.workoutType(),
            // Workout screens: ride and swim distance for splits, and the GPS route.
            HKQuantityType(.distanceCycling),
            HKQuantityType(.distanceSwimming),
            HKSeriesType.workoutRoute(),
            // Journal suggestions: Meditation, Outdoor time, Alcohol and Caffeine.
            HKCategoryType(.mindfulSession),
            HKQuantityType(.timeInDaylight),
            HKQuantityType(.numberOfAlcoholicBeverages),
            HKQuantityType(.dietaryCaffeine),
            // Workout screens and the Heart Rate Recovery card.
            HKQuantityType(.heartRateRecoveryOneMinute),
            // The Cycle calendar and Journal's cycle day (#137), and ovulation evidence (#138).
            HKCategoryType(.menstrualFlow),
            HKQuantityType(.basalBodyTemperature),
            HKCategoryType(.ovulationTestResult),
            HKCategoryType(.cervicalMucusQuality),
        ] + effortTypes

    /// Workout effort ratings, the user's and Apple's estimate; Apple Health has them from iOS 18 (#134).
    static var effortTypes: [HKSampleType] {
        guard #available(iOS 18.0, *) else { return [] }
        return [HKQuantityType(.workoutEffortScore), HKQuantityType(.estimatedWorkoutEffortScore)]
    }

    func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: [], read: Self.authorizedTypes)
    }

    /// True while any read type hasn't been asked for yet, e.g. after an update adds one. Unknown counts as needing
    /// the sheet, so it's left to the on-screen path.
    func needsAuthorizationSheet() async -> Bool {
        (try? await store.statusForAuthorizationRequest(toShare: [], read: Self.authorizedTypes)) != .unnecessary
    }

    private static var authorizedTypes: Set<HKObjectType> {
        Set(readTypes as [HKObjectType] + [HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex)])
    }

    /// Calls `onChange` whenever Apple Health gets new data for any read type, even while the app is
    /// in the background or not running (iOS relaunches it). `onChange` must call its completion
    /// handler when done, or iOS backs off delivery.
    func observeChanges(_ onChange: @escaping @Sendable (_ completion: @escaping @Sendable () -> Void) -> Void) async throws {
        // Heart rate is sampled every few minutes; its changes come with the daily metrics anyway. Workout
        // screen data (ride and swim distance, routes) is read live and arrives with its workout.
        // Mindful sessions, daylight, drinks and caffeine are read live for the Journal and aren't imported either.
        let unobserved = Set<HKSampleType>([HKQuantityType(.heartRate), HKQuantityType(.distanceCycling),
                                             HKQuantityType(.distanceSwimming), HKSeriesType.workoutRoute(),
                                             HKCategoryType(.mindfulSession), HKQuantityType(.timeInDaylight),
                                             HKQuantityType(.numberOfAlcoholicBeverages), HKQuantityType(.dietaryCaffeine),
                                             HKQuantityType(.heartRateRecoveryOneMinute),
                                             // iPhone writes walking metrics in many small batches through the day.
                                             HKQuantityType(.walkingSpeed), HKQuantityType(.walkingStepLength),
                                             HKQuantityType(.walkingAsymmetryPercentage),
                                             // Cycle data is read live, never imported.
                                             HKCategoryType(.menstrualFlow), HKQuantityType(.basalBodyTemperature),
                                             HKCategoryType(.ovulationTestResult), HKCategoryType(.cervicalMucusQuality)]
                                            + Self.effortTypes)
        for type in Self.readTypes where !unobserved.contains(type) {
            store.execute(HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                guard error == nil else { completion(); return }
                // HealthKit's completion handler may be called from any thread, but isn't annotated Sendable.
                nonisolated(unsafe) let completion = completion
                onChange { completion() }
            })
            // One type failing mustn't leave the rest without background delivery (#120).
            do {
                try await store.enableBackgroundDelivery(for: type, frequency: .immediate)
            } catch {
                logger.error("Background delivery for \(type.identifier) unavailable: \(error.localizedDescription)")
            }
        }
    }

    /// Date of the oldest data the app can import.
    func earliestSampleDate() async throws -> Date? {
        let dates = [
            try await earliest(.quantitySample(type: HKQuantityType(.stepCount))),
            try await earliest(.quantitySample(type: HKQuantityType(.heartRate))),
            try await earliest(.categorySample(type: HKCategoryType(.sleepAnalysis))),
            try await earliest(.workout()),
            // Height is often entered once, years before anything else was recorded.
            try await earliest(.quantitySample(type: HKQuantityType(.height))),
            try await earliest(.quantitySample(type: HKQuantityType(.bodyMass))),
            try await earliest(.quantitySample(type: HKQuantityType(.bloodPressureSystolic))),
        ]
        return dates.compactMap { $0 }.min()
    }

    func batch(for days: DateInterval) async throws -> HealthBatch {
        var batch = HealthBatch(days: days)
        for metric in QuantityMetric.allCases {
            (batch.daily[metric], batch.origins[DataKind(metric)]) = try await daily(metric, in: days)
        }
        (batch.standHours, batch.origins[.standHours]) = try await standHours(in: days)
        (batch.sleepNights, batch.origins[.sleep]) = try await sleepNights(in: days)
        (batch.overnight, batch.origins[.overnightHRV]) = try await overnightVitals(in: days)
        batch.workouts = try await workouts(in: days)
        return batch
    }

    /// Each month's sum of a total, such as steps, or average of a reading, such as weight, across all apps. Sleep and
    /// workouts aren't counted: they take a read of every sample, and their devices usually write these metrics too.
    func monthlyTotals(before end: Date) async throws -> [Date: [String: Double]] {
        guard let earliest = try await earliestSampleDate() else { return [:] }
        let start = calendar.dateInterval(of: .month, for: earliest)!.start
        guard start < end else { return [:] }
        var totals: [Date: [String: Double]] = [:]
        for metric in QuantityMetric.allCases {
            let descriptor = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(
                    type: HKQuantityType(metric.identifier),
                    predicate: HKQuery.predicateForSamples(withStart: start, end: end)
                ),
                options: metric.isCumulative ? .cumulativeSum : .discreteAverage,
                anchorDate: start,
                intervalComponents: DateComponents(month: 1)
            )
            let collection = try await descriptor.result(for: store)
            collection.enumerateStatistics(from: start, to: end) { statistics, _ in
                if let total = metric.isCumulative ? statistics.sumQuantity() : statistics.averageQuantity() {
                    totals[statistics.startDate, default: [:]]["\(metric)"] = metric.convert(total)
                }
            }
        }
        return totals
    }

    /// The name Apple Health shows for a source, plus the device when it says more, e.g.
    /// "Garmin Connect · Forerunner 265". Apple's own sources are already named after the device.
    nonisolated static func originName(_ source: HKSource, device: HKDevice?) -> String {
        guard let device = device?.name, !device.isEmpty, !source.name.localizedCaseInsensitiveContains(device) else {
            return source.name
        }
        return "\(source.name) · \(device)"
    }

    /// One value per day in `days` (start of day ..< start of day), oldest first, and the apps it came
    /// from. Totals are merged by Apple Health, which drops overlaps between apps by the source priority
    /// set in the Health app. Readings such as HRV come from one app per metric; see `SourceMerge.rankByCoverage`.
    func daily(_ metric: QuantityMetric, in days: DateInterval) async throws -> ([DayValue], [Date: [String]]) {
        guard metric.isCumulative else { return try await readings(metric, in: days) }
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(
                type: HKQuantityType(metric.identifier),
                predicate: HKQuery.predicateForSamples(withStart: days.start, end: days.end)
            ),
            options: [.cumulativeSum, .separateBySource],
            anchorDate: days.start,
            intervalComponents: DateComponents(day: 1)
        )
        let collection = try await descriptor.result(for: store)
        var values: [DayValue] = []
        var origins: [Date: [String]] = [:]
        collection.enumerateStatistics(from: days.start, to: days.end) { statistics, _ in
            values.append(DayValue(day: statistics.startDate, value: statistics.sumQuantity().map(metric.convert)))
            let names = (statistics.sources ?? []).filter { (statistics.sumQuantity(for: $0).map(metric.convert) ?? 0) > 0 }
                .map { Self.originName($0, device: nil) }
            if !names.isEmpty { origins[statistics.startDate] = names.sorted() }
        }
        return (values, origins)
    }

    /// Daily averages of a reading (the day's last one for body measurements), from the app with the most days of it
    /// lately; other apps fill only the days it missed. Averaging apps together would blend devices that measure differently.
    private func readings(_ metric: QuantityMetric, in days: DateInterval) async throws -> ([DayValue], [Date: [String]]) {
        let start = min(days.start, calendar.date(byAdding: .day, value: -SourceMerge.coverageDays, to: days.end)!)
        var (bySource, names) = try await readingsBySource(metric, from: start, to: days.end)
        if let partner = metric.bloodPressurePartner {
            // A day's systolic and diastolic come from the same app: keep each app's days that have both, so both
            // numbers rank the apps alike and a shown pair was measured together (#135).
            let partnerDays = try await readingsBySource(partner, from: start, to: days.end).bySource.mapValues { Set($0.map(\.day)) }
            for (app, values) in bySource {
                let paired = values.filter { partnerDays[app]?.contains($0.day) == true }
                bySource[app] = paired.isEmpty ? nil : paired
            }
        }
        let order = SourceMerge.rankByCoverage(bySource, endingBefore: days.end, calendar: calendar)
        let dayStarts = dayStarts(in: days)
        let daysBySource = bySource.mapValues { Set($0.map(\.day)) }
        let origins = dayStarts.reduce(into: [Date: [String]]()) { origins, day in
            if let id = order.first(where: { daysBySource[$0]!.contains(day) }) { origins[day] = [names[id]!] }
        }
        return (SourceMerge.firstAvailable(bySource, order: order, days: dayStarts), origins)
    }

    /// Each app's daily reading of `metric` from `start` to `end`, and the apps' names.
    private func readingsBySource(_ metric: QuantityMetric, from start: Date, to end: Date)
        async throws -> (bySource: [String: [DayValue]], names: [String: String]) {
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(
                type: HKQuantityType(metric.identifier),
                predicate: HKQuery.predicateForSamples(withStart: start, end: end)
            ),
            options: [metric.usesLatestReading ? .mostRecent : .discreteAverage, .separateBySource],
            anchorDate: start,
            intervalComponents: DateComponents(day: 1)
        )
        let collection = try await descriptor.result(for: store)
        var bySource: [String: [DayValue]] = [:]
        var names: [String: String] = [:]
        collection.enumerateStatistics(from: start, to: end) { statistics, _ in
            for source in statistics.sources ?? [] {
                let reading = metric.usesLatestReading ? statistics.mostRecentQuantity(for: source) : statistics.averageQuantity(for: source)
                if let reading {
                    bySource[source.bundleIdentifier, default: []].append(DayValue(day: statistics.startDate, value: metric.convert(reading)))
                    names[source.bundleIdentifier] = Self.originName(source, device: nil)
                }
            }
        }
        return (bySource, names)
    }

    /// Hourly totals of a cumulative metric in `interval`, oldest first; hours without data are left out.
    func hourly(_ metric: QuantityMetric, in interval: DateInterval) async throws -> [TimedValue] {
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(
                type: HKQuantityType(metric.identifier),
                predicate: HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
            ),
            options: .cumulativeSum,
            anchorDate: interval.start,
            intervalComponents: DateComponents(hour: 1)
        )
        let collection = try await descriptor.result(for: store)
        var values: [TimedValue] = []
        collection.enumerateStatistics(from: interval.start, to: interval.end) { statistics, _ in
            if let sum = statistics.sumQuantity() {
                values.append(TimedValue(date: statistics.startDate, value: metric.convert(sum)))
            }
        }
        return values
    }

    /// Hours with at least a minute of standing, per day, and the devices that recorded them. All nil
    /// when no stand data exists at all.
    func standHours(in days: DateInterval) async throws -> ([DayValue], [Date: [String]]) {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(
                type: HKCategoryType(.appleStandHour),
                predicate: HKQuery.predicateForSamples(withStart: days.start, end: days.end)
            )],
            sortDescriptors: []
        )
        let samples = try await descriptor.result(for: store)
        let dayStarts = self.dayStarts(in: days)
        guard !samples.isEmpty else { return (dayStarts.map { DayValue(day: $0, value: nil) }, [:]) }
        let byDay = Dictionary(grouping: samples) { calendar.startOfDay(for: $0.startDate) }
        let counts = byDay.mapValues { samples in
            Double(samples.filter { $0.value == HKCategoryValueAppleStandHour.stood.rawValue }.count)
        }
        let origins = byDay.mapValues { samples in
            Set(samples.map { Self.originName($0.sourceRevision.source, device: $0.device) }).sorted()
        }
        return (dayStarts.map { DayValue(day: $0, value: counts[$0] ?? 0) }, origins)
    }

    /// Nights whose wake-up day falls in `days`, oldest first, and the app each came from. Sleep counts
    /// toward the day you wake up.
    func sleepNights(in days: DateInterval) async throws -> ([SleepNight], [Date: [String]]) {
        // Start the afternoon before the first day so that night is complete.
        let start = calendar.date(byAdding: .hour, value: -12, to: days.start)!
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(
                type: HKCategoryType(.sleepAnalysis),
                predicate: HKQuery.predicateForSamples(withStart: start, end: days.end)
            )],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let samples = try await descriptor.result(for: store)
        let byDay = Dictionary(grouping: samples) { SleepNight.wakeDay(forEnd: $0.endDate, calendar: calendar) }
        var nights: [SleepNight] = []
        var origins: [Date: [String]] = [:]
        for day in byDay.keys.filter({ $0 >= days.start && $0 < days.end }).sorted() {
            let best = SleepNight.mainSleep(Self.bestSource(byDay[day]!), start: \.startDate, end: \.endDate)
            guard let first = best.first else { continue }
            nights.append(Self.night(wakeDay: day, sourceSamples: best))
            origins[day] = [Self.originName(first.sourceRevision.source, device: first.device)]
        }
        return (nights, origins)
    }

    /// Average heart rate per 5 minutes, oldest first; intervals without data are left out.
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        try await heartRate(in: interval, from: nil)
    }

    /// `from` limits the readings to one app; nil uses every app.
    private func heartRate(in interval: DateInterval, from source: HKSource?) async throws -> [TimedValue] {
        var predicate = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
        if let source {
            predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, HKQuery.predicateForObjects(from: source)])
        }
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: predicate),
            options: .discreteAverage,
            anchorDate: interval.start,
            intervalComponents: DateComponents(minute: 5)
        )
        let collection = try await descriptor.result(for: store)
        var values: [TimedValue] = []
        collection.enumerateStatistics(from: interval.start, to: interval.end) { statistics, _ in
            if let average = statistics.averageQuantity() {
                values.append(TimedValue(date: statistics.startDate, value: average.doubleValue(for: Self.bpm)))
            }
        }
        return values
    }

    /// HRV and lowest heart rate while asleep, for each wake-up day in `days`, and the app they came from.
    /// Both come from the app with the most days of HRV lately, as `readings` picks, so each night's values
    /// come from one device.
    func overnightVitals(in days: DateInterval) async throws -> ([OvernightVitals], [Date: [String]]) {
        // Start the afternoon before the first day so that night is complete.
        let window = DateInterval(start: calendar.date(byAdding: .hour, value: -12, to: days.start)!, end: days.end)
        let sleep = try await sleepPeriods(in: window)
        guard !sleep.isEmpty else { return ([], [:]) }
        let coverageStart = min(window.start, calendar.date(byAdding: .day, value: -SourceMerge.coverageDays, to: days.end)!)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(
                type: HKQuantityType(.heartRateVariabilitySDNN),
                predicate: HKQuery.predicateForSamples(withStart: coverageStart, end: window.end)
            )],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let samples = try await descriptor.result(for: store)
        let daysBySource = Dictionary(grouping: samples) { $0.sourceRevision.source.bundleIdentifier }.mapValues { samples in
            Set(samples.map { calendar.startOfDay(for: $0.startDate) }).map { DayValue(day: $0, value: 1) }
        }
        let mainID = SourceMerge.rankByCoverage(daysBySource, endingBefore: days.end, calendar: calendar).first
        let main = samples.first { $0.sourceRevision.source.bundleIdentifier == mainID }?.sourceRevision.source
        let hrv = samples.filter { $0.sourceRevision.source == main && $0.startDate >= window.start }.map {
            TimedValue(date: $0.startDate, value: $0.quantity.doubleValue(for: .secondUnit(with: .milli)))
        }
        var heartRate = try await self.heartRate(in: window, from: main)
        // Without HRV from any app, heart rate from every app is used, so no one app can be named.
        let mainName = main.map { main in
            Self.originName(main, device: samples.first { $0.sourceRevision.source == main }?.device)
        }
        if heartRate.isEmpty { heartRate = try await self.heartRate(in: window) }
        let nights = OvernightVitals.make(hrv: hrv, heartRate: heartRate, sleep: sleep, calendar: calendar)
            .filter { $0.wakeDay >= days.start && $0.wakeDay < days.end }
        var origins: [Date: [String]] = [:]
        if let mainName {
            for night in nights where night.hrv != nil || night.heartRate != nil { origins[night.wakeDay] = [mainName] }
        }
        return (nights, origins)
    }

    func time(in activity: TimedActivity, during interval: DateInterval) async throws -> TimeInterval? {
        let predicate = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
        switch activity {
        case .mindfulness:
            let sessions = try await HKSampleQueryDescriptor(
                predicates: [.categorySample(type: HKCategoryType(.mindfulSession), predicate: predicate)], sortDescriptors: []
            ).result(for: store)
            guard !sessions.isEmpty else { return nil }
            // Clipped to the interval; overlapping sessions from two apps would count twice, which is rare enough.
            return sessions.reduce(0) { $0 + min($1.endDate, interval.end).timeIntervalSince(max($1.startDate, interval.start)) }
        case .daylight:
            let statistics = try await HKStatisticsQueryDescriptor(
                predicate: .quantitySample(type: HKQuantityType(.timeInDaylight), predicate: predicate), options: .cumulativeSum
            ).result(for: store)
            return statistics?.sumQuantity().map { $0.doubleValue(for: .minute()) * 60 }
        }
    }

    func intake(_ intake: Intake, during interval: DateInterval) async throws -> Double? {
        let (type, unit): (HKQuantityType, HKUnit) = switch intake {
        case .alcoholicDrinks: (HKQuantityType(.numberOfAlcoholicBeverages), .count())
        case .caffeine: (HKQuantityType(.dietaryCaffeine), .gramUnit(with: .milli))
        }
        let statistics = try await HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)),
            options: .cumulativeSum
        ).result(for: store)
        return statistics?.sumQuantity()?.doubleValue(for: unit)
    }

    /// Each day's heaviest logged flow in `interval`, and whether an app marked it as a cycle's start.
    func menstrualFlow(during interval: DateInterval) async throws -> [FlowDay]? {
        let samples = try await HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.menstrualFlow),
                                         predicate: HKQuery.predicateForSamples(withStart: interval.start, end: interval.end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store)
        guard !samples.isEmpty else { return nil }
        let byDay = Dictionary(grouping: samples) { calendar.startOfDay(for: $0.startDate) }
        return byDay.keys.sorted().compactMap { day in
            FlowDay.merge(day: day, samples: byDay[day]!.map { sample in
                (sample.value, sample.metadata?[HKMetadataKeyMenstrualCycleStart] as? Bool == true,
                 Self.originName(sample.sourceRevision.source, device: sample.device))
            })
        }
    }

    /// Each day's first basal body temperature, and every ovulation test and cervical mucus entry, in `interval`.
    func cycleSigns(during interval: DateInterval) async throws -> [CycleSign]? {
        let range = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
        let temperatures = try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.basalBodyTemperature), predicate: range)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store)
        let logged = try await HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.ovulationTestResult), predicate: range),
                         .categorySample(type: HKCategoryType(.cervicalMucusQuality), predicate: range)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store)
        var signs: [CycleSign] = []
        var temperatureDays = Set<Date>()
        for sample in temperatures {
            let day = calendar.startOfDay(for: sample.startDate)
            guard temperatureDays.insert(day).inserted else { continue }
            signs.append(CycleSign(day: day, kind: .basalTemperature(sample.quantity.doubleValue(for: .degreeCelsius())),
                                   origin: Self.originName(sample.sourceRevision.source, device: sample.device)))
        }
        for sample in logged {
            let kind: CycleSign.Kind? = sample.categoryType == HKCategoryType(.ovulationTestResult)
                ? CycleSign.OvulationTest(rawValue: sample.value).map { .ovulationTest($0) }
                : CycleSign.CervicalMucus(rawValue: sample.value).map { .cervicalMucus($0) }
            guard let kind else { continue }
            signs.append(CycleSign(day: calendar.startOfDay(for: sample.startDate), kind: kind,
                                   origin: Self.originName(sample.sourceRevision.source, device: sample.device)))
        }
        return signs.isEmpty ? nil : signs.sorted { $0.day < $1.day }
    }

    /// Sleep stages overlapping `interval`, oldest first, from the best source of each night.
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(
                type: HKCategoryType(.sleepAnalysis),
                predicate: HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
            )],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let samples = try await descriptor.result(for: store)
        let byDay = Dictionary(grouping: samples) { SleepNight.wakeDay(forEnd: $0.endDate, calendar: calendar) }
        return byDay.values.flatMap { Self.bestSource($0) }.compactMap { sample in
            let stage: SleepStage?
            switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
            case .asleepCore: stage = .core
            case .asleepDeep: stage = .deep
            case .asleepREM: stage = .rem
            case .awake: stage = .awake
            case .asleepUnspecified: stage = nil
            default: return nil // inBed overlaps the asleep samples
            }
            return SleepPeriod(start: sample.startDate, end: sample.endDate, stage: stage)
        }
        .sorted { $0.start < $1.start }
    }

    /// Nil when no birth date is set or reading it isn't allowed. HealthKit reports both as an error
    /// without details (for privacy it doesn't say which), so the error itself carries no information.
    func age() -> Int? {
        guard let components = try? store.dateOfBirthComponents(), components.year != nil,
              let birth = calendar.date(from: components)
        else { return nil }
        return calendar.dateComponents([.year], from: birth, to: .now).year
    }

    /// Nil when not set, set to "Other", or reading it isn't allowed; like the birth date, HealthKit
    /// doesn't say which.
    func biologicalSex() -> BiologicalSex? {
        switch try? store.biologicalSex().biologicalSex {
        case .female: .female
        case .male: .male
        default: nil
        }
    }

    func highestHeartRate(days: Int) async throws -> Double? {
        try await highestHeartRate(in: DateInterval(start: calendar.date(byAdding: .day, value: -days, to: .now)!, end: .now))
    }

    /// The highest heart rate reached on at least `highestHeartRateDays` days in `interval`, so a single artefact
    /// reading doesn't set the maximum (#241).
    func highestHeartRate(in interval: DateInterval) async throws -> Double? {
        let anchor = calendar.startOfDay(for: interval.start)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(
                type: HKQuantityType(.heartRate),
                predicate: HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
            ),
            options: .discreteMax,
            anchorDate: anchor,
            intervalComponents: DateComponents(day: 1)
        )
        let collection = try await descriptor.result(for: store)
        var dailyMaxima: [Double] = []
        collection.enumerateStatistics(from: anchor, to: interval.end) { statistics, _ in
            if let highest = statistics.maximumQuantity() { dailyMaxima.append(highest.doubleValue(for: Self.bpm)) }
        }
        return Self.highestReachedOnSeveralDays(dailyMaxima)
    }

    /// Days a heart rate must be reached on to count as the highest recorded. Grada's choice: one day's peak
    /// can be an artefact, such as the watch locking onto running cadence, while a real maximum recurs (#241).
    nonisolated static let highestHeartRateDays = 3

    /// The `highestHeartRateDays`-th highest of `dailyMaxima`, each day's highest heart rate; with fewer days,
    /// the highest, so a short history still has a value. Nil without any.
    nonisolated static func highestReachedOnSeveralDays(_ dailyMaxima: [Double]) -> Double? {
        let sorted = dailyMaxima.sorted(by: >)
        return sorted.count >= highestHeartRateDays ? sorted[highestHeartRateDays - 1] : sorted.first
    }

    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    /// Workouts that started in `days`, newest first. A workout several apps wrote is kept once.
    func workouts(in days: DateInterval) async throws -> [WorkoutSummary] {
        let descriptor = HKSampleQueryDescriptor(
            // Strict start, as the store matches saved workouts by start: one crossing the window's start would
            // otherwise be saved again on every import.
            predicates: [.workout(HKQuery.predicateForSamples(withStart: days.start, end: days.end, options: .strictStartDate))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]
        )
        let workouts = try await descriptor.result(for: store).map { workout in
            let info = WorkoutNames.info(for: workout.workoutActivityType)
            return WorkoutSummary(
                id: workout.uuid.uuidString,
                start: workout.startDate,
                duration: workout.duration,
                name: info.name,
                symbol: info.symbol,
                energyKcal: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
                    .sumQuantity()?.doubleValue(for: .kilocalorie()),
                averageHeartRate: workout.statistics(for: HKQuantityType(.heartRate))?
                    .averageQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())),
                origin: Self.originName(workout.sourceRevision.source, device: workout.device),
                activityType: Int(workout.workoutActivityType.rawValue)
            )
        }
        return SourceMerge.uniqueWorkouts(workouts)
    }

    func workoutDetail(_ summary: WorkoutSummary) async throws -> WorkoutDetail {
        guard let uuid = UUID(uuidString: summary.id),
              let workout = try await HKSampleQueryDescriptor(
                  predicates: [.workout(HKQuery.predicateForObject(with: uuid))], sortDescriptors: []
              ).result(for: store).first
        else { return WorkoutDetail() }

        let during = HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate)
        let heartRate = try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: during)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store).map { TimedValue(date: $0.startDate, value: $0.quantity.doubleValue(for: Self.bpm)) }

        let distanceTypes: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling, .distanceSwimming]
        let distanceType = distanceTypes.map { HKQuantityType($0) }.first { workout.statistics(for: $0)?.sumQuantity() != nil }
        let distance = distanceType.flatMap { workout.statistics(for: $0)?.sumQuantity()?.doubleValue(for: .meter()) }
        var track: [TimedValue] = []
        if let distanceType, let distance {
            track = try await distanceTrack(distanceType, workout: workout, during: during, total: distance)
        }

        var route: [RoutePoint] = []
        let routes = try await HKSampleQueryDescriptor(
            predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store)
        for workoutRoute in routes {
            for try await location in HKWorkoutRouteQueryDescriptor(workoutRoute).results(for: store) {
                route.append(RoutePoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude))
            }
        }

        return WorkoutDetail(
            heartRate: heartRate,
            maxHeartRate: workout.statistics(for: HKQuantityType(.heartRate))?.maximumQuantity()?.doubleValue(for: Self.bpm)
                ?? heartRate.map(\.value).max(),
            distance: distance,
            distanceTrack: track,
            elevationGain: (workout.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter()),
            route: route,
            heartRateRecovery: try await heartRateRecovery(after: [summary])[summary.id],
            effort: try await effort(of: [summary])[summary.id]
        )
    }

    /// Each workout's effort: the user's latest rating, or else Apple's latest estimate. Nothing before iOS 18.
    /// Only the workouts kept after merging duplicates are asked for, so a rating on a duplicate that lost the merge
    /// (say the Apple Watch copy of a workout Strava also wrote) isn't found.
    func effort(of workouts: [WorkoutSummary]) async throws -> [String: WorkoutEffort] {
        guard #available(iOS 18.0, *),
              let first = workouts.map(\.start).min(), let last = workouts.map({ $0.start.addingTimeInterval($0.duration) }).max()
        else { return [:] }
        let ids = Set(workouts.map(\.id))
        // Workouts that ended a day later than their start plus duration (paused ones) still overlap this range.
        let range = HKQuery.predicateForSamples(withStart: first, end: last.addingTimeInterval(24 * 3600))
        let relationships = try await HKWorkoutEffortRelationshipQueryDescriptor(predicate: range, anchor: nil, option: .default)
            .result(for: store).relationships
        var byWorkout: [String: [HKQuantitySample]] = [:]
        for relationship in relationships where relationship.activity == nil && ids.contains(relationship.workout.uuid.uuidString) {
            byWorkout[relationship.workout.uuid.uuidString, default: []] += (relationship.samples ?? []).compactMap { $0 as? HKQuantitySample }
        }
        var efforts: [String: WorkoutEffort] = [:]
        for (id, unsorted) in byWorkout {
            let samples = unsorted.sorted { $0.endDate < $1.endDate }
            let rated = samples.last { $0.quantityType == HKQuantityType(.workoutEffortScore) }
            let estimated = samples.last { $0.quantityType == HKQuantityType(.estimatedWorkoutEffortScore) }
            guard let sample = rated ?? estimated else { continue }
            efforts[id] = WorkoutEffort(score: sample.quantity.doubleValue(for: .appleEffortScore()), isEstimate: rated == nil)
        }
        return efforts
    }

    /// Apple's own one-minute recovery first; otherwise derived from the heart rate readings around each workout's end,
    /// unless another workout starts in that minute. Derived values are cached by workout: once found they don't change.
    func heartRateRecovery(after workouts: [WorkoutSummary]) async throws -> [String: Double] {
        guard let first = workouts.map(\.start).min(), let lastStart = workouts.map(\.start).max() else { return [:] }
        // Every workout in Apple Health around them, from any app: their real ends (a paused workout's duration
        // leaves the pause out, so start + duration falls inside it) and the starts of workouts that follow.
        let recorded = try await HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: first, end: lastStart.addingTimeInterval(24 * 3600)))],
            sortDescriptors: []
        ).result(for: store)
        let ends = Dictionary(recorded.map { ($0.uuid.uuidString, $0.endDate) }) { first, _ in first }
        let targets = workouts.map { (id: $0.id, end: ends[$0.id] ?? $0.start.addingTimeInterval($0.duration)) }
        let lastEnd = targets.map(\.end).max()!
        let samples = try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRateRecoveryOneMinute),
                                         predicate: HKQuery.predicateForSamples(withStart: first, end: lastEnd.addingTimeInterval(HeartRateRecovery.sampleWindow)))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store).map { TimedValue(date: $0.startDate, value: $0.quantity.doubleValue(for: Self.bpm)) }
        var values = HeartRateRecovery.match(samples, to: targets)
        let starts = recorded.map(\.startDate)
        let missing = targets.filter { values[$0.id] == nil && !HeartRateRecovery.isFollowed(end: $0.end, byStarts: starts) }
        for target in missing { values[target.id] = recoveryCache[target.id] }
        let store = store
        // One small query per workout, run together; a workout whose read fails just has no value.
        let derived = await withTaskGroup(of: (String, Double?).self) { group in
            for target in missing where values[target.id] == nil {
                group.addTask { (target.id, try? await Self.derivedRecovery(end: target.end, store: store)) }
            }
            var found: [String: Double] = [:]
            for await (id, value) in group { found[id] = value }
            return found
        }
        recoveryCache.merge(derived) { _, new in new }
        values.merge(derived) { _, new in new }
        return values
    }

    private nonisolated static func derivedRecovery(end: Date, store: HKHealthStore) async throws -> Double? {
        let around = HKQuery.predicateForSamples(withStart: end.addingTimeInterval(-60),
                                                 end: end.addingTimeInterval(HeartRateRecovery.readingWindow))
        let readings = try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: around)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store).map { TimedValue(date: $0.startDate, value: $0.quantity.doubleValue(for: .count().unitDivided(by: .minute()))) }
        return HeartRateRecovery.derived(readings, end: end)
    }

    /// Distance so far through the workout. Prefers the samples recorded with the workout; when a phone
    /// and a watch both counted, the track is scaled to the workout's own total so splits aren't doubled.
    private func distanceTrack(_ type: HKQuantityType, workout: HKWorkout, during: NSPredicate,
                               total: Double) async throws -> [TimedValue] {
        func samples(_ predicate: NSPredicate) async throws -> [HKQuantitySample] {
            try await HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: type, predicate: predicate)],
                sortDescriptors: [SortDescriptor(\.startDate)]
            ).result(for: store)
        }
        var found = try await samples(HKQuery.predicateForObjects(from: workout))
        if found.isEmpty { found = try await samples(during) }
        var sum = 0.0
        let track = found.map { sample in
            sum += sample.quantity.doubleValue(for: .meter())
            return TimedValue(date: sample.endDate, value: sum)
        }
        guard sum > 0 else { return [] }
        return track.map { TimedValue(date: $0.date, value: $0.value * total / sum) }
    }

    private func earliest<Sample: HKSample>(_ predicate: HKSamplePredicate<Sample>) async throws -> Date? {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [predicate],
            sortDescriptors: [SortDescriptor(\.startDate)],
            limit: 1
        )
        return try await descriptor.result(for: store).first?.startDate
    }

    private func dayStarts(in days: DateInterval) -> [Date] {
        var result: [Date] = []
        var day = days.start
        while day < days.end {
            result.append(day)
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return result
    }

    /// Several apps and watches can record the same night. Using one source avoids double counting:
    /// one night's samples from the source with sleep stages, then the one with the most sleep.
    private static func bestSource(_ samples: [HKCategorySample]) -> [HKCategorySample] {
        let bySource = Dictionary(grouping: samples) { $0.sourceRevision.source.bundleIdentifier }.values
        let best = bySource.map { ($0, night(wakeDay: .distantPast, sourceSamples: $0)) }.max { lhs, rhs in
            let lhsHasStages = !lhs.1.stages.isEmpty, rhsHasStages = !rhs.1.stages.isEmpty
            return lhsHasStages == rhsHasStages ? lhs.1.asleep < rhs.1.asleep : rhsHasStages
        }
        return best?.0 ?? []
    }

    private static func night(wakeDay: Date, sourceSamples: [HKCategorySample]) -> SleepNight {
        var night = SleepNight(wakeDay: wakeDay, stages: [:], unspecified: 0)
        for sample in sourceSamples {
            let duration = sample.endDate.timeIntervalSince(sample.startDate)
            switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
            case .asleepCore: night.stages[.core, default: 0] += duration
            case .asleepDeep: night.stages[.deep, default: 0] += duration
            case .asleepREM: night.stages[.rem, default: 0] += duration
            case .awake: night.stages[.awake, default: 0] += duration
            case .asleepUnspecified: night.unspecified += duration
            default: break // inBed overlaps the asleep samples
            }
        }
        return night
    }
}

extension QuantityMetric {
    var identifier: HKQuantityTypeIdentifier {
        switch self {
        case .restingHeartRate: .restingHeartRate
        case .hrv: .heartRateVariabilitySDNN
        case .oxygenSaturation: .oxygenSaturation
        case .respiratoryRate: .respiratoryRate
        case .wristTemperature: .appleSleepingWristTemperature
        case .steps: .stepCount
        case .activeEnergy: .activeEnergyBurned
        case .exerciseMinutes: .appleExerciseTime
        case .distance: .distanceWalkingRunning
        case .floors: .flightsClimbed
        case .vo2Max: .vo2Max
        case .bodyMass: .bodyMass
        case .bodyFat: .bodyFatPercentage
        case .leanBodyMass: .leanBodyMass
        case .height: .height
        case .bloodPressureSystolic: .bloodPressureSystolic
        case .bloodPressureDiastolic: .bloodPressureDiastolic
        case .walkingSpeed: .walkingSpeed
        case .walkingStepLength: .walkingStepLength
        case .walkingAsymmetry: .walkingAsymmetryPercentage
        case .walkingSteadiness: .appleWalkingSteadiness
        }
    }

    func convert(_ quantity: HKQuantity) -> Double {
        switch self {
        case .restingHeartRate, .respiratoryRate: quantity.doubleValue(for: .count().unitDivided(by: .minute()))
        case .hrv: quantity.doubleValue(for: .secondUnit(with: .milli))
        case .oxygenSaturation: quantity.doubleValue(for: .percent()) * 100
        case .wristTemperature: quantity.doubleValue(for: .degreeCelsius())
        case .steps, .floors: quantity.doubleValue(for: .count())
        case .activeEnergy: quantity.doubleValue(for: .kilocalorie())
        case .exerciseMinutes: quantity.doubleValue(for: .minute())
        case .distance: quantity.doubleValue(for: .meterUnit(with: .kilo))
        case .vo2Max: quantity.doubleValue(for: HKUnit(from: "ml/kg*min"))
        case .bodyMass, .leanBodyMass: quantity.doubleValue(for: .gramUnit(with: .kilo))
        case .bodyFat: quantity.doubleValue(for: .percent()) * 100
        case .height: quantity.doubleValue(for: .meterUnit(with: .centi))
        case .bloodPressureSystolic, .bloodPressureDiastolic: quantity.doubleValue(for: .millimeterOfMercury())
        case .walkingSpeed: quantity.doubleValue(for: .meter().unitDivided(by: .second()))
        case .walkingStepLength: quantity.doubleValue(for: .meterUnit(with: .centi))
        case .walkingAsymmetry, .walkingSteadiness: quantity.doubleValue(for: .percent()) * 100
        }
    }
}

nonisolated enum WorkoutNames {
    /// A stored workout's name in the current language and its symbol, from its `HKWorkoutActivityType` raw value.
    /// Stored names stay in the language they were imported in, so they aren't shown when the type is known (#196).
    static func info(rawType: Int) -> (name: String, symbol: String) {
        info(for: UInt(exactly: rawType).flatMap(HKWorkoutActivityType.init) ?? .other)
    }

    /// A type for each symbol `info` gives.
    private static let named: [HKWorkoutActivityType] = [.running, .walking, .hiking, .cycling, .swimming,
                                                         .traditionalStrengthTraining, .highIntensityIntervalTraining,
                                                         .yoga, .rowing, .elliptical, .downhillSkiing, .other]

    /// The type for a symbol saved before workouts stored their type; nil for a symbol `info` doesn't give.
    /// Only for those older workouts: symbols are a display choice and may change.
    static func rawType(symbol: String) -> Int? {
        named.first { info(for: $0).symbol == symbol }.map { Int($0.rawValue) }
    }

    static func info(for type: HKWorkoutActivityType) -> (name: String, symbol: String) {
        switch type {
        case .running: (String(localized: "Run", comment: "Workout type name"), "figure.run")
        case .walking: (String(localized: "Walk", comment: "Workout type name"), "figure.walk")
        case .hiking: (String(localized: "Hike", comment: "Workout type name"), "figure.hiking")
        case .cycling: (String(localized: "Ride", comment: "Workout type name"), "figure.outdoor.cycle")
        case .swimming: (String(localized: "Swim", comment: "Workout type name"), "figure.pool.swim")
        case .traditionalStrengthTraining, .functionalStrengthTraining: (String(localized: "Strength", comment: "Workout type name"), "figure.strengthtraining.traditional")
        case .highIntensityIntervalTraining: (String(localized: "HIIT", comment: "Workout type name"), "figure.highintensity.intervaltraining")
        case .yoga: (String(localized: "Yoga", comment: "Workout type name"), "figure.yoga")
        case .rowing: (String(localized: "Row", comment: "Workout type name"), "figure.rower")
        case .elliptical: (String(localized: "Elliptical", comment: "Workout type name"), "figure.elliptical")
        case .crossCountrySkiing, .downhillSkiing: (String(localized: "Ski", comment: "Workout type name"), "figure.skiing.downhill")
        default: (String(localized: "Workout", comment: "Workout type name"), "figure.mixed.cardio")
        }
    }
}
