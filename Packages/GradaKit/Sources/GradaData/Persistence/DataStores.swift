import Foundation
import GradaDomain
import SwiftData

/// The app's open data stores, and everything that reads and writes them. `GradaApp` opens them once; nothing outside
/// this module sees that they are SwiftData.
public struct DataStores {
    let container: ModelContainer

    /// The stores on disk; see `ModelStores`.
    public static func open() throws -> DataStores {
        DataStores(container: try ModelStores.makeContainer())
    }

    /// Empty stores in memory, for tests, previews and a launch whose stores can't be opened.
    public static func inMemory() throws -> DataStores {
        DataStores(container: try ModelStores.makeInMemoryContainer())
    }

    /// Whether nothing here outlives this launch.
    public var isInMemory: Bool { container.configurations.allSatisfy(\.isStoredInMemoryOnly) }

    public func goalStore(source: HealthDataSource) -> GoalStore { GoalStore(container: container, source: source) }
    public func homeStore() -> HomeStore { HomeStore(container: container) }
    public func journalStore() -> JournalStore { JournalStore(container: container) }

    /// See `HealthImporter`; `sources` are in order of preference.
    public func healthImporter(sources: [any HealthSource], fitFiles: FITFileSource, defaults: UserDefaults) -> HealthImporter {
        HealthImporter(sources: sources, fitFiles: fitFiles, container: container, defaults: defaults)
    }

    /// The imported data cards read, with intraday data read live from `sources`.
    public func healthData(sources: [any LiveHealthSource]) -> HealthDataSource {
        StoredHealthData(container: container, sources: sources)
    }
}
