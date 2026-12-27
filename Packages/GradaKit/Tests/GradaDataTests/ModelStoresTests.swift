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

    /// Health data as stored before #339 goes once, with how far its import got; app data and settings stay.
    @Test func oldHealthDataIsRemovedAndAppDataStays() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "ModelStoresTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        do {
            let container = try ModelStores.makeContainer(in: directory)
            container.mainContext.insert(JournalEntry(day: .now, tag: .alcohol, amount: 2))
            container.mainContext.insert(HomeCard(CardID(kind: .steps), position: 0))
            container.mainContext.insert(GoalChange(GoalEntry(metric: .steps, value: 9_000, effectiveFrom: .now, reason: .edit)))
            try container.mainContext.save()
        }
        let old = ["default.store", "default.store-wal", "default.store-shm", "FIT sleep stages.json"].map { directory.appending(path: $0) }
        for file in old { try Data("old".utf8).write(to: file) }
        defaults.set(true, forKey: "historyImportDone.appleHealth.v7")
        defaults.set(["2026-01": ["steps": 1]], forKey: "monthTotals.appleHealth")
        defaults.set(["sleep": ["garminConnect"]], forKey: "sourcePriority")

        ModelStores.removeOldHealthData(in: directory, defaults: defaults)
        #expect(old.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        #expect(defaults.object(forKey: "historyImportDone.appleHealth.v7") == nil)
        #expect(defaults.object(forKey: "monthTotals.appleHealth") == nil)
        #expect(defaults.object(forKey: "sourcePriority") != nil)
        let container = try ModelStores.makeContainer(in: directory)
        let context = container.mainContext
        #expect(try context.fetch(FetchDescriptor<JournalEntry>()).map(\.tag) == [.alcohol])
        #expect(try context.fetch(FetchDescriptor<HomeCard>()).count == 1)
        #expect(try GoalHistory(context: context).value(.steps, on: .now) == 9_000)
    }

    /// An install from before app data had its own store would lose its only goals and journal.
    @Test func aStoreThatHoldsTheOnlyGoalsStays() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = directory.appending(path: "default.store")
        try Data("old".utf8).write(to: old)
        ModelStores.removeOldHealthData(in: directory, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        #expect(FileManager.default.fileExists(atPath: old.path))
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
