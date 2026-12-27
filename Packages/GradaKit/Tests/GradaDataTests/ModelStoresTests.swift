import Foundation
import SwiftData
import Testing
@testable import GradaData
@testable import GradaDomain

@MainActor
struct ModelStoresTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "ModelStoresTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func isExcludedFromBackup(_ url: URL) throws -> Bool {
        try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
    }

    /// Every health file is out of device backups and CloudKit, and each source has its own (#339).
    @Test func healthStoresAreSeparateAndStayOnTheDevice() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let containers = try [ModelStores.makeContainer(in: directory)] + ModelStores.Source.allCases.map { try ModelStores.makeContainer(for: $0, in: directory) }
        let health = ModelStores.healthDirectory(in: directory)
        #expect(try isExcludedFromBackup(health))
        let configurations = containers.flatMap(\.configurations).filter { $0.name != "App" }
        #expect(Set(configurations.map(\.url.lastPathComponent)) == ["AppleHealth.store", "Garmin.store", "FIT.store", "Results.store"])
        for configuration in configurations {
            #expect(configuration.url.deletingLastPathComponent().standardizedFileURL.path == health.standardizedFileURL.path)
            #expect(configuration.cloudKitContainerIdentifier == nil)
        }
    }

    /// Health models go only to the store that never syncs (5.1.3).
    @Test func healthModelsStayInTheLocalStore() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try ModelStores.makeContainer(in: directory)
        let local = container.configurations.first { $0.name == "Results" }
        let synced = container.configurations.first { $0.name == "App" }
        #expect(local?.cloudKitContainerIdentifier == nil)
        #expect(Set(local?.schema?.entities.map(\.name) ?? []) == ["DaySummary", "SleepSession", "WorkoutRecord"])
        #expect(Set(synced?.schema?.entities.map(\.name) ?? []) == ["HomeCard", "GoalChange", "JournalEntry"])
    }

    /// Opening again keeps app data.
    @Test func secondLaunchKeepsAppDataOnce() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            let container = try ModelStores.makeContainer(in: directory)
            container.mainContext.insert(JournalEntry(day: .now, tag: .caffeine, amount: nil))
            try container.mainContext.save()
        }
        let container = try ModelStores.makeContainer(in: directory)
        #expect(try container.mainContext.fetch(FetchDescriptor<JournalEntry>()).count == 1)
    }
}
