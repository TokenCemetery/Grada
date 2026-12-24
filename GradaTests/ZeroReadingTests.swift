import Foundation
import SwiftData
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// A vital of 0 is a source's "no reading" (#246, #249). Read from the store, it must stay out of Health Status, the
/// calendar's colours and every baseline, as it does in Recovery (#262).
@MainActor
struct ZeroReadingTests {
    private let calendar = Calendar.current
    private let container: ModelContainer
    private let writer: HealthStoreWriter
    private let days: [Date]

    init() throws {
        container = try ModelStores.makeInMemoryContainer()
        writer = HealthStoreWriter(modelContainer: container)
        days = Calendar.current.dayStarts(20, endingOn: .now)
    }

    private func save(_ source: String, daily: [QuantityMetric: [Double?]] = [:], overnight: [OvernightVitals] = []) async throws {
        var batch = HealthBatch(days: DateInterval(start: days[0], end: calendar.dayStart(byAdding: 1, to: days.last!)))
        batch.daily = daily.mapValues { values in zip(days, values).map { DayValue(day: $0, value: $1) } }
        batch.overnight = overnight
        try await writer.save(batch, from: source, merging: false, calendar: calendar)
    }

    private var stored: StoredHealthData { StoredHealthData(container: container, calendar: calendar) }

    /// 18 days at 58–62 bpm, a 0, then 75: the 0 gets no colour, and 75 is out of the range the 0 used to widen to 23–88.
    @Test func calendarLeavesAZeroUnratedAndKeepsItOutOfTheBaseline() async throws {
        var values: [Double?] = (0..<20).map { 58 + Double($0 % 5) }
        values[18] = 0
        values[19] = 75
        try await save(HealthSourceID.appleHealth, daily: [.restingHeartRate: values])

        let series = try await SnapshotBuilder.vitalSeries(.restingHeartRate, days: 20, source: stored)
        let ratings = DayRatings.rateHealthStatus([.restingHeartRate: series], baselineDays: 14)
        #expect(series[18].value == nil)
        #expect(ratings[days[18]] == nil)
        #expect(ratings[days[19]] == .fair, "One vital out of range")
    }

    @Test func aZeroLetsTheNextSourceFillTheDay() async throws {
        try await save(HealthSourceID.appleHealth, daily: [.restingHeartRate: Array(repeating: 0, count: 20)])
        try await save(FITImport.sourceID, daily: [.restingHeartRate: Array(repeating: 57, count: 20)])
        #expect(try await stored.daily(.restingHeartRate, days: 20).allSatisfy { $0.value == 57 })
    }

    @Test func overnightZerosAreNoReading() async throws {
        try await save(HealthSourceID.appleHealth, overnight: [OvernightVitals(wakeDay: days[19], hrv: 0, heartRate: 0)])
        let night = try await stored.overnight(days: 1).last
        #expect(night?.hrv == nil)
        #expect(night?.heartRate == nil)
    }

    /// Wrist temperature is a deviation and walking asymmetry a share, so 0 is a real reading for both.
    @Test func zeroStaysAReadingWhereItCanBeOne() async throws {
        try await save(HealthSourceID.appleHealth, daily: [.wristTemperature: Array(repeating: 0, count: 20),
                                                         .walkingAsymmetry: Array(repeating: 0, count: 20),
                                                         .steps: Array(repeating: 0, count: 20)])
        for metric in [QuantityMetric.wristTemperature, .walkingAsymmetry, .steps] {
            #expect(try await stored.daily(metric, days: 20).allSatisfy { $0.value == 0 }, "\(metric)")
        }
    }

    /// FIT files with two weeks of resting heart rate, then today's only reading a 0, through the import into the
    /// Health Status card.
    @Test func zeroFromAFITFileDoesNotTurnHealthStatusYellow() async throws {
        let today = calendar.startOfDay(for: .now)
        var file = FITWriter()
        file.fileID()
        for offset in 1...15 {
            let day = calendar.dayStart(byAdding: -offset, to: today)
            file.message(211, [(253, 4, FITWriter.time(day + 9 * 3600)), (1, 1, Int64(58 + offset % 5))])
        }
        file.message(211, [(253, 4, FITWriter.time(today + 600)), (1, 1, 0)])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try file.bytes.write(to: folder.appendingPathComponent("monitor.fit"))
        let timeline = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: timeline) }
        let importer = HealthImporter(sources: [], fitFiles: FITFileSource(timelineURL: timeline, deviceLabel: FITImport.deviceLabel), container: container)
        _ = try await importer.importFiles([folder])

        let card = try await SnapshotBuilder(source: StoredHealthData(container: container)).healthStatus()
        #expect(card.rating == .good)
        #expect(card.value == "All in range")
    }
}
