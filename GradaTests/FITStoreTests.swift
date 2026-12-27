import Foundation
import SwiftData
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// The original FIT files, and the results made from them (#339).
@MainActor
struct FITStoreTests {
    private let files: ModelContainer
    private let results: ModelContainer
    private let importer: HealthImporter
    private let folder: URL
    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: .now) }

    init() throws {
        files = try ModelStores.makeInMemoryContainer(for: .fit)
        results = try ModelStores.makeInMemoryContainer()
        importer = HealthImporter(sources: [], fitFiles: FITFileSource(container: files, deviceLabel: FITImport.deviceLabel), container: results)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func write(_ data: Data, _ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func levels(_ levels: [(Date, Int64)]) -> Data {
        var writer = FITWriter()
        writer.fileID()
        for (time, level) in levels { writer.message(275, [(253, 4, FITWriter.time(time)), (0, 1, level)]) }
        return writer.bytes
    }

    @Test func filesAreKeptUnchangedAndOnce() async throws {
        let run = FITImportTests.activity(start: today - 3600)
        let broken = Data("not a FIT file".utf8)
        let first = try await importer.importFiles([write(run, "run.fit"), write(broken, "broken.fit")])
        #expect(first.failures.map(\.file) == ["broken.fit"])
        let revision = importer.revision
        _ = try await importer.importFiles([write(run, "copy.fit")])
        #expect(importer.revision == revision, "Nothing new")
        let stored = try ModelContext(files).fetch(FetchDescriptor<FITFile>())
        #expect(stored.map(\.data) == [run])
        #expect(stored.map(\.name) == ["run.fit"])
    }

    /// Results come back from the files, without the user picking them again.
    @Test func resultsAreRebuiltFromTheFiles() async throws {
        let bed = today - 3600
        let night = try write(levels([(bed, 2), (bed + 3 * 3600, 3), (bed + 7 * 3600, 1)]), "night.fit")
        let nap = try write(levels([(today - 10 * 3600, 2), (today - 9 * 3600, 1)]), "nap.fit")
        let hrv = try write(FITImportTests.hrv([(today + 3600, 50)]), "hrv.fit")
        // A night's sleep and HRV arrive in separate imports.
        for file in [night, nap, hrv] { _ = try await importer.importFiles([file]) }
        let stored = StoredHealthData(container: results, sources: importer.liveSources)
        let window = DateInterval(start: today - 86_400, end: today + 86_400)
        func read() async throws -> ([SleepPeriod], [SleepNight], [OvernightVitals]) {
            (try await stored.sleepPeriods(in: window), try await stored.sleepNights(days: 2), try await stored.overnight(days: 2))
        }
        let before = try await read()
        #expect(before.0.map(\.stage) == [.core, .core, .deep], "The nap is a sleep of its own")
        #expect(before.2.last?.hrv == 50 && before.2.last?.bedtime == bed)

        _ = try await importer.withWriter { try await $0.removeResults(of: FITImport.sourceID) }
        #expect(try await read().0.isEmpty)
        await importer.rebuildResults()
        let after = try await read()
        #expect(after.0 == before.0 && after.1 == before.1 && after.2 == before.2)
    }

    /// One workout through Apple Health, Garmin and a file shows once, in the user's order, and each keeps its record.
    @Test func aWorkoutFromThreeSourcesShowsOnce() async throws {
        let start = today - 7200
        _ = try await importer.importFiles([write(FITImportTests.activity(start: start), "run.fit")])
        for (source, offset, type) in [(HealthSourceID.appleHealth, 20.0, 37), (GarminSource.sourceID, 0, 52)] {
            let day = calendar.startOfDay(for: start)
            try await importer.save(HealthBatch(days: DateInterval(start: day, end: calendar.dayStart(byAdding: 1, to: day)), workouts: [
                WorkoutSummary(id: source, start: start + offset, duration: 1790, symbol: "figure.run", energyKcal: nil, averageHeartRate: nil, activityType: type),
            ]), from: source)
        }
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let stored = StoredHealthData(container: results, sources: [Listed(HealthSourceID.appleHealth), Listed(GarminSource.sourceID)] + importer.liveSources,
                                      defaults: defaults)
        #expect(try await stored.workouts(days: 2).map(\.source) == [HealthSourceID.appleHealth])
        SourcePriority.set([FITImport.sourceID, GarminSource.sourceID], for: .workouts, defaults: defaults)
        #expect(try await stored.workouts(days: 2).map(\.source) == [FITImport.sourceID], "Without a new import")
        #expect(try ModelContext(results).fetchCount(FetchDescriptor<WorkoutRecord>()) == 3)
    }

    private final class Listed: LiveHealthSource {
        let id: String
        init(_ id: String) { self.id = id }
    }
}
