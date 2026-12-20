import Foundation
import SwiftData
import Testing
@testable import Grada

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

    /// A night's HRV and heart rate come from one device, the one Data Source names for them, whatever the heart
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
            context.insert(WorkoutRecord(WorkoutSummary(id: "\(source)-run", start: start, duration: 1_800, name: "Run",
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
        let container = try ModelContainer(for: DaySummary.self, WorkoutRecord.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let data = StoredHealthData(container: container, sources: [first, second], defaults: defaults)
        let interval = DateInterval(start: Calendar.current.startOfDay(for: .now), duration: 3_600)
        #expect(try await data.heartRate(in: interval).map(\.value) == [1])
        SourcePriority.set(["second", "first"], for: .heartRate, defaults: defaults)
        #expect(try await data.heartRate(in: interval).map(\.value) == [2])
    }

    /// Rows by day offset from today and source, each with that resting heart rate, sleeping heart rate one lower,
    /// and for "first" and others: steps of 1,000 and 2,000, overnight HRV of 40 and 45, and 7 and 8 hours asleep
    /// from `bedtime(_:)`.
    private func stored(_ days: [(offset: Int, bySource: [String: Double])]) throws -> StoredHealthData {
        let container = try ModelContainer(for: DaySummary.self, WorkoutRecord.self,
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
