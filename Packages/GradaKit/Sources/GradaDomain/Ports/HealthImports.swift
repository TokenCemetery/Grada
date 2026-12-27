import Foundation

/// What screens use of `HealthImporter`, so they depend neither on it nor on its concrete sources (#312).
/// Injected as `EnvironmentValues.healthImports`; the observable state still drives views through the protocol.
@MainActor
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
    var importing: [HealthSourceName] { get }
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

    func connectionsInUse() -> [HealthSourceConnection]
    func priorityChanged()

    var canReimportAppleHealth: Bool { get }
    /// Imports Apple Health's whole history again. Returns false if it didn't finish.
    func reimportAppleHealth() async -> Bool

    /// Nil with sample data.
    var garmin: (any GarminConnection)? { get }
    /// Imports whatever Garmin history is still missing, then the latest days, ignoring the 15-minute wait.
    func syncGarmin() async
    /// Deletes the key. Data already imported stays, and the same account continues where it stopped.
    func disconnectGarmin()

#if DEBUG && targetEnvironment(simulator)
    func reimportHistory() async
#endif
}

/// The state of the direct Garmin Connect connection, for its settings screen.
@MainActor
public protocol GarminConnection: AnyObject {
    var isConnected: Bool { get }
    var needsReconnect: Bool { get }
    var lastSync: Date? { get }
    var lastError: GarminSyncError? { get }
    /// Garmin didn't say whose account the new key is for, and Grada already has one's data: importing waits for
    /// `chooseAccount(isSame:)`.
    var needsAccountChoice: Bool { get }
    /// Saves `key` once Garmin accepts it. Importing is left to `HealthImports.syncGarmin()`.
    func connect(key: String) async throws
    /// Continues the last account's history, or starts another one. Importing is left to `HealthImports.syncGarmin()`.
    func chooseAccount(isSame: Bool) async throws
}

/// For sample data and previews: nothing to import, and nothing to ask for, so setup goes straight through.
@MainActor
public final class NoHealthImports: HealthImports {
    public init() {}

    public var canImport: Bool { false }
    public var historyProgress: Double? { nil }
    public var historySource: String? { nil }
    public var hasHistoryTotal: Bool { false }
    public var importing: [HealthSourceName] { [] }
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

    public func connectionsInUse() -> [HealthSourceConnection] { [] }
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

/// Why recent days are imported, which decides what may skip them. Ordered by how much the caller insists, so
/// overlapping calls run the pass the most insistent one asked for.
public enum RecentImportReason: Comparable, Sendable {
    /// The app came back on screen: a backstop for changes the sources didn't report, at most every
    /// `HealthImporter.returnInterval`.
    case appReturned
    /// A source reported new data, or a screen needs it now.
    case newData
    /// Pull to refresh.
    case userRefresh
}

public struct CalibrationImportResult: Sendable {
    public var foundData = false
    public var failedSources: Set<String> = []

    public init(foundData: Bool = false, failedSources: Set<String> = []) {
        self.foundData = foundData
        self.failedSources = failedSources
    }
}

/// What setup can tell about Apple Health access. HealthKit never says whether reading was allowed: denied access and
/// an empty Health app both return nothing.
public struct HealthAccessCheck: Sendable {
    public var canRead: Bool
    /// Names of the sources whose permission request failed, e.g. because the sheet timed out (#128).
    public var failures: Set<String> = []

    public init(canRead: Bool, failures: Set<String> = []) {
        self.canRead = canRead
        self.failures = failures
    }
}

/// How a source is named to the user; `GradaPresentation/Text` words it.
public nonisolated enum HealthSourceName: Equatable, Sendable {
    /// A `HealthSource.name`, such as "Apple Health": the same in every language.
    case named(String)
    case fitFiles
}

/// A source the user can order in Settings › Data Sources › Priority.
public struct HealthSourceConnection: Identifiable, Sendable {
    public let id: String
    public let name: HealthSourceName

    public init(id: String, name: HealthSourceName) {
        self.id = id
        self.name = name
    }
}
