import Foundation
import GradaDomain
import os
import SwiftData

/// The app's open data stores, and everything that reads and writes them. `GradaApp` opens them once; nothing outside
/// this module sees that they are SwiftData.
public struct DataStores {
    /// App data and results.
    let container: ModelContainer
    let sources: [ModelStores.Source: ModelContainer]
    /// Sources whose store on disk couldn't be opened. An empty one in memory stands in, which nothing is imported into.
    var unopened: Set<ModelStores.Source> = []

    /// The stores on disk; see `ModelStores`. A source whose store can't be opened doesn't keep the rest from opening, and
    /// its file is left as it is: FIT files in it can't be read from anywhere else.
    public static func open() throws -> DataStores { try open(in: .applicationSupportDirectory) }

    static func open(in directory: URL) throws -> DataStores {
        var unopened: Set<ModelStores.Source> = []
        let container = try ModelStores.makeContainer(in: directory)
        let sources = try sources { source in
            do {
                return try ModelStores.makeContainer(for: source, in: directory)
            } catch {
                Logger(subsystem: "Grada", category: "Storage").fault("\(source.rawValue) store unavailable: \(error.localizedDescription)")
                unopened.insert(source)
                return try ModelStores.makeInMemoryContainer(for: source)
            }
        }
        return DataStores(container: container, sources: sources, unopened: unopened)
    }

    /// Empty stores in memory, for tests, previews and a launch whose stores can't be opened.
    public static func inMemory() throws -> DataStores {
        DataStores(container: try ModelStores.makeInMemoryContainer(),
                   sources: try sources { try ModelStores.makeInMemoryContainer(for: $0) })
    }

    private static func sources(_ make: (ModelStores.Source) throws -> ModelContainer) rethrows -> [ModelStores.Source: ModelContainer] {
        try Dictionary(uniqueKeysWithValues: ModelStores.Source.allCases.map { ($0, try make($0)) })
    }

    /// Whether nothing here outlives this launch.
    public var isInMemory: Bool { container.configurations.allSatisfy(\.isStoredInMemoryOnly) }

    public func goalStore(source: HealthDataSource) -> GoalStore { GoalStore(container: container, source: source) }
    public func homeStore() -> HomeStore { HomeStore(container: container) }
    public func journalStore() -> JournalStore { JournalStore(container: container) }

    /// Each keeps its data in its own store. Make one of each: two would import the same data twice.
    public func appleHealth() -> HealthKitReader { HealthKitReader(container: sources[.appleHealth]!, isStoreOpen: !unopened.contains(.appleHealth)) }
    public func garmin() -> GarminSource { GarminSource(container: sources[.garmin]!, isStoreOpen: !unopened.contains(.garmin)) }
    public func fitFiles(deviceLabel: @escaping FITImport.DeviceLabel) -> FITFileSource {
        FITFileSource(container: sources[.fit]!, deviceLabel: deviceLabel, isStoreOpen: !unopened.contains(.fit))
    }

    /// See `HealthImporter`; `sources` are in order of preference.
    public func healthImporter(sources: [any HealthSource], fitFiles: FITFileSource) -> HealthImporter {
        HealthImporter(sources: sources, fitFiles: fitFiles, container: container)
    }

    /// The results cards read, with intraday data read live from `sources`.
    public func healthData(sources: [any LiveHealthSource]) -> HealthDataSource {
        StoredHealthData(container: container, sources: sources)
    }
}
