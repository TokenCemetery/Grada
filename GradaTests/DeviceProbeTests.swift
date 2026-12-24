import Foundation
import SwiftData
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// Reproduces overnight heart rate depending on the import window (one app's HRV restricts every night's heart rate).
/// Read-only checks against the real Apple Health data of the device the tests run on. Never writes to Apple Health;
/// stores go to memory. Prints only counts and aggregates. Skipped on the simulator.
#if targetEnvironment(simulator)
private let onDevice = false
#else
private let onDevice = true
#endif

@MainActor
@Suite(.enabled(if: onDevice), .serialized)
struct DeviceOvernightProbeTests {
    private let calendar = Calendar.autoupdatingCurrent
    private let reader = HealthKitReader()

    private func counts(_ nights: [OvernightVitals]) -> String {
        "nights \(nights.count), with HRV \(nights.filter { $0.hrv != nil }.count), with heart rate \(nights.filter { $0.heartRate != nil }.count)"
    }

    @Test(.timeLimit(.minutes(15))) func overnightVitalsDependOnTheImportWindow() async throws {
        guard !(await reader.needsAuthorizationSheet()) else { print("DEVICE skipped"); return }
        let days = calendar.dayStarts(120, endingOn: .now)
        let end = calendar.dayStart(byAdding: 1, to: days.last!)
        let whole = try await reader.overnightVitals(in: DateInterval(start: days[0], end: end)).0
        print("DEVICE overnight 120-day window: \(counts(whole))")

        // Each night read on its own, as a refresh would after it.
        var single: [Date: OvernightVitals] = [:]
        for day in days {
            for night in try await reader.overnightVitals(in: DateInterval(start: day, end: calendar.dayStart(byAdding: 1, to: day))).0 {
                single[night.wakeDay] = night
            }
        }
        print("DEVICE overnight one-day windows: \(counts(Array(single.values)))")
        var hrvDiff = 0, hrDiff = 0, hrLost = 0
        for night in whole {
            let other = single[night.wakeDay]
            if night.hrv != other?.hrv { hrvDiff += 1 }
            if night.heartRate != other?.heartRate { hrDiff += 1 }
            if night.heartRate == nil && other?.heartRate != nil { hrLost += 1 }
        }
        print("DEVICE whole vs one-day: HRV differs \(hrvDiff), heart rate differs \(hrDiff), heart rate missing only in whole \(hrLost)")

        // The app's own flow: history import, then the refresh, into memory with private settings.
        let suite = "DeviceProbe.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let container = try ModelStores.makeInMemoryContainer()
        let timeline = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: timeline) }
        let importer = HealthImporter(sources: [reader], fitFiles: FITFileSource(timelineURL: timeline, deviceLabel: FITImport.deviceLabel), container: container, defaults: defaults)
        let clock = ContinuousClock()
        let took = await clock.measure {
            await importer.importHistoryIfNeeded()
            await importer.importRecent()
        }
        let stored = StoredHealthData(container: container, sources: [reader], calendar: calendar)
        let app = try await stored.overnight(days: 120).filter { $0.hrv != nil || $0.heartRate != nil || $0.bedtime != nil }
        print("DEVICE app import took \(took); stored overnight: \(counts(app))")
        let builder = SnapshotBuilder(source: stored)
        let recoveries = try await builder.scores.recoveryDays(30)
        print("DEVICE Recovery last 30 days after app import: rated \(recoveries.filter { $0.result != nil }.count)")

        #expect(hrvDiff == 0 && hrDiff == 0)
    }
}
