import Foundation
import HealthKit
import SwiftData
import Testing
@testable import GradaData
@testable import GradaDomain

/// Apple Health's original samples, and the results made from them (#339).
struct AppleHealthStoreTests {
    private let store: AppleHealthStore
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let today: Date
    private var now: Date { today + 20 * 3600 }

    init() throws {
        store = AppleHealthStore(modelContainer: try ModelContainer(for: Schema(AppleHealthStore.models),
                                                                    configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_794_787_200))
    }

    private func day(_ offset: Int) -> Date { calendar.dayStart(byAdding: offset, to: today) }
    private func span(_ first: Int, _ last: Int) -> DateInterval { DateInterval(start: day(first), end: day(last + 1)) }

    private func sample(_ value: Double, at start: Date, minutes: Double = 0, app: String = "watch", device: AppleDevice? = nil,
                        metadata: Data? = nil) -> AppleSample {
        AppleSample(uuid: UUID(), start: start, end: start + minutes * 60, value: value, app: AppleApp(id: app, name: app), device: device, metadata: metadata)
    }

    private func sleep(_ stage: HKCategoryValueSleepAnalysis, from start: Date, hours: Double, app: String = "watch") -> AppleSample {
        sample(Double(stage.rawValue), at: start, minutes: hours * 60, app: app)
    }

    private func add(_ samples: [AppleSample], _ type: AppleType, deleting deleted: [UUID] = [], anchor: Data? = nil) async throws {
        try await store.apply(type: type, added: samples, deleted: deleted, anchor: anchor, calendar: calendar, now: now)
    }

    private func results(_ days: DateInterval) async throws -> HealthBatch {
        try await store.results(for: ResultDays(days: days, timeZone: calendar.timeZone), calendar: calendar)
    }

    /// Builds everything pending, as the importer does. Returns the days built.
    @discardableResult
    private func buildPending() async throws -> [DateInterval] {
        let runs = try await store.pendingResults(in: nil, calendar: calendar)
        for run in runs { try await store.resultsSaved(try await store.results(for: run, calendar: calendar), calendar: calendar) }
        return runs.map(\.days)
    }

    private func totals(_ steps: [Int: Double]) -> AppleHealthStore.Totals {
        var totals = AppleHealthStore.Totals()
        for (offset, value) in steps { totals.values[DayKey.make(day(offset), calendar: calendar)] = ["steps": value] }
        return totals
    }

    @Test func samplesKeepEverythingHealthKitGave() async throws {
        let device = AppleDevice(name: "Watch", manufacturer: "Apple", model: "Watch", hardware: "Watch7,1", localID: "x")
        let samples = [sample(61.5, at: day(0) + 60, device: device, metadata: Data([1, 2, 3])), sample(70, at: day(0) + 120, app: "band")]
        try await add(samples.reversed(), .heartRate)
        #expect(try await store.samples(.heartRate, from: day(0), to: day(1)) == samples)
    }

    @Test func theSameSamplesAgainChangeNothing() async throws {
        let samples = (0..<5).map { sample(50 + Double($0), at: day(-$0) + 3600) }
        try await add(samples, .quantity(.restingHeartRate), anchor: Data([1]))
        #expect(try await !buildPending().isEmpty)
        try await add(samples, .quantity(.restingHeartRate), anchor: Data([2]))
        try await store.replace(type: .quantity(.restingHeartRate), in: span(-10, 0), with: samples, calendar: calendar, now: now)
        #expect(try await buildPending().isEmpty)
        #expect(try await store.anchor(of: AppleType.quantity(.restingHeartRate).id) == Data([2]))
    }

    @Test func reportedDeletionLeavesDataAndResults() async throws {
        let kept = sample(50, at: day(-1) + 3600), deleted = sample(90, at: day(-1) + 7200)
        try await add([kept, deleted], .quantity(.restingHeartRate))
        #expect(try await results(span(-1, -1)).daily[.restingHeartRate]?.map(\.value) == [70])
        try await buildPending()
        try await add([], .quantity(.restingHeartRate), deleting: [deleted.uuid, UUID()])
        #expect(try await buildPending() == [span(-1, 0)])
        #expect(try await results(span(-1, -1)).daily[.restingHeartRate]?.map(\.value) == [50])
    }

    /// HealthKit drops its record of a deletion after a while; reading the month again finds it.
    @Test func forgottenDeletionIsFoundByReadingAgain() async throws {
        let kept = sample(50, at: day(-3) + 3600), deleted = sample(90, at: day(-2) + 3600), outside = sample(60, at: day(-9))
        try await add([kept, deleted, outside], .quantity(.restingHeartRate))
        try await buildPending()
        try await store.replace(type: .quantity(.restingHeartRate), in: span(-5, 0), with: [kept], calendar: calendar, now: now)
        #expect(try await store.samples(.quantity(.restingHeartRate), from: day(-20), to: day(1)) == [outside, kept])
        #expect(try await buildPending() == [span(-2, 0)])
    }

    @Test func readingNothingDeletesNothing() async throws {
        let steps = AppleType.quantity(.steps)
        try await add([sample(100, at: day(-1) + 3600)], steps)
        try await store.saveTotals(totals([-1: 100]), in: span(-2, 0), calendar: calendar)
        try await store.replace(type: steps, in: span(-5, 0), with: [], calendar: calendar, now: now)
        try await store.saveTotals(AppleHealthStore.Totals(), in: span(-2, 0), calendar: calendar)
        #expect(try await results(span(-1, -1)).daily[.steps]?.map(\.value) == [100])
    }

    /// Reading nothing while HealthKit still returns the type elsewhere means the samples are gone.
    @Test func readingNothingWithAccessDeletes() async throws {
        let weight = AppleType.quantity(.bodyMass), kept = sample(80, at: day(-2))
        try await add([sample(800, at: day(-40)), kept], weight)
        try await store.replace(type: weight, in: span(-45, -35), with: [], canRead: true, calendar: calendar, now: now)
        #expect(try await store.samples(weight, from: day(-60), to: day(1)) == [kept])
        let run = AppleWorkoutData(uuid: UUID().uuidString, start: day(-40), end: day(-40) + 60, duration: 60, activityType: 37, app: AppleApp(id: "a", name: "a"))
        try await store.applyWorkouts(added: [run], deleted: [], anchor: nil, calendar: calendar, now: now)
        try await store.replaceWorkouts(in: span(-45, -35), with: [], calendar: calendar, now: now)
        #expect(try await store.hasWorkouts(in: span(-45, -35)))
        try await store.replaceWorkouts(in: span(-45, -35), with: [], canRead: true, calendar: calendar, now: now)
        #expect(try await !store.hasWorkouts(in: span(-45, -35)))
    }

    /// The days around still have samples, some in the same UTC day.
    @Test(arguments: ["UTC", "Europe/Moscow", "America/New_York"]) func aDeletedDaysTotalGoes(zone: String) async throws {
        let calendar = calendar.inTimeZone(TimeZone(identifier: zone)!), steps = AppleType.quantity(.steps)
        let start = calendar.dayStart(byAdding: -10, to: today), key = DayKey.make(start, calendar: calendar)
        let only = DateInterval(start: start, end: calendar.dayStart(byAdding: 1, to: start))
        let wrong = sample(9_000, at: start + 12 * 3600)
        let around = [-1, 1].map { sample(100, at: calendar.dayStart(byAdding: $0, to: start) + 12 * 3600) }
        try await store.apply(type: steps, added: [wrong] + around, deleted: [], anchor: nil, calendar: calendar, now: now)
        var totals = AppleHealthStore.Totals()
        totals.values[key] = ["steps": 9_000]
        try await store.saveTotals(totals, in: only, calendar: calendar)
        try await store.apply(type: steps, added: [], deleted: [wrong.uuid], anchor: nil, calendar: calendar, now: now)
        try await store.saveTotals(AppleHealthStore.Totals(), in: only, calendar: calendar)
        #expect(try await store.results(for: ResultDays(days: only, timeZone: calendar.timeZone), calendar: calendar).daily[.steps] == nil)
    }

    /// Days in two time zones leave hours between them after a flight west, and share some after one east.
    @Test(arguments: [("Europe/Moscow", "America/New_York"), ("America/New_York", "Europe/Moscow")])
    func aWorkoutBetweenTimeZonesShowsOnce(from: String, to: String) async throws {
        let before = calendar.inTimeZone(TimeZone(identifier: from)!), after = calendar.inTimeZone(TimeZone(identifier: to)!)
        for (key, calendar) in [("2026-11-10", before), ("2026-11-11", after)] {
            let start = try #require(DayKey.date(key, calendar: calendar))
            var totals = AppleHealthStore.Totals()
            totals.values[key] = ["steps": 5]
            try await store.saveTotals(totals, in: DateInterval(start: start, end: calendar.dayStart(byAdding: 1, to: start)), calendar: calendar)
        }
        // 04:00 UTC: 07:00 in Moscow on the 11th, 23:00 in New York on the 10th.
        let start = try #require(DayKey.date("2026-11-11", calendar: calendar)) + 4 * 3600
        let run = AppleWorkoutData(uuid: UUID().uuidString, start: start, end: start + 1800, duration: 1800, activityType: 37, app: AppleApp(id: "a", name: "a"))
        try await store.applyWorkouts(added: [run], deleted: [], anchor: nil, calendar: after, now: start + 86_400)

        let container = try await ModelStores.makeInMemoryContainer()
        let writer = HealthStoreWriter(modelContainer: container)
        func build() async throws -> [String] {
            for days in try await store.pendingResults(in: nil, calendar: after) {
                let batch = try await store.results(for: days, calendar: after)
                try await writer.save(batch, from: "appleHealth", calendar: after)
                try await store.resultsSaved(batch, calendar: after)
            }
            return try ModelContext(container).fetch(FetchDescriptor<WorkoutRecord>()).map(\.healthID)
        }
        #expect(try await build() == [run.uuid])
        _ = try await writer.removeResults(of: "appleHealth")
        try await store.prepareResults(missing: true, calendar: after)
        #expect(try await build() == [run.uuid], "Rebuilt")
        try await store.applyWorkouts(added: [], deleted: [UUID(uuidString: run.uuid)!], anchor: nil, calendar: after, now: start + 86_400)
        #expect(try await build().isEmpty, "Deleted")
    }

    @Test func aLateSampleAsksForItsDaysTotalAgain() async throws {
        try await add([sample(100, at: day(-40) + 3600)], .quantity(.steps))
        #expect(try await store.staleTotals(outside: span(-2, 0), calendar: calendar) == [span(-40, -40)])
        try await store.saveTotals(totals([-40: 100]), in: span(-40, -40), calendar: calendar)
        #expect(try await store.staleTotals(outside: span(-2, 0), calendar: calendar).isEmpty)
    }

    /// Days changed while their results were being made stay pending.
    @Test func changesDuringABuildStayPending() async throws {
        try await add([sample(50, at: day(0) + 3600)], .quantity(.restingHeartRate))
        let run = try #require(try await store.pendingResults(in: nil, calendar: calendar).first)
        let built = try await store.results(for: run, calendar: calendar)
        try await add([sample(60, at: day(0) + 7200)], .quantity(.restingHeartRate))
        try await store.resultsSaved(built, calendar: calendar)
        #expect(try await store.pendingResults(in: nil, calendar: calendar).map(\.days) == [span(0, 0)])
    }

    @Test func aNewVersionOrLostResultsAskForEveryDay() async throws {
        try await store.prepareResults(missing: true, calendar: calendar)
        #expect(try await buildPending().isEmpty, "Nothing stored")
        try await add([sample(50, at: day(-3) + 3600)], .heartRate)
        try await buildPending()
        try await store.prepareResults(missing: false, calendar: calendar)
        #expect(try await store.pendingResults(in: nil, calendar: calendar).isEmpty)
        try await store.prepareResults(missing: true, calendar: calendar)
        #expect(try await store.pendingResults(in: nil, calendar: calendar).map(\.days) == [span(-4, -2)])
    }

    /// Each day read on its own gives what one read of all gives.
    @Test func resultsDontDependOnTheDaysReadTogether() async throws {
        // Two apps take turns in resting heart rate, HRV, sleep and heart rate over 80 days.
        var resting: [AppleSample] = [], hrv: [AppleSample] = [], nights: [AppleSample] = [], heartRate: [AppleSample] = []
        for offset in -79...0 {
            let app = offset < -40 ? "a" : "b", other = app == "a" ? "b" : "a"
            resting.append(sample(50 + Double(offset % 7), at: day(offset) + 3600, app: app))
            if offset % 3 == 0 { resting.append(sample(70, at: day(offset) + 7200, app: other)) }
            hrv.append(sample(40 + Double(offset % 5), at: day(offset) + 2 * 3600, app: offset % 4 == 0 ? other : app))
            nights.append(sleep(.asleepCore, from: day(offset) - 3600, hours: 8, app: app))
            nights.append(sleep(.asleepUnspecified, from: day(offset) - 7200, hours: 10, app: other))
            for hour in 0..<8 { heartRate.append(sample(48 + Double((offset * hour) % 9), at: day(offset) - 3000 + Double(hour) * 3600, app: hour % 3 == 0 ? other : app)) }
        }
        try await add(resting, .quantity(.restingHeartRate))
        try await add(hrv, .quantity(.hrv))
        try await add(nights, .sleep)
        try await add(heartRate, .heartRate)
        let whole = try await results(span(-79, 0))
        #expect(whole.sleepNights.count == 80 && whole.overnight.compactMap(\.hrv).count > 40)
        for offset in -79...0 {
            let one = try await results(span(offset, offset))
            func mine<Value>(_ values: [Value], _ key: KeyPath<Value, Date>) -> [Value] { values.filter { $0[keyPath: key] == day(offset) } }
            #expect(one.daily[.restingHeartRate] == mine(whole.daily[.restingHeartRate]!, \.day))
            #expect(one.daily[.hrv] == mine(whole.daily[.hrv]!, \.day))
            #expect(one.sleepNights == mine(whole.sleepNights, \.wakeDay))
            #expect(one.sleepSessions == mine(whole.sleepSessions, \.wakeDay))
            #expect(one.overnight == mine(whole.overnight, \.wakeDay))
            #expect(one.origins.compactMapValues { $0[day(offset)] } == whole.origins.compactMapValues { $0[day(offset)] })
        }
    }

    /// A reading decides which app is preferred for the days after it, so those are made again too.
    @Test func aLateReadingUpdatesTheDaysItDecides() async throws {
        let type = AppleType.quantity(.restingHeartRate)
        try await add([sample(50, at: day(-5) + 60, app: "b"), sample(60, at: day(-5) + 60, app: "a")], type)
        try await buildPending()
        #expect(try await results(span(-5, -5)).daily[.restingHeartRate]?.map(\.value) == [60])
        try await add([sample(51, at: day(-6) + 60, app: "b")], type)
        #expect(try await buildPending() == [span(-6, 0)])
        #expect(try await results(span(-5, -5)).daily[.restingHeartRate]?.map(\.value) == [50])
    }

    @Test func stepsAreHealthKitsTotalWithOrWithoutDevices() async throws {
        let steps = AppleType.quantity(.steps)
        try await add([sample(1000, at: day(0) + 3600, app: "iPhone"), sample(1100, at: day(0) + 3600, app: "Watch", device: AppleDevice(name: "Watch")),
                       sample(1050, at: day(0) + 3600, app: "Garmin")], steps)
        try await store.saveTotals(totals([0: 1100]), in: span(0, 0), calendar: calendar)
        let results = try await results(span(0, 0))
        #expect(results.daily[.steps] == [DayValue(day: day(0), value: 1100)])
    }

    @Test func bloodPressureKeepsPairsTogether() async throws {
        let morning = day(0) + 8 * 3600, evening = day(0) + 20 * 3600
        try await add([sample(120, at: morning, app: "cuff"), sample(150, at: evening, app: "cuff"), sample(180, at: evening, app: "other")],
                      .quantity(.bloodPressureSystolic))
        try await add([sample(80, at: morning, app: "cuff")], .quantity(.bloodPressureDiastolic))
        let results = try await results(span(0, 0))
        #expect(results.daily[.bloodPressureSystolic]?.map(\.value) == [120])
        #expect(results.daily[.bloodPressureDiastolic]?.map(\.value) == [80])
    }

    @Test func percentagesAndBodyMeasurementsAreInDisplayUnits() async throws {
        try await add([sample(0.95, at: day(0) + 60), sample(0.97, at: day(0) + 120)], .quantity(.oxygenSaturation))
        try await add([sample(80, at: day(0) + 60), sample(79, at: day(0) + 7200)], .quantity(.bodyMass))
        let results = try await results(span(0, 0))
        #expect(abs((results.daily[.oxygenSaturation]?.first?.value ?? 0) - 96) < 1e-9)
        #expect(results.daily[.bodyMass]?.map(\.value) == [79])
    }

    /// A day keeps the time zone it was read in, wherever the phone is when results are made again.
    @Test func daysKeepTheirTimeZone() async throws {
        let tokyo = calendar.inTimeZone(TimeZone(identifier: "Asia/Tokyo")!)
        let start = tokyo.startOfDay(for: today)
        let key = DayKey.make(start, calendar: tokyo)
        var totals = AppleHealthStore.Totals()
        totals.values[key] = ["steps": 5]
        try await store.saveTotals(totals, in: DateInterval(start: start, end: tokyo.dayStart(byAdding: 1, to: start)), calendar: tokyo)
        let run = try #require(try await store.pendingResults(in: nil, calendar: calendar).first)
        #expect(run.timeZone == tokyo.timeZone)
        #expect(run.days.start == start)
        #expect(try await store.results(for: run, calendar: calendar).daily[.steps] == [DayValue(day: start, value: 5)])
    }

    @Test func workoutsAreKeptWholeAndFollowTheirSource() async throws {
        func workout(_ id: UUID, _ start: Date) -> AppleWorkoutData {
            AppleWorkoutData(uuid: id.uuidString, start: start, end: start + 1800, duration: 1700, activityType: 37, energyKcal: 200, averageHeartRate: 140,
                             maxHeartRate: 170, distance: 5000, app: AppleApp(id: "strava", name: "Strava", version: "1", productType: "iPhone"),
                             deviceName: "Watch", deviceModel: "W", metadata: Data([1]))
        }
        // Two apps' copies of one run both stay; screens show one.
        let run = workout(UUID(), day(-1) + 3600), copy = workout(UUID(), day(-1) + 3660)
        try await store.applyWorkouts(added: [run, copy], deleted: [], anchor: nil, calendar: calendar, now: now)
        #expect(try await store.workouts(from: day(-2), to: day(1)) == [copy, run])
        #expect(try await results(span(-1, -1)).workouts.map(\.origin) == ["Strava · Watch", "Strava · Watch"])
        try await buildPending()
        try await store.replaceWorkouts(in: span(-5, 0), with: [run], calendar: calendar, now: now)
        #expect(try await buildPending() == [span(-1, -1)])
        #expect(try await results(span(-1, -1)).workouts.map(\.id) == [run.uuid])
    }

    @Test func standHoursOfTwoWatchesCountOnce() async throws {
        let stood = Double(HKCategoryValueAppleStandHour.stood.rawValue), idle = Double(HKCategoryValueAppleStandHour.idle.rawValue)
        try await add([sample(stood, at: day(0) + 3600), sample(stood, at: day(0) + 3600, app: "old"), sample(idle, at: day(0) + 7200)], .standHour)
        #expect(try await results(span(-1, 0)).standHours == [DayValue(day: day(0), value: 1)])
    }
}
