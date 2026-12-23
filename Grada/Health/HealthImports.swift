import Foundation

/// What screens use of `HealthImporter`, so they depend neither on it nor on its concrete sources (#312).
/// Injected as `EnvironmentValues.healthImports`; the observable state still drives views through the protocol.
protocol HealthImports: AnyObject {
    /// False with sample data, where there is nothing to import.
    var canImport: Bool { get }
    /// 0...1 while a history import runs, nil otherwise.
    var historyProgress: Double? { get }
    /// The name of the source whose history is importing now, while `historyProgress` is set.
    var historySource: String? { get }
    /// Whether `historyProgress` is determinate yet.
    var hasHistoryTotal: Bool { get }
    /// Names of the sources whose other imports run now, oldest first.
    var importing: [HealthImporter.SourceName] { get }
    /// Changes whenever screens should reload.
    var revision: Int { get }

    @discardableResult
    func authorize() async -> Set<String>
    func checkHealthAccess() async -> HealthAccessCheck
    func startBackgroundUpdates() async
    func importHistoryIfNeeded() async
    func importRecent(_ reason: RecentImportReason) async
    func importForCalibration(afterAuthorization previousFailures: Set<String>?) async -> CalibrationImportResult
    func importFiles(_ urls: [URL]) async throws -> FITImport
    /// Drops the reads screens share, so the next reload reads afresh.
    func clearReadCache()

    func connectionsInUse() -> [HealthImporter.Connection]
    func priorityChanged()

    var canReimportAppleHealth: Bool { get }
    /// Imports Apple Health's whole history again. Returns false if it didn't finish.
    func reimportAppleHealth() async -> Bool

    /// Nil with sample data.
    var garmin: (any GarminConnection)? { get }
    /// Imports whatever Garmin history is still missing, then the latest days, ignoring the 15-minute wait.
    func syncGarmin() async
    /// Deletes the key and forgets how far the history import got. Data already imported stays.
    func disconnectGarmin()

#if DEBUG && targetEnvironment(simulator)
    func reimportHistory() async
#endif
}

/// The state of the direct Garmin Connect connection, for its settings screen.
protocol GarminConnection: AnyObject {
    var isConnected: Bool { get }
    var needsReconnect: Bool { get }
    var lastSync: Date? { get }
    var lastError: GarminSyncError? { get }
    /// Saves `key` once Garmin accepts it. Importing is left to `HealthImports.syncGarmin()`.
    func connect(key: String) async throws
}

/// For sample data and previews: nothing to import, and nothing to ask for, so setup goes straight through.
final class NoHealthImports: HealthImports {
    var canImport: Bool { false }
    var historyProgress: Double? { nil }
    var historySource: String? { nil }
    var hasHistoryTotal: Bool { false }
    var importing: [HealthImporter.SourceName] { [] }
    var revision: Int { 0 }

    func authorize() async -> Set<String> { [] }
    func checkHealthAccess() async -> HealthAccessCheck { HealthAccessCheck(canRead: true) }
    func startBackgroundUpdates() async {}
    func importHistoryIfNeeded() async {}
    func importRecent(_ reason: RecentImportReason) async {}
    func importForCalibration(afterAuthorization previousFailures: Set<String>?) async -> CalibrationImportResult {
        CalibrationImportResult(foundData: true)
    }
    func importFiles(_ urls: [URL]) async throws -> FITImport { FITImport() }
    func clearReadCache() {}

    func connectionsInUse() -> [HealthImporter.Connection] { [] }
    func priorityChanged() {}

    var canReimportAppleHealth: Bool { false }
    func reimportAppleHealth() async -> Bool { false }

    var garmin: (any GarminConnection)? { nil }
    func syncGarmin() async {}
    func disconnectGarmin() {}

#if DEBUG && targetEnvironment(simulator)
    func reimportHistory() async {}
#endif
}
