import Foundation
import SwiftData
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// Measures an import of the real Apple Health data of the device the tests run on (#339), and checks that results made
/// again from stored data are the same. Never writes to Apple Health or to the app's own stores: everything goes to a
/// temporary folder, deleted at the end. Prints only counts, sizes and times. Skipped on the simulator.
#if targetEnvironment(simulator)
private let onDevice = false
#else
private let onDevice = true
#endif

@MainActor
@Suite(.enabled(if: onDevice), .serialized)
struct DeviceImportProbeTests {
    @Test(.timeLimit(.minutes(15))) func importsAndRebuildsTheRealHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ImportProbe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = HealthKitReader(container: try ModelStores.makeContainer(for: .appleHealth, in: directory))
        guard !(await reader.needsAuthorizationSheet()) else { print("DEVICE skipped"); return }
        let results = try ModelContainer(for: Schema(ModelStores.healthModels), configurations:
            ModelConfiguration(schema: Schema(ModelStores.healthModels), url: directory.appending(path: "Results.store"), cloudKitDatabase: .none))
        let importer = HealthImporter(sources: [reader], fitFiles: try .inMemory(), container: results)

        let clock = ContinuousClock()
        print("DEVICE recent days: \(await clock.measure { await importer.importRecent() })")
        print("DEVICE history: \(await clock.measure { await importer.importHistoryIfNeeded() })")
        #expect(reader.progress.historyDone)
        print("DEVICE refresh: \(await clock.measure { await importer.importRecent() })")
        for file in try FileManager.default.subpathsOfDirectory(atPath: directory.path).sorted() where file.contains(".store") {
            let size = try FileManager.default.attributesOfItem(atPath: directory.appending(path: file).path)[.size] as? Int ?? 0
            print("DEVICE \(file): \((Double(size) / 1_000_000).formatted(.number.precision(.fractionLength(1)))) MB")
        }

        let before = try snapshot(results)
        try await HealthStoreWriterProbe.clear(results)
        print("DEVICE rebuild: \(await clock.measure { await importer.rebuildResults() })")
        let after = try snapshot(results)
        print("DEVICE results: \(before.count) rows, \(Set(before).symmetricDifference(after).count) differ after the rebuild")
        #expect(before == after)
    }

    private func snapshot(_ container: ModelContainer) throws -> [String] {
        let context = ModelContext(container)
        let days = try context.fetch(FetchDescriptor<DaySummary>()).filter { StoredDay($0).hasReading }.map { day in
            let metrics = QuantityMetric.allCases.map { "\(day.value(for: $0)?.description ?? "-")" }.joined(separator: ",")
            return "\(day.dayKey) \(day.timeZone) \(metrics) \(day.standHours ?? -1) \(day.overnightHRV ?? -1) \(day.sleepingHeartRate ?? -1) \(day.sleepNight?.asleep ?? -1)"
        }
        let workouts = try context.fetch(FetchDescriptor<WorkoutRecord>()).map { "\($0.healthID) \($0.start) \($0.duration)" }
        let sleeps = try context.fetch(FetchDescriptor<SleepSession>()).map { "\($0.start) \($0.end) \($0.origin ?? "")" }
        return (days + workouts + sleeps).sorted()
    }
}

private enum HealthStoreWriterProbe {
    static func clear(_ container: ModelContainer) async throws {
        _ = try await HealthStoreWriter(modelContainer: container).removeResults(of: HealthSourceID.appleHealth)
    }
}
