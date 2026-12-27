import CoreData
import Foundation
import GradaDomain
import SwiftData

/// FIT files the user picks in Settings › Data Sources › FIT Files. The files themselves are kept, and results are made
/// from them as from any source's data (#339). Not a `HealthSource`: there's nothing to import again on a schedule. Files
/// arrive through `read(_:)` only, and `HealthImporter` is handed this source separately (#122).
public final class FITFileSource: ResultSource {
    public nonisolated var id: String { FITImport.sourceID }

    public let isStoreOpen: Bool
    private let store: FITStore
    private let calendar: Calendar
    private let deviceLabel: FITImport.DeviceLabel

    init(container: ModelContainer, calendar: Calendar = .autoupdatingCurrent, deviceLabel: @escaping FITImport.DeviceLabel,
         isStoreOpen: Bool = true) {
        self.isStoreOpen = isStoreOpen
        store = FITStore(modelContainer: container)
        self.calendar = calendar
        self.deviceLabel = deviceLabel
    }

    /// Reads the FIT files in `urls` and stores those not stored yet. If that fails, none of them stay.
    func read(_ urls: [URL]) async throws -> FITImport {
        // The files would be gone after this launch.
        guard isStoreOpen else { throw CocoaError(.persistentStoreOpen) }
        let (store, calendar, deviceLabel) = (store, calendar, deviceLabel)
        return try await offMainActor {
            var added: [String] = []
            do {
                return try await FITImport.read(urls, calendar: calendar, deviceLabel: deviceLabel) { files in
                    added += try await store.add(files, calendar: calendar, now: .now)
                }
            } catch {
                try? await store.remove(added, calendar: calendar)
                throw error
            }
        }
    }

    public func prepareResults(missing: Bool) async throws {
        let (store, calendar) = (store, calendar)
        try await offMainActor { try await store.prepareResults(missing: missing, calendar: calendar) }
    }

    public func pendingResults(in days: DateInterval?) async throws -> [ResultDays] {
        let (store, calendar) = (store, calendar)
        return try await offMainActor { try await store.pendingResults(in: days, calendar: calendar) }
    }

    public func results(for days: ResultDays) async throws -> HealthBatch {
        let (store, calendar, deviceLabel) = (store, calendar, deviceLabel)
        return try await offMainActor { try await store.results(for: days, calendar: calendar, deviceLabel: deviceLabel) }
    }

    public func resultsSaved(_ batch: HealthBatch) async throws {
        let (store, calendar) = (store, calendar)
        try await offMainActor { try await store.resultsSaved(batch, calendar: calendar) }
    }
}
