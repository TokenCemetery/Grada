import Combine
import CoreData
import Foundation
import os
import SwiftData

/// The app's SwiftData stores. App data (home layout, goals, journal) may sync through the user's private
/// iCloud database; health data never leaves the device (#339, and App Review 5.1.3, #111).
///
/// Health data has a store per source with the data as the source gave it, and one with the results made from them, which
/// screens read. All are files in `healthDirectory`, which device backups leave out. Results live in the same container as
/// app data; the sources' containers are their own, so one can be deleted without touching the rest.
///
/// The app store uses `.automatic`, which syncs with the iCloud container from the app's entitlements and
/// stays local-only without one. iCloud is off for now: personal (free) teams can't sign the iCloud capability.
/// To turn it on with a paid team, add in Signing & Capabilities: iCloud › CloudKit with container
/// `iCloud.com.GitHub.TokenCemetery.Grada`, and Background Modes › Remote notifications (#20).
enum ModelStores {
    static let appModels: [any PersistentModel.Type] = [HomeCard.self, GoalChange.self, JournalEntry.self]
    nonisolated static var healthModels: [any PersistentModel.Type] { [DaySummary.self, SleepSession.self, WorkoutRecord.self] }
    static var schema: Schema { Schema(appModels + healthModels) }

    private static let logger = Logger(subsystem: "Grada", category: "Storage")

    /// A source's store of original data.
    enum Source: String, CaseIterable {
        case appleHealth = "AppleHealth", garmin = "Garmin", fit = "FIT"

        var models: [any PersistentModel.Type] {
            switch self {
            case .appleHealth: AppleHealthStore.models
            case .garmin: GarminStore.models
            case .fit: FITStore.models
            }
        }
    }

    static func healthDirectory(in directory: URL) -> URL { directory.appending(path: "Health", directoryHint: .isDirectory) }

    /// App data and results.
    static func makeContainer(in directory: URL = .applicationSupportDirectory) throws -> ModelContainer {
        let health = try makeHealthDirectory(in: directory)
        func open(cloudKit: Bool) throws -> ModelContainer {
            let app = ModelConfiguration("App", schema: Schema(appModels), url: directory.appending(path: "App.store"),
                                         cloudKitDatabase: cloudKit ? .automatic : .none)
            let results = ModelConfiguration("Results", schema: Schema(healthModels), url: health.appending(path: "Results.store"),
                                             cloudKitDatabase: .none)
            return try ModelContainer(for: schema, configurations: app, results)
        }
        do {
            return try open(cloudKit: true)
        } catch {
            logger.error("iCloud store unavailable, using local store: \(error.localizedDescription)")
            return try open(cloudKit: false)
        }
    }

    static func makeContainer(for source: Source, in directory: URL = .applicationSupportDirectory) throws -> ModelContainer {
        let url = try makeHealthDirectory(in: directory).appending(path: "\(source.rawValue).store")
        let schema = Schema(source.models)
        return try ModelContainer(for: schema, configurations: ModelConfiguration(source.rawValue, schema: schema, url: url, cloudKitDatabase: .none))
    }

    /// The directory's exclusion covers every file in it, SQLite's logs and FIT files kept beside their store included.
    private static func makeHealthDirectory(in directory: URL) throws -> URL {
        var health = healthDirectory(in: directory)
        try FileManager.default.createDirectory(at: health, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try health.setResourceValues(values)
        return health
    }

    /// Deletes health data as it was stored before each source had its own store. It's imported again. Never touches
    /// `App.store`: goals and the journal can't be.
    static func removeOldHealthData(in directory: URL = .applicationSupportDirectory, defaults: UserDefaults = .standard) {
        let files = FileManager.default
        let old = directory.appending(path: "default.store")
        // Without an app store of its own, or while a move to it was unfinished, that file also holds the only goals and
        // journal of a very old install, so it stays.
        guard files.fileExists(atPath: old.path), files.fileExists(atPath: directory.appending(path: "App.store").path),
              !files.fileExists(atPath: directory.appending(path: "AppMigration.store").path) else { return }
        let progress = ["historyImportedFrom.", "historyImportDone.", "recentImportedThrough.", "monthTotals.", "monthsChecked."]
        for key in defaults.dictionaryRepresentation().keys where progress.contains(where: key.hasPrefix) { defaults.removeObject(forKey: key) }
        try? files.removeItem(at: directory.appending(path: "FIT sleep stages.json"))
        // The store last, as it's what says there's something to delete. A SQLite store is up to three files.
        for suffix in ["-wal", "-shm", ""] { try? files.removeItem(at: directory.appending(path: "default.store\(suffix)")) }
    }

    /// In memory, for tests and for a launch whose store can't be opened.
    static func makeInMemoryContainer() throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    static func makeInMemoryContainer(for source: Source) throws -> ModelContainer {
        try ModelContainer(for: Schema(source.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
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
}
