import Foundation
import SwiftData
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation
@testable import GradaUI

@MainActor
struct CardVariantTests {
    private let builder = SnapshotBuilder(source: SampleDataSource())

    @Test func cardsSavedBeforeVariantsKeepTheirLook() {
        let card = HomeCard(CardID(kind: .distance), position: 0)
        card.variantRawValue = ""
        #expect(card.cardID == CardID(kind: .distance, variant: .week))
    }

    @Test func unsupportedVariantFallsBackToTheDefault() {
        let card = HomeCard(CardID(kind: .heartRate, variant: .week), position: 0)
        #expect(card.cardID == CardID(kind: .heartRate, variant: .current))
        let recovery = HomeCard(CardID(kind: .recovery, variant: .current), position: 0)
        #expect(recovery.cardID == CardID(kind: .recovery, variant: .week))
    }

    @Test func retiredCardsLeaveHomeAndTheGallery() {
        #expect(HomeCard(CardID(kind: .restingHeartRate), position: 0).cardID == nil)
        #expect(HomeCard(CardID(kind: .hrv), position: 0).cardID == nil)
        #expect(!CardID.gallery.contains { $0.kind.isRetired })
    }

    @Test func everyVariantBuildsFromSampleData() async throws {
        for card in CardID.gallery {
            let snapshot = try await builder.snapshot(for: card.kind, variant: card.variant)
            #expect(snapshot.value != nil, "\(card) has no value")
        }
    }

    @Test func totalsWithAGoal() async throws {
        var builder = builder
        builder.goals = GoalHistory([GoalEntry(metric: .steps, value: 9_000, effectiveFrom: Calendar.current.startOfDay(for: .now), reason: .edit)])
        let current = try await builder.snapshot(for: .steps, variant: .current)
        let week = try await builder.snapshot(for: .steps, variant: .week)
        guard case .progress(_, 9_000, false) = current.chart else { Issue.record("\(current.chart)"); return }
        guard case .bars(let days, 9_000, nil) = week.chart else { Issue.record("\(week.chart)"); return }
        #expect(days.count == 7)
        #expect(current.value == week.value)
    }

    @Test func totalsWithoutAGoalUseTheAverage() async throws {
        let current = try await builder.snapshot(for: .distance, variant: .current)
        let week = try await builder.snapshot(for: .distance, variant: .week)
        guard case .progress(_, _, true) = current.chart else { Issue.record("\(current.chart)"); return }
        guard case .bars(_, nil, nil) = week.chart else { Issue.record("\(week.chart)"); return }
    }

    @Test func sleepFillsTowardItsGoal() async throws {
        let week = try await builder.snapshot(for: .sleepDuration, variant: .week)
        guard case .sleep(let nights, let target?) = week.chart else { Issue.record("\(week.chart)"); return }
        #expect(nights.count == 7)
        #expect(target > 0)
    }

    @Test func wristTempShowsTheTemperatureAndTheWeek() async throws {
        #expect(CardKind.wristTemperature.defaultVariant == .week)
        var builder = builder
        builder.usesMetric = true
        let snapshot = try await builder.snapshot(for: .wristTemperature, variant: .week)
        guard case .line(let values, let range?) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
        #expect(values.count == 7)
        let value = try #require(snapshot.value.flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) })
        #expect((30...40).contains(value), "Shows the temperature, not the change")
        #expect((30...40).contains(range.lowerBound))
        #expect(snapshot.rating != nil)

        let current = try await builder.snapshot(for: .wristTemperature, variant: .current)
        guard case .range(_, let gauge, nil, _?, 1) = current.chart else { Issue.record("\(current.chart)"); return }
        #expect(gauge == range, "Only a rise warns, on the same range as the week")
    }

    @Test func vitalsMarkTheRange() async throws {
        for kind in [CardKind.oxygenSaturation, .respiratoryRate] {
            let snapshot = try await builder.snapshot(for: kind)
            guard case .range(_, _, let below, let above, _) = snapshot.chart else { Issue.record("\(kind): \(snapshot.chart)"); continue }
            if kind == .oxygenSaturation {
                #expect(below != nil && above == nil, "Only low blood oxygen warns")
            } else {
                #expect(below == nil && above != nil, "Only a high respiratory rate warns")
            }
            #expect(snapshot.rating != nil)
        }
    }

    @Test func hrvCurrentWarnsOnBothSides() async throws {
        #expect(CardKind.hrvStatus.defaultVariant == .week)
        let snapshot = try await builder.snapshot(for: .hrvStatus, variant: .current)
        guard case .range(_, let baseline, let below?, let above?, 0) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
        #expect(below == (baseline.upperBound - baseline.lowerBound) / 2, "Red from twice the half-width under the mean")
        #expect(above == .infinity, "Above the baseline stays yellow")
    }

    @Test func heartRateDrawsTodaysCurve() async throws {
        let snapshot = try await builder.snapshot(for: .heartRate)
        guard case .intraday(let points, _) = snapshot.chart, !points.isEmpty else { Issue.record("\(snapshot.chart)"); return }
        #expect(snapshot.rating != nil, "Rated by today's resting heart rate")
        #expect(snapshot.comparison?.contains("Resting") == true)
    }

    @Test func recoveryColorsEachDay() async throws {
        let week = try await builder.snapshot(for: .recovery, variant: .week)
        guard case .bars(let shares, 1, let ratings?) = week.chart else { Issue.record("\(week.chart)"); return }
        #expect(ratings.count == shares.count)
        #expect(shares.allSatisfy { ($0 ?? 0) <= 1 }, "Each bar is the share of inputs in range")
        #expect(week.rating.map(\.title) == week.value)
    }

    @Test func scoresAreRated() async throws {
        for kind in [CardKind.resources, .hrvStatus, .vo2Max] {
            let snapshot = try await builder.snapshot(for: kind)
            #expect(snapshot.rating != nil, "\(kind) has no rating")
        }
    }
}

@MainActor
struct HealthImporterTests {
    private let calendar = Calendar.current
    private let container: ModelContainer
    private let context: ModelContext
    private let importer: HealthImporter

    init() throws {
        container = try ModelContainer(
            for: HomeCard.self, DaySummary.self, WorkoutRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        let timeline = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        importer = HealthImporter(sources: [], fitFiles: FITFileSource(timelineURL: timeline, deviceLabel: FITImport.deviceLabel), container: container)
    }

    private var today: Date { calendar.startOfDay(for: .now) }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }

    private func batch(steps: [Double?], workouts: [WorkoutSummary] = []) -> HealthBatch {
        let days = DateInterval(start: day(-(steps.count - 1)), end: day(1))
        var batch = HealthBatch(days: days)
        batch.daily[.steps] = steps.enumerated().map { DayValue(day: day($0.offset - (steps.count - 1)), value: $0.element) }
        batch.workouts = workouts
        return batch
    }

    private func workout(_ id: String, averageHeartRate: Double? = 140) -> WorkoutSummary {
        WorkoutSummary(id: id, start: day(0).addingTimeInterval(3600), duration: 1800, storedName: "Run",
                       symbol: "figure.run", energyKcal: 300, averageHeartRate: averageHeartRate)
    }

    private let health = HealthSourceID.appleHealth

    @Test func savesOnlyDaysWithDataAndUpdatesInPlace() async throws {
        try await importer.save(batch(steps: [nil, 4000, 5000]), from: health)
        #expect(try context.fetchCount(FetchDescriptor<DaySummary>()) == 2)

        try await importer.save(batch(steps: [nil, 4000, 7000]), from: health)
        let summaries = try context.fetch(FetchDescriptor<DaySummary>(sortBy: [SortDescriptor(\.day)]))
        #expect(summaries.map(\.steps) == [4000, 7000])
    }

    @Test func removesDuplicateDays() async throws {
        let key = DayKey.make(today, calendar: calendar)
        context.insert(DaySummary(day: today, dayKey: key, source: health))
        context.insert(DaySummary(day: today, dayKey: key, source: health))
        try context.save()
        try await importer.save(batch(steps: [6000]), from: health)
        #expect(try context.fetchCount(FetchDescriptor<DaySummary>()) == 1)
    }

    /// A day imported 7 hours further east starts 7 hours earlier, before today's start here (#118).
    @Test func findsDaysStoredInAnotherTimeZone() async throws {
        let east = DaySummary(day: today.addingTimeInterval(-7 * 3600), dayKey: DayKey.make(today, calendar: calendar), source: health)
        east.steps = 3000
        context.insert(east)
        try context.save()
        #expect(try await StoredHealthData(container: container).daily(.steps, days: 1).map(\.value) == [3000])

        try await importer.save(batch(steps: [6000]), from: health)
        #expect(try context.fetch(FetchDescriptor<DaySummary>()).map(\.steps) == [6000])
    }

    @Test func syncsWorkoutsWithAppleHealth() async throws {
        try await importer.save(batch(steps: [1000], workouts: [workout("a"), workout("b")]), from: health)
        try await importer.save(batch(steps: [1000], workouts: [workout("b")]), from: health)
        let records = try context.fetch(FetchDescriptor<WorkoutRecord>())
        #expect(records.map(\.healthID) == ["b"])
    }

    @Test func storedDataFeedsCards() async throws {
        try await importer.save(batch(steps: [8000, 9000]), from: health)
        let values = try await StoredHealthData(container: container).daily(.steps, days: 3)
        #expect(values.map(\.value) == [nil, 8000, 9000])
    }

    @Test func storesOvernightVitals() async throws {
        var batch = batch(steps: [8000])
        batch.overnight = [OvernightVitals(wakeDay: today, hrv: 64, heartRate: 49)]
        try await importer.save(batch, from: health)
        let overnight = try await StoredHealthData(container: container).overnight(days: 2)
        #expect(overnight.map(\.hrv) == [nil, 64])
        #expect(overnight.map(\.heartRate) == [nil, 49])
    }

    @Test func savingOneSourceLeavesOthersAlone() async throws {
        try await importer.save(batch(steps: [1000], workouts: [workout("a")]), from: health)
        try await importer.save(batch(steps: [2000], workouts: [workout("x")]), from: "other")
        try await importer.save(batch(steps: [3000]), from: "other")
        let records = try context.fetch(FetchDescriptor<WorkoutRecord>())
        #expect(records.map(\.healthID) == ["a"])
        #expect(records.map(\.source) == [health])
        let summaries = try context.fetch(FetchDescriptor<DaySummary>(sortBy: [SortDescriptor(\.source)]))
        #expect(summaries.map(\.steps) == [1000, 3000])
    }

    @Test func preferredSourceWinsAndOthersFillGaps() async throws {
        try await importer.save(batch(steps: [nil, 5000]), from: "other")
        try await importer.save(batch(steps: [4000, 6000]), from: "preferred")
        let stored = StoredHealthData(container: container, sources: [FakeSource(id: "preferred")])
        #expect(try await stored.daily(.steps, days: 2).map(\.value) == [4000, 6000])

        let reversed = StoredHealthData(container: container, sources: [FakeSource(id: "other"), FakeSource(id: "preferred")])
        #expect(try await reversed.daily(.steps, days: 2).map(\.value) == [4000, 5000])
    }

    @Test func eachSleepComesWholeFromTheFirstSourceWithIt() async throws {
        let hour: TimeInterval = 3600
        let night = { (wake: Int, stage: SleepStage?) in
            [SleepPeriod(start: self.day(wake) - hour, end: self.day(wake) + 3 * hour, stage: stage),
             SleepPeriod(start: self.day(wake) + 3 * hour, end: self.day(wake) + 7 * hour, stage: stage == nil ? nil : .rem)]
        }
        let nap = SleepPeriod(start: day(0) + 13 * hour, end: day(0) + 14 * hour, stage: .core)
        let health = FakeSource(id: HealthSourceID.appleHealth)
        health.sleep = night(-1, .core) + [nap]
        let garmin = FakeSource(id: GarminSource.sourceID)
        garmin.sleep = [SleepPeriod(start: day(-1) - 2 * hour, end: day(-1) + 6 * hour, stage: nil),
                        SleepPeriod(start: day(0) - 2 * hour, end: day(0) + 6 * hour, stage: nil)]
        let files = FakeSource(id: FITImport.sourceID)
        files.sleep = night(0, .deep)
        let stored = StoredHealthData(container: container, sources: [health, garmin, files])

        // Apple Health's night and nap, and Garmin's night Apple Health lacks; stages from the FIT file aren't mixed in.
        #expect(try await stored.sleepPeriods(in: DateInterval(start: day(-2), end: .now))
                == night(-1, .core) + [garmin.sleep[1], nap])
    }

    @Test func unreadableFITTimelineIsReplacedByTheNextImport() async throws {
        let timeline = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        try Data("not JSON".utf8).write(to: timeline)
        let window = DateInterval(start: day(-1), end: day(1))
        #expect(try await FITFileSource(timelineURL: timeline, deviceLabel: FITImport.deviceLabel).sleepPeriods(in: window).isEmpty)

        var writer = FITWriter()
        writer.fileID()
        writer.message(275, [(253, 4, FITWriter.time(day(0) - 3600)), (0, 1, 2)])
        writer.message(275, [(253, 4, FITWriter.time(day(0) + 6 * 3600)), (0, 1, 1)])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).fit")
        try writer.bytes.write(to: file)
        _ = try await FITFileSource(timelineURL: timeline, deviceLabel: FITImport.deviceLabel).read([file])
        #expect(try await FITFileSource(timelineURL: timeline, deviceLabel: FITImport.deviceLabel).sleepPeriods(in: window)
                == [SleepPeriod(start: day(0) - 3600, end: day(0) + 6 * 3600, stage: .core)])
    }

    @Test func importedFITNightReachesSleepScore() async throws {
        // A week of 22:00 to 07:00 nights, each with two 6-minute awakenings: only a stage timeline counts them.
        // One night per file, as watches export them.
        let hour: TimeInterval = 3600
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for wake in -7...(-1) {
            var writer = FITWriter()
            writer.fileID()
            let bed = day(wake) - 2 * hour
            for (offset, level) in [(0, 2), (3 * hour, 1), (3 * hour + 360, 3), (5 * hour, 1), (5 * hour + 360, 4), (9 * hour, 1)] as [(TimeInterval, Int64)] {
                writer.message(275, [(253, 4, FITWriter.time(bed + offset)), (0, 1, level)])
            }
            try writer.bytes.write(to: folder.appendingPathComponent("sleep\(wake).fit"))
        }
        _ = try await importer.importFiles([folder])
        _ = try await importer.importFiles([folder])

        let stored = StoredHealthData(container: container, sources: importer.liveSources)
        let lastNight = try await stored.sleepPeriods(in: DateInterval(start: day(-2) + 12 * hour, end: day(-1) + 12 * hour))
        #expect(lastNight.map(\.stage) == [.core, .awake, .deep, .awake, .rem], "Importing the file again keeps one timeline")

        var builder = SnapshotBuilder(source: stored)
        builder.now = day(-1) + 12 * hour
        let result = try #require(try await builder.scores.sleepScoreDays(1).first?.result)
        #expect(result.missed == [.awakenings])
    }

    @Test func heartRateComesPerDayFromTheFirstSourceWithIt() async throws {
        let hour = { (day: Int, bpm: Double) in TimedValue(date: self.day(day).addingTimeInterval(3600), value: bpm) }
        let health = FakeSource(id: HealthSourceID.appleHealth)
        health.heartRate = [hour(-1, 60)]
        let garmin = FakeSource(id: "garminConnect")
        garmin.heartRate = [hour(-2, 70), hour(-1, 71), hour(0, 72)]
        let stored = StoredHealthData(container: container, sources: [health, garmin])
        let window = DateInterval(start: day(-2), end: day(1))

        #expect(try await stored.heartRate(in: window) == [hour(-2, 70), hour(-1, 60), hour(0, 72)])
        #expect(garmin.heartRateAsked == [window])

        health.heartRate = [hour(-2, 60), hour(-1, 61), hour(0, 62)]
        _ = try await stored.heartRate(in: window)
        #expect(garmin.heartRateAsked.count == 1, "Not asked when Apple Health has every day")
    }

    @Test func importedWorkoutGetsHeartRateOverItsTime() async throws {
        let health = FakeSource(id: HealthSourceID.appleHealth)
        let garmin = FakeSource(id: "garminConnect")
        let start = day(-1).addingTimeInterval(8 * 3600)
        garmin.heartRate = [TimedValue(date: start.addingTimeInterval(-600), value: 70),
                            TimedValue(date: start.addingTimeInterval(300), value: 140),
                            TimedValue(date: start.addingTimeInterval(900), value: 160)]
        let stored = StoredHealthData(container: container, sources: [health, garmin])

        for source in ["garminConnect", "fitFiles"] {
            let workout = WorkoutSummary(id: source, start: start, duration: 1800, storedName: "Run", symbol: "figure.run",
                                         energyKcal: nil, averageHeartRate: nil, source: source)
            let detail = try await stored.workoutDetail(workout)
            #expect(detail.heartRate.map(\.value) == [140, 160], "\(source)")
            #expect(detail.maxHeartRate == 160)
        }
    }

    @Test func enteredProfileStandsInForAppleHealth() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        var stored = StoredHealthData(container: container, sources: [FakeSource(id: HealthSourceID.appleHealth)])
        stored.defaults = defaults
        #expect(try await stored.age() == nil)
        #expect(try await stored.biologicalSex() == nil)

        defaults.set(calendar.date(byAdding: .year, value: -40, to: day(-1))!.timeIntervalSince1970, forKey: EnteredProfile.birthDateKey)
        defaults.set(BiologicalSex.female.rawValue, forKey: EnteredProfile.sexKey)
        #expect(try await stored.age() == 40)
        #expect(try await stored.biologicalSex() == .female)
        // Entered values aren't a source's (#121).
        #expect(stored.providesProfile() == (age: false, sex: false))
        #expect(try await HealthProfile.load(from: stored).maxHeartRate == Resources.maxHeartRate(age: 40, highestRecorded: nil))
    }

    @Test func enteredAgeAndDaysFollowTheClock() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let birthday = calendar.date(from: DateComponents(year: 2020, month: 6, day: 15))!
        let birth = calendar.date(byAdding: .year, value: -40, to: birthday)!
        defaults.set(birth.timeIntervalSince1970, forKey: EnteredProfile.birthDateKey)
        var stored = StoredHealthData(container: container)
        stored.defaults = defaults
        stored.now = { birthday.addingTimeInterval(-1) }
        #expect(try await stored.age() == 39)
        stored.now = { birthday }
        #expect(try await stored.age() == 40)
        #expect(try await stored.daily(.steps, days: 2).map(\.day) == [calendar.date(byAdding: .day, value: -1, to: birthday)!, birthday])
    }

    @Test func sameNightFromTwoSourcesCountsOnce() async throws {
        var first = batch(steps: [nil])
        first.sleepNights = [SleepNight(wakeDay: today, stages: [.core: 5 * 3600, .deep: 3600], unspecified: 0)]
        var second = batch(steps: [nil])
        second.sleepNights = [SleepNight(wakeDay: today, stages: [:], unspecified: 8 * 3600)]
        try await importer.save(first, from: "preferred")
        try await importer.save(second, from: "other")
        let nights = try await StoredHealthData(container: container, sources: [FakeSource(id: "preferred")]).sleepNights(days: 1)
        #expect(nights.map(\.asleep) == [6 * 3600])
    }

    @Test func sameWorkoutFromTwoSourcesCountsOnce() async throws {
        try await importer.save(batch(steps: [nil], workouts: [workout("watch", averageHeartRate: nil)]), from: "preferred")
        try await importer.save(batch(steps: [nil], workouts: [workout("band")]), from: "other")
        let workouts = try await StoredHealthData(container: container, sources: [FakeSource(id: "preferred")]).workouts(days: 1)
        #expect(workouts.map(\.id) == ["watch"])
    }

    @Test func listsWhereDataCameFromByLastDay() async throws {
        var older = batch(steps: [5000, nil])
        older.origins[.steps] = [day(-1): ["iPhone", "Apple Watch"]]
        try await importer.save(older, from: health)
        var latest = batch(steps: [6000], workouts: [workout("run")])
        latest.workouts[0].origin = "Garmin Connect · Forerunner 265"
        latest.origins[.steps] = [today: ["Apple Watch"]]
        latest.origins[.hrv] = [today: ["Oura"]]
        try await importer.save(latest, from: health)

        let origins = try await StoredHealthData(container: container).origins()
        #expect(origins[.steps] == [DataOrigin(name: "Apple Watch", lastDay: today), DataOrigin(name: "iPhone", lastDay: day(-1))])
        #expect(origins[.hrv]?.map(\.name) == ["Oura"])
        #expect(origins[.workouts] == [DataOrigin(name: "Garmin Connect · Forerunner 265", lastDay: today)])
        #expect(origins[.sleep] == nil)
    }

    @Test func originsFollowTheSourceWhoseValuesAreUsed() async throws {
        var preferred = batch(steps: [4000])
        preferred.origins[.steps] = [today: ["Watch"]]
        var other = batch(steps: [5000])
        other.origins[.steps] = [today: ["Band"]]
        try await importer.save(other, from: "other")
        try await importer.save(preferred, from: "preferred")
        let origins = try await StoredHealthData(container: container, sources: [FakeSource(id: "preferred")]).origins()
        #expect(origins[.steps]?.map(\.name) == ["Watch"])
    }

    @Test func fileImportsAddUpAndRepeatingChangesNothing() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let run = folder.appendingPathComponent("run.fit"), hrv = folder.appendingPathComponent("hrv.fit")
        try FITImportTests.activity(start: day(0).addingTimeInterval(3600)).write(to: run)
        try FITImportTests.hrv([(day(0).addingTimeInterval(2 * 3600), 50)]).write(to: hrv)

        _ = try await importer.importFiles([run])
        _ = try await importer.importFiles([hrv])
        _ = try await importer.importFiles([run, hrv])
        let stored = StoredHealthData(container: container)
        #expect(try await stored.workouts(days: 1).map(\.name) == ["Run"])
        #expect(try await stored.overnight(days: 1).map(\.hrv) == [50])
        #expect(try context.fetchCount(FetchDescriptor<DaySummary>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<WorkoutRecord>()) == 1)
    }

    @Test func importedHRVJoinsANightAppleHealthHasSleepFor() async throws {
        var fromHealth = batch(steps: [nil])
        fromHealth.overnight = [OvernightVitals(wakeDay: today, heartRate: 48, bedtime: today - 3600, wakeTime: today + 7 * 3600)]
        try await importer.save(fromHealth, from: health)
        var fromFile = batch(steps: [nil])
        fromFile.overnight = [OvernightVitals(wakeDay: today, hrv: 50)]
        try await importer.save(fromFile, from: FITImport.sourceID, merging: true)

        let nights = try await StoredHealthData(container: container, sources: [FakeSource(id: health)]).overnight(days: 1)
        #expect(nights.map(\.hrv) == [50])
        #expect(nights.map(\.heartRate) == [48])
        #expect(nights.map(\.bedtime) == [today - 3600])
    }

    @Test func reimportFillsInOriginOfKeptWorkouts() async throws {
        try await importer.save(batch(steps: [nil], workouts: [workout("run")]), from: health)
        var again = batch(steps: [nil], workouts: [workout("run")])
        again.workouts[0].origin = "Apple Watch"
        try await importer.save(again, from: health)
        #expect(try context.fetch(FetchDescriptor<WorkoutRecord>()).map(\.origin) == ["Apple Watch"])
    }
}

/// A source that only exists to set the merge order.
private final class FakeSource: HealthSource {
    let id: String
    var sleep: [SleepPeriod] = []
    var heartRate: [TimedValue] = []
    private(set) var heartRateAsked: [DateInterval] = []
    init(id: String) { self.id = id }
    var name: String { id }
    var isAvailable: Bool { true }
    func requestAuthorization() async throws {}
    func earliestSampleDate() async throws -> Date? { nil }
    func batch(for days: DateInterval) async throws -> HealthBatch { HealthBatch(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        heartRateAsked.append(interval)
        return heartRate.filter { interval.contains($0.date) }
    }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { sleep }
    func hourly(_ metric: QuantityMetric, in interval: DateInterval) async throws -> [TimedValue] { [] }
    func workoutDetail(_ summary: WorkoutSummary) async throws -> WorkoutDetail { WorkoutDetail() }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
    func age() -> Int? { nil }
    func biologicalSex() -> BiologicalSex? { nil }
}

@MainActor
struct SleepChartTests {
    @Test func nightSplitsIntoStageHours() {
        let night = SleepNight(wakeDay: .now, stages: [.deep: 3600, .core: 7200, .rem: 1800, .awake: 900], unspecified: 1800)
        #expect(SleepStage.chartOrder.map { night.hours(in: $0) } == [1, 2.5, 0.5, 0.25])
    }

    @Test func sleepCardsChartSevenNights() async throws {
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .sleepStages)
        guard case .sleep(let nights, _) = snapshot.chart else { Issue.record("Expected a sleep chart"); return }
        #expect(nights.count == 7)
        #expect(nights.last??.stages[.deep] != nil)
    }
}

struct IntensityMinutesTests {
    private func values(_ heartRates: [Double]) -> [TimedValue] {
        heartRates.enumerated().map { TimedValue(date: Date(timeIntervalSince1970: Double($0.offset) * 300), value: $0.element) }
    }

    /// Resting 60 and max 180: moderate from 108 bpm, vigorous from 132.
    @Test func vigorousCountsDoubleAndLightIsIgnored() {
        let total = IntensityMinutes.total(heartRate: values([100, 107, 108, 131, 132, 170]), restingHeartRate: 60, maxHeartRate: 180)
        #expect(total == 2 * 5 + 2 * 10)
    }

    @Test func noReserveCountsNothing() {
        #expect(IntensityMinutes.total(heartRate: values([150]), restingHeartRate: 180, maxHeartRate: 180) == 0)
    }

    @Test func cardShowsTheLast7DaysAgainstTheTarget() async throws {
        var builder = SnapshotBuilder(source: SampleDataSource())
        let day = builder.calendar.startOfDay(for: builder.now)
        builder.goals = GoalHistory([GoalEntry(metric: .intensityMinutes, value: 60, effectiveFrom: day, reason: .edit)])
        let snapshot = try await builder.snapshot(for: .intensityMinutes)
        #expect(snapshot.period == "Last 7 days")
        let total = try await builder.intensityDays(7).compactMap(\.value).reduce(0, +)
        #expect(snapshot.value == total.formatted(.number.precision(.fractionLength(0))))
        let comparison = try #require(snapshot.comparison)
        #expect(comparison.contains("of 60"))
        #expect(SnapshotBuilder.intensityGoalComparison(60, goal: 60, isLearning: false) == "60 of 60 · Goal reached")

        builder.goals = GoalHistory()
        let unset = try await builder.snapshot(for: .intensityMinutes)
        #expect(unset.value == snapshot.value)
        #expect(unset.comparison == nil && unset.recommendation == nil)
    }

    /// Below the goal the card says what is left, never a negative count; at or above it, that it's reached (#288).
    @Test func goalShortfallReadsAsStepsToGo() {
        #expect(SnapshotBuilder.goalComparison(8_000, goal: 10_000, decimals: 0) == "2,000 to go · goal 10,000")
        #expect(SnapshotBuilder.goalComparison(9_999, goal: 10_000, decimals: 0) == "1 to go · goal 10,000")
        #expect(SnapshotBuilder.goalComparison(9_999.6, goal: 10_000, decimals: 0) == "1 to go · goal 10,000")
        #expect(SnapshotBuilder.goalComparison(9.7, goal: 10, decimals: 1) == "0.3 to go · goal 10.0")
        #expect(SnapshotBuilder.goalComparison(10_000, goal: 10_000, decimals: 0) == "Goal reached")
        #expect(SnapshotBuilder.goalComparison(12_500, goal: 10_000, decimals: 0) == "Goal reached")
        #expect(SnapshotBuilder.learningProgress("8,000", of: "10,000") == "8,000 of 10,000 · Learning")
    }

    /// The card, the walking advice, the check-in and the follow-up give the same steps left for the same total and
    /// goal: the shown goal less the shown total, on either side of a rounding tie (#292).
    @Test(arguments: [(6_250.7, "1,749"), (6_250.4, "1,750"), (6_250.5, "1,750"), (6_251.5, "1,748"), (7_999.6, "1")])
    func stepsLeftAgreeEverywhere(total: Double, left: String) {
        #expect(SnapshotBuilder.goalComparison(total, goal: 8_000, decimals: 0) == "\(left) to go · goal 8,000")
        #expect(Recommendations.steps(today: total, goal: 8_000).reason.hasPrefix("\(left) steps to today's goal"))
        let remaining = GoalProgress.remaining(total, goal: 8_000)
        #expect(remaining.map { $0.formatted(.number.precision(.fractionLength(0))) } == left)
        // The follow-up picks its wording by day; the one with the steps left comes up within a week.
        let missed = (0..<7).map { offset in
            ReportText.steps(goal: 8_000, steps: total, .missed, .yesterday,
                             day: Calendar.current.date(byAdding: .day, value: offset, to: .now)!, calendar: .current)
        }
        #expect(missed.contains { $0.hasPrefix("\(left) steps short") }, "\(missed)")
    }

    /// At or past the goal by the raw total it's reached, and the excess counts from the shown amounts.
    @Test func stepsGoalReachedOnlyAtTheGoal() {
        #expect(SnapshotBuilder.goalComparison(8_000, goal: 8_000, decimals: 0) == "Goal reached")
        #expect(Recommendations.steps(today: 8_000.4, goal: 8_000).reason == "8,000 steps today, right on your goal.")
        #expect(Recommendations.steps(today: 8_250.7, goal: 8_000).reason == "8,251 steps today, 251 over your goal of 8,000.")
        #expect(Recommendations.steps(today: 7_999.6, goal: 8_000).text == "Walk about 1 more minute")
        #expect(GoalProgress.remaining(9.96, goal: 10, decimals: 1) == 0.1, "Shows 10.0, still a tenth to go")
        #expect(SnapshotBuilder.goalComparison(149.7, goal: 150, decimals: 0) == "1 to go · goal 150")
        #expect(ReportText.tomorrow(workouts: 0, workoutsGoal: nil, intensityMinutes: 149.7, intensityGoal: 150)
                == "Tomorrow: your week still needs 1 intensity minutes. A good night tonight sets them up.")
    }

    /// A highest recorded heart rate barely above resting isn't used as max; Apple's exercise minutes are (#172).
    @Test func tooLowMaxHeartRateFallsBackToExerciseMinutes() async throws {
        let source = LowMaxSource()
        let minutes = try await SnapshotBuilder(source: source).intensityDays(7).map(\.value)
        #expect(minutes == (try await source.daily(.exerciseMinutes, days: 7)).map(\.value))
    }
}

/// Sample data (resting about 54) with no age and a highest heart rate of 70, too close to resting to set zones.
private struct LowMaxSource: HealthDataSource {
    let base = SampleDataSource()
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { try await base.daily(metric, days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { nil }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { 70 }
}

@MainActor
/// Records the intervals its highest heart rate is asked for.
private final class HighestHeartRateSource: LiveHealthSource {
    let id = HealthSourceID.appleHealth
    private(set) var asked: [DateInterval] = []
    func highestHeartRate(in interval: DateInterval) async throws -> Double? {
        asked.append(interval)
        return 190
    }
}

@MainActor
struct PastDaySourceTests {
    @Test func seriesEndOnThePastDay() async throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let threeDaysAgo = calendar.date(byAdding: .day, value: -3, to: today)!
        let source = PastDaySource(base: SampleDataSource(), daysAgo: 3,
                                   dayEnd: calendar.date(byAdding: .day, value: 1, to: threeDaysAgo)!)
        let steps = try await source.daily(.steps, days: 8)
        #expect(steps.count == 8)
        #expect(steps.last?.day == threeDaysAgo)
        #expect(try await source.sleepNights(days: 8).allSatisfy { $0.wakeDay <= threeDaysAgo })
        #expect(try await source.workouts(days: 30).allSatisfy { $0.start < calendar.date(byAdding: .day, value: 1, to: threeDaysAgo)! })
    }

    /// A past day's highest heart rate is read only up to that day, so a later maximum can't change its zones (#170).
    @Test func highestHeartRateEndsOnThePastDay() async throws {
        let calendar = Calendar.current
        let dayEnd = calendar.date(byAdding: .day, value: -2, to: calendar.startOfDay(for: .now))!
        let live = HighestHeartRateSource()
        let stored = StoredHealthData(container: try ModelStores.makeInMemoryContainer(), sources: [live])
        let source = PastDaySource(base: stored, daysAgo: 3, dayEnd: dayEnd)
        #expect(try await source.highestHeartRate(days: 365) == 190)
        #expect(live.asked.last?.end == dayEnd)
        #expect(live.asked.last?.start == calendar.date(byAdding: .day, value: -365, to: dayEnd))
    }

    @Test func pastDayCardsDontSayToday() async throws {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: -5, to: calendar.startOfDay(for: .now))!
        let snapshots = await CalendarModel(source: SampleDataSource()).snapshots(for: day, cards: [CardID(kind: .steps), CardID(kind: .sleepNeed)], goals: GoalHistory())
        #expect(snapshots[.steps]?.period == "That day")
        #expect(snapshots[.sleepNeed]?.period == "That night")
    }

    @Test func pastDayCardsDontSayNowOrLastNight() async throws {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: -5, to: calendar.startOfDay(for: .now))!
        let kinds: [CardKind] = [.healthStatus, .resources, .sleepStages, .wristTemperature, .hrvStatus]
        let snapshots = await CalendarModel(source: SampleDataSource()).snapshots(for: day, cards: kinds.map { CardID(kind: $0) }, goals: GoalHistory())
        #expect(snapshots[.resources]?.period == "End of day")
        #expect(snapshots[.sleepStages]?.period == "Night before")
        for kind in kinds {
            #expect(!["Now", "Last night", "Today", "Tonight"].contains(snapshots[kind]?.period ?? ""), "\(kind)")
        }
    }
}

@MainActor
struct CalendarTypeTests {
    private let calendar = Calendar.current

    /// Switching type while a load runs shows the type switched to, whichever load finishes last (#171).
    @Test func latestLoadWins() async {
        let model = CalendarModel(source: SampleDataSource())
        let first = Task { await model.load(.recovery, goals: GoalHistory()) }
        await Task.yield()
        await model.load(.activity, goals: GoalHistory())
        await first.value
        #expect(model.loadedMetric == .activity)
    }

    @Test func savedMetricsMapToTheirType() {
        #expect(CalendarMetric(rawValue: "healthStatus") == .health)
        #expect(CalendarMetric(rawValue: "hrv") == .health)
        #expect(CalendarMetric(rawValue: "restingHeartRate") == .health)
        #expect(CalendarMetric(rawValue: "sleep") == .recovery)
        #expect(CalendarMetric(rawValue: "steps") == .activity)
        #expect(CalendarMetric(rawValue: "training") == .activity)
        #expect(CalendarMetric.allCases.allSatisfy { CalendarMetric(rawValue: $0.rawValue) == $0 })
    }

    @Test func cardsOpenTheirType() {
        #expect(CardKind.healthStatus.calendarMetric == .health)
        #expect(CardKind.wristTemperature.calendarMetric == .health)
        #expect(CardKind.recovery.calendarMetric == .recovery)
        #expect(CardKind.sleepStages.calendarMetric == .recovery)
        #expect(CardKind.steps.calendarMetric == .activity)
        #expect(CardKind.last30Days.calendarMetric == .workouts)
        #expect(CardKind.lastWorkout.calendarMetric == .workouts)
        #expect(CardKind.weeklyTraining.calendarMetric == .activity)
        for metric in CalendarMetric.allCases {
            #expect(metric.kinds.allSatisfy { $0.calendarMetric == metric }, "\(metric) sheet holds only its own cards")
        }
    }

    @Test func recoveryAndActivityRateDaysAndWorkoutsDoesnt() async {
        let model = CalendarModel(source: SampleDataSource())
        await model.load(.recovery, goals: GoalHistory())
        #expect(!model.ratings.isEmpty)
        await model.load(.activity, goals: GoalHistory())
        #expect(!model.ratings.isEmpty)
        await model.load(.workouts, goals: GoalHistory())
        #expect(model.ratings.isEmpty, "Workouts draws sports, not ratings")
        let twoSports = model.workoutDays.values.first { $0.sports.count == 2 }
        #expect(twoSports?.workouts == 2, "Sample strength days add an evening walk")
    }

    @Test func daySheetChartsEndOnTheSelectedDay() async throws {
        let day = calendar.date(byAdding: .day, value: -5, to: calendar.startOfDay(for: .now))!
        let snapshots = await CalendarModel(source: SampleDataSource()).snapshots(for: day, cards: [CardID(kind: .steps, variant: .week), CardID(kind: .recovery, variant: .week)], goals: GoalHistory())
        guard case .bars(let steps, _, _) = snapshots[.steps]?.chart else { Issue.record("Steps keeps its 7-day bars"); return }
        #expect(steps.count == 7)
        guard case .bars = snapshots[.recovery]?.chart else { Issue.record("Recovery keeps its chart"); return }
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        #expect(WeekdayLabels.symbols(count: 7, endingOn: day).last == letters[calendar.component(.weekday, from: day) - 1])
    }

    /// Stored workouts are named from their type in the current language, so a language change doesn't list a sport
    /// twice (#196).
    @Test func storedWorkoutsTakeTheCurrentLanguagesName() throws {
        let start = calendar.startOfDay(for: .now).addingTimeInterval(8 * 3600)
        let walking = try #require(WorkoutNames.rawType(symbol: "figure.walk"))
        func stored(_ id: String, name: String, symbol: String, type: Int?) -> WorkoutSummary {
            WorkoutRecord(WorkoutSummary(id: id, start: start, duration: 1800, storedName: name, symbol: symbol, energyKcal: nil,
                                         averageHeartRate: nil, activityType: type)).summary
        }
        let walk = String(localized: "Walk", comment: "Workout type name")

        let typed = stored("a", name: "Ходьба", symbol: "figure.walk.retired", type: walking)
        #expect(typed.name == walk && typed.symbol == "figure.walk", "The type names it, whatever symbol was saved")
        let older = stored("b", name: "Ходьба", symbol: "figure.walk", type: nil)
        #expect(older.name == walk && older.activityType == walking, "Saved before types were kept: from its symbol")
        let unknown = stored("c", name: "Kitesurf", symbol: "figure.kite", type: nil)
        #expect(unknown.name == "Kitesurf" && unknown.activityType == nil, "Neither known: its stored name")
        let workout = String(localized: "Workout", comment: "Workout type name")
        #expect(WorkoutNames.type(rawType: -1).name == workout && WorkoutNames.type(rawType: 99_999).name == workout,
                "A type Grada can't read is a generic workout")
        let golf = stored("d", name: "Тренировка", symbol: "figure.golf", type: 21)
        #expect(golf.name == workout && golf.symbol == WorkoutActivityType.other.symbol)

        let day = WorkoutDay.byDay([typed, older], calendar: calendar).values.first
        #expect(day?.sports.count == 1 && day?.workouts == 2)
    }

    @Test func daySheetListsThatDaysWorkouts() async throws {
        let model = CalendarModel(source: SampleDataSource())
        await model.load(.activity, goals: GoalHistory())
        let day = try #require(model.workoutDays.first { $0.value.workouts == 2 }?.key)
        let cards = model.workoutSnapshots(for: day)
        #expect(cards.map(\.comparison) == ["Strength", "Walk"], "Earliest first")
    }
}

@MainActor
struct JournalTests {
    private let context: ModelContext
    private let store: JournalStore
    private let today = Calendar.current.startOfDay(for: .now)

    init() throws {
        let container = try ModelStores.makeInMemoryContainer()
        context = container.mainContext
        store = JournalStore(container: container)
    }

    @Test func togglingMarksAndUnmarksATag() {
        store.toggle(.illness, on: today)
        #expect(store.entries(on: today)[.illness] != nil)
        store.toggle(.illness, on: today)
        #expect(store.entries(on: today).isEmpty)
    }

    @Test func amountTagsStartAtTheirInitialAmountAndCanChange() {
        store.toggle(.alcohol, on: today)
        #expect(store.entries(on: today)[.alcohol]?.amount == 1)
        store.setAmount(3, for: .alcohol, on: today)
        #expect(store.entries(on: today)[.alcohol]?.amount == 3)
        #expect(JournalTag.alcohol.label(amount: 3) == "Alcohol · 3 drinks")
        #expect(JournalTag.illness.label(amount: nil) == "Illness")
    }

    @Test func entriesOfRemovedTagsAreIgnoredButKept() throws {
        let removed = JournalEntry(day: today, tag: .meditation, amount: nil)
        removed.tagRawValue = "stress"
        context.insert(removed)
        try context.save()
        store.toggle(.illness, on: today)
        store.toggle(.illness, on: today)
        #expect(store.entries(on: today).isEmpty)
        #expect(store.entries.map(\.tag) == [nil])
        #expect(try context.fetchCount(FetchDescriptor<JournalEntry>()) == 1)
    }

    @Test func tagsBelongToTheirOwnDay() {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        store.toggle(.caffeine, on: yesterday)
        #expect(store.entries(on: today).isEmpty)
        #expect(store.entries(on: yesterday)[.caffeine] != nil)
    }

    @Test func duplicateEntriesFromSyncAreMerged() throws {
        context.insert(JournalEntry(day: today, tag: .meditation, amount: nil))
        context.insert(JournalEntry(day: today, tag: .meditation, amount: nil))
        try context.save()
        store.setAmount(10, for: .meditation, on: today)
        #expect(store.entries(on: today).count == 1)
        #expect(store.entries.count == 1)
        #expect(try context.fetchCount(FetchDescriptor<JournalEntry>()) == 1)
    }
}

/// Nothing stored but, optionally, sample data's workouts.
private struct WorkoutsOnlySource: HealthDataSource {
    let base = SampleDataSource()
    var hasWorkouts = true
    var liveHeartRate: [TimedValue] = []
    var liveFails = false
    func workouts(days: Int) async throws -> [WorkoutSummary] { hasWorkouts ? try await base.workouts(days: days) : [] }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { [] }
    func standHours(days: Int) async throws -> [DayValue] { [] }
    func overnight(days: Int) async throws -> [OvernightVitals] { [] }
    func sleepNights(days: Int) async throws -> [SleepNight] { [] }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        if liveFails { throw CancellationError() }
        return liveHeartRate.filter { interval.contains($0.date) }
    }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { [] }
    func age() async throws -> Int? { nil }
    func biologicalSex() async throws -> BiologicalSex? { nil }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
}

/// Home points to Health access and imports only while nothing has been imported (#280).
@MainActor
struct EmptyHomeTests {
    @Test func noDataUntilAnyDayIsStored() async throws {
        let empty = HomeModel(source: WorkoutsOnlySource(hasWorkouts: false))
        #expect(!empty.hasNoData, "Unknown until a reload has checked")
        await empty.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(empty.hasNoData)

        let populated = HomeModel(source: SampleDataSource())
        await populated.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(!populated.hasNoData)
    }

    /// Workouts are stored apart from days; a history of only workouts isn't empty.
    @Test func workoutsAloneAreData() async throws {
        let model = HomeModel(source: WorkoutsOnlySource())
        await model.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(!model.hasNoData)
    }

    /// Today's heart rate is read live and never stored: with nothing else, Home isn't empty, and the Heart Rate card
    /// shows it without the guide beside it.
    @Test func liveHeartRateAloneIsData() async throws {
        let now = Date.now
        let source = WorkoutsOnlySource(hasWorkouts: false,
                                        liveHeartRate: [TimedValue(date: now.addingTimeInterval(-600), value: 64)])
        #expect(try await !HomeModel.isEmpty(source, now: now))
        #expect(try await HomeModel.isEmpty(WorkoutsOnlySource(hasWorkouts: false), now: now))
        #expect(try await HomeModel.isEmpty(WorkoutsOnlySource(hasWorkouts: false, liveFails: true), now: now),
                "Denied access or an offline source has nothing to show")
    }

    /// A day whose only reading a later batch cleared keeps its row, but no reading: the guide shows, and leaves
    /// again once a reading is stored.
    @MainActor
    @Test func clearedReadingsAreNoData() async throws {
        let calendar = Calendar.current
        let container = try ModelStores.makeInMemoryContainer()
        let writer = HealthStoreWriter(modelContainer: container)
        let today = calendar.startOfDay(for: .now)
        func save(steps: Double?) async throws {
            var batch = HealthBatch(days: DateInterval(start: today, end: calendar.dayStart(byAdding: 1, to: today)))
            batch.daily = [.steps: [DayValue(day: today, value: steps)]]
            try await writer.save(batch, from: HealthSourceID.appleHealth, merging: false, calendar: calendar)
        }
        let model = HomeModel(source: StoredHealthData(container: container, calendar: calendar))

        try await save(steps: 4_200)
        await model.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(!model.hasNoData)

        try await save(steps: nil)
        #expect(try await StoredHealthData(container: container, calendar: calendar).earliestDay() != nil, "The row stays")
        await model.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(model.hasNoData)

        try await save(steps: 300)
        await model.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(!model.hasNoData)
    }
}
