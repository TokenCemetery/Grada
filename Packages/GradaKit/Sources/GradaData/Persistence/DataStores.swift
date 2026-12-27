import Foundation
import GradaDomain
import SwiftData

/// The app's open data stores, and everything that reads and writes them. `GradaApp` opens them once; nothing outside
/// this module sees that they are SwiftData.
public struct DataStores {
    /// App data and results.
    let container: ModelContainer
    let sources: [ModelStores.Source: ModelContainer]

    /// The stores on disk; see `ModelStores`.
    public static func open() throws -> DataStores {
        ModelStores.removeOldHealthData()
        return DataStores(container: try ModelStores.makeContainer(),
                          sources: try sources { try ModelStores.makeContainer(for: $0) })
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
    public func appleHealth() -> HealthKitReader { HealthKitReader(container: sources[.appleHealth]!) }
    public func garmin() -> GarminSource { GarminSource(container: sources[.garmin]!) }
    public func fitFiles(deviceLabel: @escaping FITImport.DeviceLabel) -> FITFileSource {
        FITFileSource(container: sources[.fit]!, deviceLabel: deviceLabel)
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
