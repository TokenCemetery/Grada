import Foundation
import SwiftData
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// The parts of `HealthSource` most fakes don't need: nothing to import, and no results of their own.
@MainActor
protocol IdleHealthSource: HealthSource {}

extension IdleHealthSource {
    var progress: ImportProgress { get { ImportProgress() } set {} }
    func fetch(_ days: DateInterval, scope: ReadScope) async throws {}
    func prepareResults(missing: Bool) async throws {}
    func pendingResults(in days: DateInterval?) async throws -> [ResultDays] { [] }
    func results(for days: ResultDays) async throws -> HealthBatch { HealthBatch(days: days.days) }
    func resultsSaved(_ batch: HealthBatch) async throws {}
}

@MainActor
extension FITFileSource {
    /// Keeps its files in memory.
    static func inMemory(calendar: Calendar = .autoupdatingCurrent) throws -> FITFileSource {
        FITFileSource(container: try ModelStores.makeInMemoryContainer(for: .fit), calendar: calendar, deviceLabel: FITImport.deviceLabel)
    }
}
