import Combine
import CoreData
import Foundation
import os
import SwiftData

/// The app's SwiftData stores. App data (home layout, goals, journal) may sync through the user's private
/// iCloud database; health data never does, because App Review 5.1.3 forbids keeping personal health
/// information in iCloud (#111).
///
/// The app store uses `.automatic`, which syncs with the iCloud container from the app's entitlements and
/// stays local-only without one. iCloud is off for now: personal (free) teams can't sign the iCloud capability.
/// To turn it on with a paid team, add in Signing & Capabilities: iCloud › CloudKit with container
/// `iCloud.com.GitHub.TokenCemetery.Grada`, and Background Modes › Remote notifications (#20).
enum ModelStores {
    static let appModels: [any PersistentModel.Type] = [HomeCard.self, GoalChange.self, JournalEntry.self]
    nonisolated static var healthModels: [any PersistentModel.Type] { [DaySummary.self, WorkoutRecord.self] }
    static var schema: Schema { Schema(appModels + healthModels) }

    private static let logger = Logger(subsystem: "Grada", category: "Storage")

    /// Health data stays in the file every model used to share, so imported Garmin and FIT days are kept;
    /// app data moves out of it into its own file the first time, before the shared file drops its tables.
    static func makeContainer(in directory: URL = .applicationSupportDirectory) throws -> ModelContainer {
        let healthURL = directory.appending(path: "default.store")
        let appURL = directory.appending(path: "App.store")
        // Opening the health store drops the app tables from the shared file, so they're read from a copy made
        // first. The copy stays until the move is saved, so a launch that fails or quits in between tries again.
        let copyURL = directory.appending(path: "AppMigration.store")
        let files = FileManager.default
        if !files.fileExists(atPath: appURL.path), files.fileExists(atPath: healthURL.path), !files.fileExists(atPath: copyURL.path) {
            try copyStore(from: healthURL, to: copyURL)
        }
        let moved = try legacyAppData(at: copyURL)

        func open(cloudKit: Bool) throws -> ModelContainer {
            let app = ModelConfiguration("App", schema: Schema(appModels), url: appURL,
                                         cloudKitDatabase: cloudKit ? .automatic : .none)
            let health = ModelConfiguration("Health", schema: Schema(healthModels), url: healthURL, cloudKitDatabase: .none)
            return try ModelContainer(for: schema, configurations: app, health)
        }
        let container: ModelContainer
        do {
            container = try open(cloudKit: true)
        } catch {
            logger.error("iCloud store unavailable, using local store: \(error.localizedDescription)")
            container = try open(cloudKit: false)
        }
        if let moved {
            moved.insert(into: container.mainContext)
            try container.mainContext.save()
            removeStore(at: copyURL)
        }
        return container
    }

    /// A SQLite store is up to three files: the store, its write-ahead log and its shared memory.
    private static func storeFiles(_ url: URL) -> [URL] {
        ["", "-wal", "-shm"].map { url.deletingLastPathComponent().appending(path: url.lastPathComponent + $0) }
    }

    private static func copyStore(from source: URL, to destination: URL) throws {
        for (from, to) in zip(storeFiles(source), storeFiles(destination)) where FileManager.default.fileExists(atPath: from.path) {
            try FileManager.default.copyItem(at: from, to: to)
        }
    }

    private static func removeStore(at url: URL) {
        for file in storeFiles(url) { try? FileManager.default.removeItem(at: file) }
    }

    /// In memory, for tests and for a launch whose store can't be opened.
    static func makeInMemoryContainer() throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// Fires on the main queue after app data may have changed: `didSave` for a save by any context of `container`, and
    /// the remote-change notification for writes that go around its contexts, such as an iCloud import. Changes known
    /// to touch only health data are left out, so an import doesn't make every store read again (#331). SwiftData's own
    /// observers (`ResultsObserver`, `HistoryObserver`) need iOS 27.
    nonisolated static func changes(in container: ModelContainer) -> AnyPublisher<Void, Never> {
        let healthEntities = Set(Schema(healthModels).entities.map(\.name))
        let saves = NotificationCenter.default.publisher(for: ModelContext.didSave)
            .filter { ($0.object as? ModelContext)?.container === container && !savedOnly(healthEntities, $0) }
        // Every save by the container's own contexts posts this too, so health saves have to be left out here as well.
        // It names no models, only the store file.
        let appFiles = Set(container.configurations.filter { configuration in
            let entities = configuration.schema?.entities.map(\.name) ?? []
            return entities.isEmpty || !healthEntities.isSuperset(of: entities)
        }.map(\.url.standardizedFileURL))
        let remoteChanges = NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange)
            .filter { change in
                guard let file = change.userInfo?[NSPersistentStoreURLKey] as? URL else { return true }
                return appFiles.contains(file.standardizedFileURL)
            }
        // Contexts save on their own threads. Not `RunLoop.main`, which waits while a list scrolls.
        return saves.merge(with: remoteChanges).map { _ in }.receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    /// Whether a `didSave` notification names the models it saved and all of them are in `entities`.
    private nonisolated static func savedOnly(_ entities: Set<String>, _ save: Notification) -> Bool {
        let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
        let saved = keys.flatMap { save.userInfo?[$0.rawValue] as? [PersistentIdentifier] ?? [] }
        return !saved.isEmpty && saved.allSatisfy { entities.contains($0.entityName) }
    }

    /// App data from the store all models shared before #111, copied out so it survives the move.
    private static func legacyAppData(at url: URL) throws -> LegacyAppData? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let legacy = try ModelContainer(for: schema, configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let data = try LegacyAppData(legacy.mainContext)
        logger.info("Moving \(data.count) app records to their own store")
        return data
    }
}

/// Plain copies of app models, so they outlive the container they were read from.
private struct LegacyAppData {
    var cards: [(kind: String, position: Int, variant: String)]
    var goals: [(metric: String, value: Double, effectiveFrom: Date, reason: String, observationCount: Int,
                 reviewBoundary: Date?, strongWeeks: Int)]
    var journal: [(dayKey: String, day: Date, tag: String, amount: Double?, updatedAt: Date)]

    var count: Int { cards.count + goals.count + journal.count }

    init(_ context: ModelContext) throws {
        cards = try context.fetch(FetchDescriptor<HomeCard>()).map { ($0.kindRawValue, $0.position, $0.variantRawValue) }
        goals = try context.fetch(FetchDescriptor<GoalChange>())
            .map { ($0.metricRawValue, $0.value, $0.effectiveFrom, $0.reasonRawValue, $0.observationCount,
                    $0.reviewBoundary, $0.strongWeeks) }
        journal = try context.fetch(FetchDescriptor<JournalEntry>())
            .map { ($0.dayKey, $0.day, $0.tagRawValue, $0.amount, $0.updatedAt) }
    }

    func insert(into context: ModelContext) {
        for card in cards {
            context.insert(HomeCard(kindRawValue: card.kind, position: card.position, variantRawValue: card.variant))
        }
        for goal in goals {
            context.insert(GoalChange(metricRawValue: goal.metric, value: goal.value, effectiveFrom: goal.effectiveFrom,
                                      reasonRawValue: goal.reason, observationCount: goal.observationCount,
                                      reviewBoundary: goal.reviewBoundary, strongWeeks: goal.strongWeeks))
        }
        for entry in journal {
            let model = JournalEntry(dayKey: entry.dayKey, day: entry.day, tagRawValue: entry.tag, amount: entry.amount)
            model.updatedAt = entry.updatedAt
            context.insert(model)
        }
    }
}
