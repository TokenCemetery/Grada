import Foundation
import SwiftData
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// The user's order of sources per group (#277).
struct SourcePriorityTests {
    private let defaults = UserDefaults(suiteName: "SourcePriorityTests.\(UUID().uuidString)")!

    @Test func unsetGroupsKeepTheListedOrder() {
        #expect(SourcePriority.order(.sleep, of: ["a", "b", "c"], defaults: defaults) == ["a", "b", "c"])
    }

    /// A source added after the user ranked comes last; one that's gone is skipped.
    @Test func unrankedSourcesComeLastAndMissingOnesAreSkipped() {
        SourcePriority.set(["gone", "c", "a"], for: .sleep, defaults: defaults)
        #expect(SourcePriority.order(.sleep, of: ["a", "b", "c"], defaults: defaults) == ["c", "a", "b"])
        #expect(SourcePriority.order(.activity, of: ["a", "b", "c"], defaults: defaults) == ["a", "b", "c"])
    }

    @Test func everyKindHasAGroup() {
        #expect(SourceGroup(DataKind.overnightHRV) == .overnightVitals)
        #expect(SourceGroup(QuantityMetric.restingHeartRate) == .heartRate)
        #expect(SourceGroup(QuantityMetric.vo2Max) == .workouts)
        #expect(SourceGroup(QuantityMetric.bloodPressureSystolic) == .body)
        #expect(Set(DataKind.allCases.map(SourceGroup.init)) == Set(SourceGroup.allCases))
    }

    /// Without a saved order, the first listed source wins each day and the next fills the day it lacks.
    @Test func defaultOrderPrefersTheFirstSourceAndFillsGaps() async throws {
        let data = try stored([(-1, ["first": 50, "second": 60]), (0, ["second": 61])])
        #expect(try await data.daily(.restingHeartRate, days: 2).map(\.value) == [50, 61])
    }

    /// Heart rate from the second source, steps still from the first, in the same store.
    @Test func groupsFollowTheirOwnOrder() async throws {
        let data = try stored([(0, ["first": 50, "second": 60])])
        SourcePriority.set(["second", "first"], for: .heartRate, defaults: defaults)
        #expect(try await data.daily(.restingHeartRate, days: 1).last?.value == 60)
        #expect(try await data.daily(.steps, days: 1).last?.value == 1_000)
        #expect(try await data.overnight(days: 1).last?.hrv == 40)
    }

    /// A night's HRV and heart rate come from one device, the one Data by Type names for them, whatever the heart
    /// rate order.
    @Test func nightHeartRateFollowsTheOvernightVitalsOrder() async throws {
        let data = try stored([(0, ["first": 50, "second": 60])])
        SourcePriority.set(["second", "first"], for: .heartRate, defaults: defaults)
        #expect(try await data.overnight(days: 1).last?.heartRate == 49)
        SourcePriority.set(["second", "first"], for: .overnightVitals, defaults: defaults)
        let night = try await data.overnight(days: 1).last
        #expect(night?.hrv == 45)
        #expect(night?.heartRate == 59)
    }

    /// Of two sources' nights, sleep and its bed and wake time come whole from the first in the sleep order.
    @Test func sleepFollowsTheSleepOrder() async throws {
        let data = try stored([(0, ["first": 50, "second": 60])])
        #expect(try await data.sleepNights(days: 1).last?.asleep == 7 * 3_600)
        #expect(try await data.overnight(days: 1).last?.bedtime == bedtime("first"))
        SourcePriority.set(["second", "first"], for: .sleep, defaults: defaults)
        #expect(try await data.sleepNights(days: 1).last?.asleep == 8 * 3_600)
        #expect(try await data.overnight(days: 1).last?.bedtime == bedtime("second"))
    }

    /// Of one workout recorded by two sources, the copy kept is the first in the workouts order.
    @Test func duplicateWorkoutsKeepTheWorkoutsOrder() async throws {
        let data = try stored([(0, ["first": 50, "second": 60])])
        let start = Calendar.current.startOfDay(for: .now).addingTimeInterval(8 * 3_600)
        let context = ModelContext(data.container)
        for source in ["first", "second"] {
            context.insert(WorkoutRecord(WorkoutSummary(id: "\(source)-run", start: start, duration: 1_800, storedName: "Run",
                                                        symbol: "figure.run", energyKcal: nil, averageHeartRate: nil,
                                                        source: source)))
        }
        try context.save()
        #expect(try await data.workouts(days: 1).map(\.source) == ["first"])
        SourcePriority.set(["second", "first"], for: .workouts, defaults: defaults)
        #expect(try await data.workouts(days: 1).map(\.source) == ["second"])
    }

    @Test func originsFollowTheGroupOrder() async throws {
        let data = try stored([(0, ["first": 50, "second": 60])])
        #expect(try await data.origins()[.restingHeartRate]?.map(\.name) == ["first device"])
        SourcePriority.set(["second", "first"], for: .heartRate, defaults: defaults)
        #expect(try await data.origins()[.restingHeartRate]?.map(\.name) == ["second device"])
    }

    /// Live intraday heart rate follows the heart rate order too.
    @Test func liveHeartRateFollowsTheGroupOrder() async throws {
        let first = LiveSource(id: "first", heartRate: 1)
        let second = LiveSource(id: "second", heartRate: 2)
        let container = try ModelContainer(for: DaySummary.self, SleepSession.self, WorkoutRecord.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let data = StoredHealthData(container: container, sources: [first, second], defaults: defaults)
        let interval = DateInterval(start: Calendar.current.startOfDay(for: .now), duration: 3_600)
        #expect(try await data.heartRate(in: interval).map(\.value) == [1])
        SourcePriority.set(["second", "first"], for: .heartRate, defaults: defaults)
        #expect(try await data.heartRate(in: interval).map(\.value) == [2])
    }

    /// The issue's case (#286): "first" has HRV on alternating nights but not last night, "second" every night. The
    /// shown night and the baseline name the source each night's HRV actually came from, by the order in force.
    @Test func hrvSourcesFollowTheNightsUsed() async throws {
        let nights = SnapshotBuilder.baselineNights + 1
        let data = try stored((0..<nights).map { index in
            let offset = index - (nights - 1)
            let first = offset != 0 && index.isMultiple(of: 2)
            return (offset, first ? ["first": 50, "second": 60] : ["second": 60])
        }, overnightOrigins: true)
        let sources = try await data.overnightHRVSources(days: nights)
        let used = try await data.overnight(days: nights)
        #expect(sources.count == nights)
        // Each night's source is the row whose HRV `overnight` returned: 40 from "first", 45 from "second".
        #expect(zip(sources, used).allSatisfy { ($0?.connection == "first") == ($1.hrv == 40) })

        let summary = try #require(HRVSourceSummary.make(sources))
        let second = NightSource(connection: "second", origins: ["second watch"])
        let first = NightSource(connection: "first", origins: ["first watch"])
        #expect(summary.shown == second, "Last night only the second source has HRV")
        #expect(summary.baseline == [.init(source: second, nights: 15), .init(source: first, nights: 15)])
        #expect(summary.missingNights == 0 && summary.baselineNights == 30)
        #expect(HRVSourceSummary.label(second, names: ["second": "Garmin Connect"]) == "second watch · Garmin Connect")

        SourcePriority.set(["second", "first"], for: .overnightVitals, defaults: defaults)
        let reordered = try #require(HRVSourceSummary.make(try await data.overnightHRVSources(days: nights)))
        #expect(reordered.shown == second)
        #expect(reordered.baseline == [.init(source: second, nights: 30)])
    }

    /// Until last night has data the cards show the one before; the summary follows them (#286).
    @Test func hrvSourcesFollowTheCardsNight() {
        let a = NightSource(connection: "a", origins: [])
        let nights: [NightSource?] = [a, a, a, nil]
        let previous = HRVSourceSummary.make(nights, showsPreviousNight: true, baselineNights: 2)
        #expect(previous?.shown == a && previous?.baselineNights == 2 && previous?.missingNights == 0)
        let today = HRVSourceSummary.make(nights, showsPreviousNight: false, baselineNights: 2)
        #expect(today?.shown == nil && today?.baselineNights == 2)
    }

    @MainActor
    @Test func cardsShowLastNightWhenItHasData() async throws {
        let builder = SnapshotBuilder(source: SampleDataSource())
        #expect(try await !builder.showsPreviousNight(.healthStatus))
        #expect(try await !builder.showsPreviousNight(.recovery))
    }

    /// One source with gaps: the gaps are counted apart, never as readings, and a night without HRV says so.
    @Test func hrvSourcesCountGapsApart() async throws {
        let data = try stored([(-3, ["first": 50]), (-1, ["first": 50])], overnightOrigins: true)
        let summary = try #require(HRVSourceSummary.make(try await data.overnightHRVSources(days: 4)))
        #expect(summary.shown == nil)
        #expect(summary.baseline == [.init(source: NightSource(connection: "first", origins: ["first watch"]), nights: 2)])
        #expect(summary.missingNights == 1 && summary.baselineNights == 3)
        #expect(HRVSourceSummary.make([nil, nil]) == nil, "Nothing to say without any reading")
        #expect(try await SampleDataSource().overnightHRVSources(days: 31).isEmpty, "Unknown, not empty nights")
    }

    /// Rows by day offset from today and source, each with that resting heart rate, sleeping heart rate one lower,
    /// and for "first" and others: steps of 1,000 and 2,000, overnight HRV of 40 and 45, and 7 and 8 hours asleep
    /// from `bedtime(_:)`.
    private func stored(_ days: [(offset: Int, bySource: [String: Double])],
                        overnightOrigins: Bool = false) throws -> StoredHealthData {
        let container = try ModelContainer(for: DaySummary.self, SleepSession.self, WorkoutRecord.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let calendar = Calendar.current
        for (offset, bySource) in days {
            let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: .now))!
            for (source, heartRate) in bySource {
                let row = DaySummary(day: day, dayKey: DayKey.make(day, calendar: calendar), source: source)
                row.restingHeartRate = heartRate
                row.sleepingHeartRate = heartRate - 1
                row.steps = source == "first" ? 1_000 : 2_000
                row.overnightHRV = source == "first" ? 40 : 45
                row.sleepUnspecified = (source == "first" ? 7 : 8) * 3_600
                row.bedtime = bedtime(source)
                row.origins = [DataKind.restingHeartRate.rawValue: ["\(source) device"]]
                if overnightOrigins { row.origins[DataKind.overnightHRV.rawValue] = ["\(source) watch"] }
                context.insert(row)
            }
        }
        try context.save()
        return StoredHealthData(container: container, sources: [LiveSource(id: "first"), LiveSource(id: "second")],
                                defaults: defaults)
    }

    /// Today's bedtime for `source`: 23:00 the night before for "first", 22:00 for others.
    private func bedtime(_ source: String) -> Date {
        Calendar.current.startOfDay(for: .now).addingTimeInterval(source == "first" ? -3_600 : -7_200)
    }
}

/// A live source with one heart rate reading at the start of each interval asked for.
private final class LiveSource: LiveHealthSource {
    let id: String
    let heartRateValue: Double?
    nonisolated init(id: String, heartRate: Double? = nil) {
        self.id = id
        heartRateValue = heartRate
    }

    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        heartRateValue.map { [TimedValue(date: interval.start, value: $0)] } ?? []
    }
}
