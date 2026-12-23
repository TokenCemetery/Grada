import Foundation

/// What screens use of `HealthImporter`, so they depend neither on it nor on its concrete sources (#312).
/// Injected as `EnvironmentValues.healthImports`; the observable state still drives views through the protocol.
public protocol HealthImports: AnyObject {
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
public protocol GarminConnection: AnyObject {
    var isConnected: Bool { get }
    var needsReconnect: Bool { get }
    var lastSync: Date? { get }
    var lastError: GarminSyncError? { get }
    /// Saves `key` once Garmin accepts it. Importing is left to `HealthImports.syncGarmin()`.
    func connect(key: String) async throws
}

/// For sample data and previews: nothing to import, and nothing to ask for, so setup goes straight through.
public final class NoHealthImports: HealthImports {
    public init() {}

    public var canImport: Bool { false }
    public var historyProgress: Double? { nil }
    public var historySource: String? { nil }
    public var hasHistoryTotal: Bool { false }
    public var importing: [HealthImporter.SourceName] { [] }
    public var revision: Int { 0 }

    public func authorize() async -> Set<String> { [] }
    public func checkHealthAccess() async -> HealthAccessCheck { HealthAccessCheck(canRead: true) }
    public func startBackgroundUpdates() async {}
    public func importHistoryIfNeeded() async {}
    public func importRecent(_ reason: RecentImportReason) async {}
    public func importForCalibration(afterAuthorization previousFailures: Set<String>?) async -> CalibrationImportResult {
        CalibrationImportResult(foundData: true)
    }
    public func importFiles(_ urls: [URL]) async throws -> FITImport { FITImport() }
    public func clearReadCache() {}

    public func connectionsInUse() -> [HealthImporter.Connection] { [] }
    public func priorityChanged() {}

    public var canReimportAppleHealth: Bool { false }
    public func reimportAppleHealth() async -> Bool { false }

    public var garmin: (any GarminConnection)? { nil }
    public func syncGarmin() async {}
    public func disconnectGarmin() {}

#if DEBUG && targetEnvironment(simulator)
    public func reimportHistory() async {}
#endif
}
