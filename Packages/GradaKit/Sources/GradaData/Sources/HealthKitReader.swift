import Foundation
import CoreLocation
import GradaDomain
import HealthKit
import os
import SwiftData

/// Reads Apple Health: original samples and workouts into `AppleHealthStore`, which results are made from (#339), and what
/// screens read live. Garmin, Oura and others arrive here through their own Apple Health sync.
public final class HealthKitReader: HealthSource {
    let store = HKHealthStore()
    /// Derived heart rate recovery by workout ID; see `heartRateRecovery(after:)`.
    private var recoveryCache: [String: Double] = [:]
    private let calendar = Calendar.autoupdatingCurrent
    private let logger = Logger(subsystem: "Grada", category: "HealthKitReader")
    private let samples: AppleHealthStore
    private let progressStore: ProgressStore<AppleImportState>
    /// Reading what changed, shared by imports that overlap.
    private var changes: Task<Void, any Error>?

    init(container: ModelContainer, isStoreOpen: Bool = true) {
        self.isStoreOpen = isStoreOpen
        samples = AppleHealthStore(modelContainer: container)
        progressStore = ProgressStore(container: container)
    }

    public var progress: ImportProgress {
        get { progressStore[ImportStateName.progress] }
        set { progressStore[ImportStateName.progress] = newValue }
    }

    public nonisolated var id: String { HealthSourceID.appleHealth }
    public var name: String { "Apple Health" }

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    public let isStoreOpen: Bool
    public var isAvailable: Bool { Self.isAvailable && isStoreOpen }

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
            // Workout screens and the Recovery Heart Rate card.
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

    public func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: [], read: Self.authorizedTypes)
    }

    /// True while any read type hasn't been asked for yet, e.g. after an update adds one. Unknown counts as needing
    /// the sheet, so it's left to the on-screen path.
    public func needsAuthorizationSheet() async -> Bool {
        (try? await store.statusForAuthorizationRequest(toShare: [], read: Self.authorizedTypes)) != .unnecessary
    }

    private static var authorizedTypes: Set<HKObjectType> {
        Set(readTypes as [HKObjectType] + [HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex)])
    }

    /// Calls `onChange` whenever Apple Health gets new data for any read type, even while the app is
    /// in the background or not running (iOS relaunches it). `onChange` must call its completion
    /// handler when done, or iOS backs off delivery.
    public func observeChanges(_ onChange: @escaping @Sendable (_ completion: @escaping @Sendable () -> Void) -> Void) async throws {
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
    public func earliestSampleDate() async throws -> Date? {
        let dates = [
            try await earliest(.quantitySample(type: HKQuantityType(.stepCount))),
            try await earliest(.quantitySample(type: HKQuantityType(.flightsClimbed))),
            try await earliest(.quantitySample(type: HKQuantityType(.activeEnergyBurned))),
            try await earliest(.quantitySample(type: HKQuantityType(.appleExerciseTime))),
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

    // MARK: Original data

    public func fetch(_ days: DateInterval, scope: ReadScope) async throws {
        try await readChanges()
        switch scope {
        case .changes: break
        case .everything: try await reread(days, Set(AppleType.all.map(\.id) + [AppleHealthStore.workoutType]))
        case .totals(let keys): try await reread(days, Set(keys.compactMap { Self.typeID(totalsKey: $0) }))
        }
        try await readTotals(of: days)
        // A late sample changes an older day's totals. Before the history is in, that's every day, which it then reads.
        guard progress.historyDone else { return }
        let (samples, calendar) = (samples, calendar)
        for stale in try await offMainActor({ try await samples.staleTotals(outside: days, calendar: calendar) }) {
            try await readTotals(of: stale)
        }
    }

    /// Everything HealthKit added or deleted since the last time, for every stored type. The first time that's all of it.
    private func readChanges() async throws {
        if let changes { return try await changes.value }
        let (store, samples, calendar) = (store, samples, calendar)
        let task = Task.detached {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for type in AppleType.all { group.addTask { try await Self.readChanges(of: type, from: store, to: samples, calendar: calendar) } }
                group.addTask { try await Self.readWorkoutChanges(from: store, to: samples, calendar: calendar) }
                try await group.waitForAll()
            }
        }
        changes = task
        defer { changes = nil }
        try await task.value
    }

    /// Samples per read. Each page is saved with the position after it, so an interrupted first read continues.
    private nonisolated static let page = 20_000

    @concurrent private nonisolated static func readChanges(of type: AppleType, from store: HKHealthStore, to samples: AppleHealthStore,
                                                            calendar: Calendar) async throws {
        let unit = type.unit.isEmpty ? nil : HKUnit(from: type.unit)
        var anchor = try await samples.anchor(of: type.id).flatMap(decodeAnchor)
        while true {
            let result = try await HKAnchoredObjectQueryDescriptor(predicates: [.sample(type: type.sampleType)], anchor: anchor, limit: page)
                .result(for: store)
            // The position is kept only once something came. Saved while access is off, it would hide everything recorded
            // before access is turned on.
            if result.addedSamples.isEmpty, result.deletedObjects.isEmpty { return }
            try await samples.apply(type: type, added: result.addedSamples.compactMap { sample($0, unit: unit) },
                                    deleted: result.deletedObjects.map(\.uuid), anchor: encodeAnchor(result.newAnchor), calendar: calendar, now: .now)
            anchor = result.newAnchor
        }
    }

    @concurrent private nonisolated static func readWorkoutChanges(from store: HKHealthStore, to samples: AppleHealthStore,
                                                                   calendar: Calendar) async throws {
        var anchor = try await samples.anchor(of: AppleHealthStore.workoutType).flatMap(decodeAnchor)
        while true {
            let result = try await HKAnchoredObjectQueryDescriptor(predicates: [.workout()], anchor: anchor, limit: 500).result(for: store)
            if result.addedSamples.isEmpty, result.deletedObjects.isEmpty { return }
            try await samples.applyWorkouts(added: result.addedSamples.map(workout), deleted: result.deletedObjects.map(\.uuid),
                                            anchor: encodeAnchor(result.newAnchor), calendar: calendar, now: .now)
            anchor = result.newAnchor
        }
    }

    /// Reads the samples of `types` that start in `days` again, for changes HealthKit no longer reports. A month at a
    /// time, as a year of heart rate is a lot to hold.
    private func reread(_ days: DateInterval, _ types: Set<String>) async throws {
        let (store, samples, calendar) = (store, samples, calendar)
        try await offMainActor {
            var start = days.start
            while start < days.end {
                let end = min(calendar.date(byAdding: .month, value: 1, to: start)!, days.end)
                let interval = DateInterval(start: start, end: end)
                let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
                for type in AppleType.all where types.contains(type.id) {
                    let unit = type.unit.isEmpty ? nil : HKUnit(from: type.unit)
                    let read = try await HKSampleQueryDescriptor(predicates: [.sample(type: type.sampleType, predicate: predicate)], sortDescriptors: [])
                        .result(for: store).compactMap { Self.sample($0, unit: unit) }
                    // Asked after the read, and only when it would delete something.
                    let canRead = if read.isEmpty, try await samples.hasSamples(type, in: interval) {
                        try await Self.canRead(.sample(type: type.sampleType), from: store)
                    } else { false }
                    try await samples.replace(type: type, in: interval, with: read, canRead: canRead, calendar: calendar, now: .now)
                }
                if types.contains(AppleHealthStore.workoutType) {
                    let read = try await HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: []).result(for: store).map(Self.workout)
                    let canRead = if read.isEmpty, try await samples.hasWorkouts(in: interval) {
                        try await Self.canRead(.workout(), from: store)
                    } else { false }
                    try await samples.replaceWorkouts(in: interval, with: read, canRead: canRead, calendar: calendar, now: .now)
                }
                start = end
            }
        }
    }

    /// Whether HealthKit returns anything for `predicate`, so access to it is on. Grada writes nothing, so nothing it
    /// could read without access would come back.
    private nonisolated static func canRead<Sample: HKSample>(_ predicate: HKSamplePredicate<Sample>, from store: HKHealthStore) async throws -> Bool {
        try await !HKSampleQueryDescriptor(predicates: [predicate], sortDescriptors: [], limit: 1).result(for: store).isEmpty
    }

    private nonisolated static func decodeAnchor(_ data: Data) -> HKQueryAnchor? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
    }

    private nonisolated static func encodeAnchor(_ anchor: HKQueryAnchor) throws -> Data {
        try NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
    }

    /// `unit` is nil for categories. Nil for a kind of sample Grada doesn't store.
    private nonisolated static func sample(_ sample: HKSample, unit: HKUnit?) -> AppleSample? {
        let value: Double
        if let unit, let quantity = sample as? HKQuantitySample {
            value = quantity.quantity.doubleValue(for: unit)
        } else if unit == nil, let category = sample as? HKCategorySample {
            value = Double(category.value)
        } else {
            return nil
        }
        return AppleSample(uuid: sample.uuid, start: sample.startDate, end: sample.endDate, value: value, app: app(sample.sourceRevision),
                           device: sample.device.map { device in
                               AppleDevice(name: device.name, manufacturer: device.manufacturer, model: device.model,
                                           hardware: device.hardwareVersion, firmware: device.firmwareVersion, software: device.softwareVersion,
                                           localID: device.localIdentifier, udi: device.udiDeviceIdentifier)
                           }, metadata: metadata(sample))
    }

    private nonisolated static func app(_ revision: HKSourceRevision) -> AppleApp {
        let system = revision.operatingSystemVersion
        return AppleApp(id: revision.source.bundleIdentifier, name: revision.source.name, version: revision.version, productType: revision.productType,
                        system: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)")
    }

    /// As a property list, with quantities as text such as "12 m". Encoded the same way every time, so a sample read again compares equal.
    private nonisolated static func metadata(_ sample: HKSample) -> Data? {
        guard let metadata = sample.metadata, !metadata.isEmpty else { return nil }
        // A list of pairs, as a dictionary's order changes from launch to launch.
        let pairs = metadata.sorted { $0.key < $1.key }.map { key, value -> [Any] in
            [key, value is String || value is NSNumber || value is Date || value is Data ? value : String(describing: value)]
        }
        return try? PropertyListSerialization.data(fromPropertyList: pairs, format: .binary, options: 0)
    }

    private nonisolated static func workout(_ workout: HKWorkout) -> AppleWorkoutData {
        let heartRate = workout.statistics(for: HKQuantityType(.heartRate))
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let distances: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling, .distanceSwimming]
        return AppleWorkoutData(
            uuid: workout.uuid.uuidString, start: workout.startDate, end: workout.endDate, duration: workout.duration,
            activityType: Int(workout.workoutActivityType.rawValue),
            energyKcal: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
            averageHeartRate: heartRate?.averageQuantity()?.doubleValue(for: bpm), maxHeartRate: heartRate?.maximumQuantity()?.doubleValue(for: bpm),
            distance: distances.lazy.compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meter()) }.first,
            app: AppleApp(id: workout.sourceRevision.source.bundleIdentifier, name: workout.sourceRevision.source.name,
                          version: workout.sourceRevision.version, productType: workout.sourceRevision.productType),
            deviceName: workout.device?.name, deviceModel: workout.device?.model, metadata: metadata(workout))
    }

    /// HealthKit's totals per day, which drop overlaps between apps by the source priority set in the Health app.
    private func readTotals(of days: DateInterval) async throws {
        var totals = AppleHealthStore.Totals()
        for metric in QuantityMetric.allCases where metric.isCumulative {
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
            let kind = DataKind(metric).rawValue
            collection.enumerateStatistics(from: days.start, to: days.end) { [calendar] statistics, _ in
                guard statistics.startDate < days.end, let total = statistics.sumQuantity() else { return }
                let key = DayKey.make(statistics.startDate, calendar: calendar)
                totals.values[key, default: [:]][kind] = metric.convert(total)
                let names = (statistics.sources ?? []).filter { (statistics.sumQuantity(for: $0).map(metric.convert) ?? 0) > 0 }.map(\.name)
                if !names.isEmpty { totals.origins[key, default: [:]][kind] = Set(names).sorted() }
            }
        }
        let (samples, calendar, read) = (samples, calendar, totals)
        try await offMainActor { try await samples.saveTotals(read, in: days, calendar: calendar) }
    }

    // MARK: Results

    public func prepareResults(missing: Bool) async throws {
        let (samples, calendar) = (samples, calendar)
        try await offMainActor { try await samples.prepareResults(missing: missing, calendar: calendar) }
    }

    public func pendingResults(in days: DateInterval?) async throws -> [ResultDays] {
        let (samples, calendar) = (samples, calendar)
        return try await offMainActor { try await samples.pendingResults(in: days, calendar: calendar) }
    }

    public func results(for days: ResultDays) async throws -> HealthBatch {
        let (samples, calendar) = (samples, calendar)
        return try await offMainActor { try await samples.results(for: days, calendar: calendar) }
    }

    public func resultsSaved(_ batch: HealthBatch) async throws {
        let (samples, calendar) = (samples, calendar)
        try await offMainActor { try await samples.resultsSaved(batch, calendar: calendar) }
    }

    // MARK: Monthly check

    /// Keys of `monthlyTotals` that aren't metrics.
    private static let heartRateKey = "heartRate", sleepKey = "sleep", standKey = "standHours", workoutsKey = "workouts"

    private static func typeID(totalsKey key: String) -> String? {
        switch key {
        case heartRateKey: AppleType.heartRate.id
        case sleepKey: AppleType.sleep.id
        case standKey: AppleType.standHour.id
        case workoutsKey: AppleHealthStore.workoutType
        default: QuantityMetric.allCases.first { "\($0)" == key }.map { AppleType.quantity($0).id }
        }
    }

    /// Each month's sum of a total, such as steps, or average of a reading, such as weight, across all apps, and the
    /// time slept, stood and trained. HealthKit drops its record of a deletion after a while, and these still show it.
    public func monthlyTotals(before end: Date) async throws -> [Date: [String: Double]] {
        guard let earliest = try await earliestSampleDate() else { return [:] }
        let start = calendar.dateInterval(of: .month, for: earliest)!.start
        guard start < end else { return [:] }
        var totals: [Date: [String: Double]] = [:]
        let inRange = HKQuery.predicateForSamples(withStart: start, end: end)
        let types = QuantityMetric.allCases.map { (key: "\($0)", id: $0.identifier, unit: $0.unit, isSum: $0.isCumulative) }
            + [(key: Self.heartRateKey, id: .heartRate, unit: Self.bpm, isSum: false)]
        for type in types {
            let descriptor = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(type: HKQuantityType(type.id), predicate: inRange),
                options: type.isSum ? .cumulativeSum : .discreteAverage,
                anchorDate: start,
                intervalComponents: DateComponents(month: 1)
            )
            let collection = try await descriptor.result(for: store)
            collection.enumerateStatistics(from: start, to: end) { statistics, _ in
                if let total = type.isSum ? statistics.sumQuantity() : statistics.averageQuantity() {
                    totals[statistics.startDate, default: [:]][type.key] = total.doubleValue(for: type.unit)
                }
            }
        }
        func add(_ samples: [HKSample], as key: String) {
            // Counts too: two samples can swap without changing the time.
            for sample in samples where sample.startDate >= start && sample.startDate < end {
                let month = calendar.dateInterval(of: .month, for: sample.startDate)!.start
                totals[month, default: [:]][key, default: 0] += sample.endDate.timeIntervalSince(sample.startDate) + 1
            }
        }
        for (key, type) in [(Self.sleepKey, HKCategoryType(.sleepAnalysis)), (Self.standKey, HKCategoryType(.appleStandHour))] {
            add(try await HKSampleQueryDescriptor(predicates: [.categorySample(type: type, predicate: inRange)], sortDescriptors: []).result(for: store), as: key)
        }
        add(try await HKSampleQueryDescriptor(predicates: [.workout(inRange)], sortDescriptors: []).result(for: store), as: Self.workoutsKey)
        return totals
    }

    private static func originName(_ source: HKSource, device: HKDevice?) -> String {
        AppleSample.originName(app: source.name, device: device?.name)
    }

    /// Hourly totals of a cumulative metric in `interval`, oldest first; hours without data are left out.
    public func hourly(_ metric: QuantityMetric, in interval: DateInterval) async throws -> [TimedValue] {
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

    /// Average heart rate per 5 minutes, oldest first; intervals without data are left out. One app at a time, as devices
    /// measure differently; see `SourceMerge.heartRate`. Read live, as new readings aren't reported to Grada.
    public func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.heartRate),
                                       predicate: HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)),
            options: [.discreteAverage, .separateBySource],
            anchorDate: interval.start,
            intervalComponents: DateComponents(minute: 5)
        )
        let collection = try await descriptor.result(for: store)
        var byApp: [String: [TimedValue]] = [:]
        collection.enumerateStatistics(from: interval.start, to: interval.end) { statistics, _ in
            for source in statistics.sources ?? [] {
                if let average = statistics.averageQuantity(for: source) {
                    byApp[source.bundleIdentifier, default: []].append(TimedValue(date: statistics.startDate, value: average.doubleValue(for: Self.bpm)))
                }
            }
        }
        return SourceMerge.heartRate(byApp, calendar: calendar)
    }

    public func time(in activity: TimedActivity, during interval: DateInterval) async throws -> TimeInterval? {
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
            let statistics = try await Self.unlessNoData {
                try await HKStatisticsQueryDescriptor(
                    predicate: .quantitySample(type: HKQuantityType(.timeInDaylight), predicate: predicate), options: .cumulativeSum
                ).result(for: store)
            }
            return statistics?.sumQuantity().map { $0.doubleValue(for: .minute()) * 60 }
        }
    }

    public func intake(_ intake: Intake, during interval: DateInterval) async throws -> Double? {
        let (type, unit): (HKQuantityType, HKUnit) = switch intake {
        case .alcoholicDrinks: (HKQuantityType(.numberOfAlcoholicBeverages), .count())
        case .caffeine: (HKQuantityType(.dietaryCaffeine), .gramUnit(with: .milli))
        }
        let statistics = try await Self.unlessNoData {
            try await HKStatisticsQueryDescriptor(
                predicate: .quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)),
                options: .cumulativeSum
            ).result(for: store)
        }
        return statistics?.sumQuantity()?.doubleValue(for: unit)
    }

    /// HealthKit can report a statistics query that matched no samples as an error. Having nothing logged isn't a
    /// failed read, and the journal shows the two differently (#313).
    private static func unlessNoData(_ read: () async throws -> HKStatistics?) async throws -> HKStatistics? {
        do { return try await read() }
        catch let error as HKError where error.code == .errorNoData { return nil }
    }

    /// Each day's heaviest logged flow in `interval`, and whether an app marked it as a cycle's start.
    public func menstrualFlow(during interval: DateInterval) async throws -> [FlowDay]? {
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
    public func cycleSigns(during interval: DateInterval) async throws -> [CycleSign]? {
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

    /// Nil when no birth date is set or reading it isn't allowed. HealthKit reports both as an error
    /// without details (for privacy it doesn't say which), so the error itself carries no information.
    public func age() -> Int? {
        guard let components = try? store.dateOfBirthComponents(), components.year != nil,
              let birth = calendar.date(from: components)
        else { return nil }
        return calendar.dateComponents([.year], from: birth, to: .now).year
    }

    /// Nil when not set, set to "Other", or reading it isn't allowed; like the birth date, HealthKit
    /// doesn't say which.
    public func biologicalSex() -> BiologicalSex? {
        switch try? store.biologicalSex().biologicalSex {
        case .female: .female
        case .male: .male
        default: nil
        }
    }

    public func highestHeartRate(days: Int) async throws -> Double? {
        try await highestHeartRate(in: DateInterval(start: calendar.date(byAdding: .day, value: -days, to: .now)!, end: .now))
    }

    /// The highest heart rate reached on at least `highestHeartRateDays` days in `interval`, so a single artefact
    /// reading doesn't set the maximum (#241).
    public func highestHeartRate(in interval: DateInterval) async throws -> Double? {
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

    public func workoutDetail(_ summary: WorkoutSummary) async throws -> WorkoutDetail {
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
    public func effort(of workouts: [WorkoutSummary]) async throws -> [String: WorkoutEffort] {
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
    public func heartRateRecovery(after workouts: [WorkoutSummary]) async throws -> [String: Double] {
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
}

nonisolated extension AppleType {
    var sampleType: HKSampleType {
        unit.isEmpty ? HKCategoryType(HKCategoryTypeIdentifier(rawValue: id)) : HKQuantityType(HKQuantityTypeIdentifier(rawValue: id))
    }
}

nonisolated extension QuantityMetric {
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

    /// The unit samples are stored in.
    var unit: HKUnit {
        switch self {
        case .restingHeartRate, .respiratoryRate: .count().unitDivided(by: .minute())
        case .hrv: .secondUnit(with: .milli)
        case .oxygenSaturation, .bodyFat, .walkingAsymmetry, .walkingSteadiness: .percent()
        case .wristTemperature: .degreeCelsius()
        case .steps, .floors: .count()
        case .activeEnergy: .kilocalorie()
        case .exerciseMinutes: .minute()
        case .distance: .meterUnit(with: .kilo)
        case .vo2Max: HKUnit(from: "ml/kg*min")
        case .bodyMass, .leanBodyMass: .gramUnit(with: .kilo)
        case .height, .walkingStepLength: .meterUnit(with: .centi)
        case .bloodPressureSystolic, .bloodPressureDiastolic: .millimeterOfMercury()
        case .walkingSpeed: .meter().unitDivided(by: .second())
        }
    }

    /// HealthKit's percentages go from 0 to 1.
    var unitScale: Double {
        switch self {
        case .oxygenSaturation, .bodyFat, .walkingAsymmetry, .walkingSteadiness: 100
        default: 1
        }
    }

    /// In the unit the app displays.
    func convert(_ quantity: HKQuantity) -> Double { quantity.doubleValue(for: unit) * unitScale }
}
