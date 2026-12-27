import Foundation
import SwiftData
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// Garmin's complete responses, per account, and the results made from them (#339). Fixtures have made-up values.
@MainActor
final class GarminStoreTests {
    private let container: ModelContainer
    private let results: ModelContainer
    private let calendar = Calendar.current
    private let source: GarminSource
    private let importer: HealthImporter
    private let keys = Keys()
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!

    /// Who the key belongs to, nil when Garmin doesn't say; and yesterday's data.
    private var profile: Int? = 1
    /// The account the token names, nil when it names none.
    private var guid: String? = "guid-1"
    private var steps: Int? = 9_000
    private var spO2 = true
    private var activityStart: String?
    private var sleep = "[]"
    private var failing: String?
    private var requests: [String] = []

    private final class Keys: GarminKeyStoring {
        var key: String? = "key"
        func save(_ key: String) throws { self.key = key }
        func delete() { key = nil }
    }

    init() throws {
        container = try ModelStores.makeInMemoryContainer(for: .garmin)
        // Known from the start, so its progress can be set below.
        let context = ModelContext(container)
        context.insert(GarminAccount(id: "first", serviceID: nil, profileID: nil, added: .now))
        try context.save()
        results = try ModelStores.makeInMemoryContainer()
        var answer: ((URLRequest) -> (Int, String))!
        source = GarminSource(container: container, keyStore: keys, transport: { request in
            let (status, body) = answer(request)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }, defaults: defaults)
        importer = HealthImporter(sources: [source], fitFiles: try .inMemory(), container: results)
        source.progress.historyDone = true
        activityStart = "\(day(-1)) 07:30:00"
        answer = { [unowned self] in respond($0) }
    }

    private func date(_ offset: Int) -> Date { calendar.dayStart(byAdding: offset, to: .now) }
    private func day(_ offset: Int) -> String { DayKey.make(date(offset), calendar: calendar) }

    private var token: String {
        let claims = Data((guid.map { #"{"garmin_guid":"\#($0)"}"# } ?? "{}").utf8).base64EncodedString()
        return "a.\(claims.replacingOccurrences(of: "=", with: "")).c"
    }

    private var accounts: [GarminAccount] { get throws { try ModelContext(container).fetch(FetchDescriptor<GarminAccount>(sortBy: [SortDescriptor(\.added)])) } }

    private func relaunched() -> GarminSource {
        GarminSource(container: container, keyStore: keys, transport: { [unowned self] request in
            let (status, body) = respond(request)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }, defaults: defaults)
    }

    private func respond(_ request: URLRequest) -> (Int, String) {
        if request.httpMethod == "POST" { return (200, token) }
        let path = request.url!.path
        requests.append(path)
        if let failing, path.contains(failing) { return (500, "") }
        let owner = profile.map { #", "userProfilePk": \#($0)"# } ?? ""
        if path.contains("dailysummaries") {
            guard let steps else { return (200, #"{"data": []}"#) }
            return (200, #"{"data": [{"calendarDate":"\#(day(-1))", "newField": {"a": [1, 2.50]}, "ownerName":"Alex Sample", "movement":{"steps":{"value":\#(steps)}}\#(spO2 ? #","pulseOx":{"avgValue":95}"# : "")}]}"#)
        }
        if path.contains("activities") {
            guard let activityStart else { return (200, "[]") }
            return (200, #"[{"activityId": 7, "activityName": "Secret, \"Park\" ]}", "startLatitude": 12.345678, "startTimeLocal": "\#(activityStart)", "startTimeGMT": "\#(activityStart)", "duration": 1800.0, "calories": \#(steps ?? 0)}]"#)
        }
        if path.contains("hrv") { return (200, #"{"hrvSummaries": [{"calendarDate":"\#(day(-1))","lastNightAvg":64,"status":"BALANCED"}]\#(owner)}"#) }
        if path.contains("dailyHeartRate") { return (200, #"{"heartRateValues": []\#(owner)}"#) }
        return (200, path.contains("dailySleepSummariesByDate") ? sleep : "[]")
    }

    private var records: [GarminRecord] { get throws { try ModelContext(container).fetch(FetchDescriptor<GarminRecord>(sortBy: [SortDescriptor(\.kind)])) } }
    private var days: [DaySummary] { get throws { try ModelContext(results).fetch(FetchDescriptor<DaySummary>()) } }
    private var workouts: [WorkoutRecord] { get throws { try ModelContext(results).fetch(FetchDescriptor<WorkoutRecord>()) } }

    @Test func everythingGarminReturnsIsStoredAndOnlyWhatsUsedReachesResults() async throws {
        await importer.importRecent()
        let daily = try #require(try records.first { $0.kind == "daily" })
        #expect(String(decoding: daily.payload, as: UTF8.self).contains(#""newField": {"a": [1, 2.50]}, "ownerName":"Alex Sample""#), "Byte for byte")
        let activity = try #require(try records.first { $0.kind == "activity" })
        #expect(String(decoding: activity.payload, as: UTF8.self).contains(#""activityName": "Secret, \"Park\" ]}", "startLatitude": 12.345678"#))
        #expect(try records.first { $0.kind == "hrv" }?.envelope == Data(#"{"userProfilePk":1}"#.utf8))
        #expect(try days.map(\.steps) == [9_000])
        #expect(try records.allSatisfy { $0.updatedAt > date(-1) })
        #expect(try days.map(\.hrvMethod) == ["rmssd"])
        let workout = try #require(try workouts.first)
        #expect(![workout.name, workout.origin ?? "", workout.symbol, workout.healthID].joined().contains("Secret"))
    }

    @Test func theSameDataAgainChangesNothing() async throws {
        await importer.importRecent()
        let revision = importer.revision
        let updated = try records.map(\.updatedAt)
        await importer.sourceConnected(source)
        #expect(importer.revision == revision)
        #expect(try records.map(\.updatedAt) == updated)
    }

    /// The last request fails, after the others brought new data (#339).
    @Test func aFailedImportSavesNothing() async throws {
        await importer.sourceConnected(source)
        let before = try records.map(\.payload)
        (steps, failing) = (12_000, "activities")
        await importer.sourceConnected(source)
        #expect(source.lastError != nil)
        #expect(try records.map(\.payload) == before)
        #expect(try days.map(\.steps) == [9_000])
        #expect(try await source.pendingResults(in: nil).isEmpty)
    }

    @Test func whatGarminNoLongerReturnsIsCleared() async throws {
        await importer.sourceConnected(source)
        #expect(try days.map(\.oxygenSaturation) == [95])
        spO2 = false
        await importer.sourceConnected(source)
        #expect(try days.map(\.oxygenSaturation) == [nil])
        #expect(try days.map(\.steps) == [9_000])
        activityStart = nil
        await importer.sourceConnected(source)
        #expect(try workouts.isEmpty)
        #expect(try !records.contains { $0.kind == "activity" })
    }

    /// Before a night syncs, Garmin returns a record that names its day only in its sleep need (#339).
    @Test(arguments: [true, false]) func aNightReplacesItsEmptyRecord(hasOwnNeed: Bool) async throws {
        let need = hasOwnNeed ? #""sleepNeed": {"calendarDate": "\#(day(-1))"}"# : #""nextSleepNeed": {"calendarDate": "\#(day(0))"}"#
        sleep = #"[{"id": null, "calendarDate": null, \#(need)}]"#
        await importer.sourceConnected(source)
        #expect(try records.filter { $0.kind == "sleep" }.map(\.dayKey) == [day(-1)])
        sleep = #"[{"id": 5, "calendarDate": "\#(day(-1))", "sleepTimeSeconds": 27000}]"#
        await importer.sourceConnected(source)
        #expect(try records.filter { $0.kind == "sleep" }.map(\.identity) == ["5"])
    }

    @Test func aMovedActivityStaysOne() async throws {
        await importer.sourceConnected(source)
        activityStart = "\(day(-2)) 09:00:00"
        await importer.sourceConnected(source)
        #expect(try records.filter { $0.kind == "activity" }.count == 1)
        #expect(try workouts.count == 1)
        #expect(try calendar.isDate(#require(workouts.first).start, inSameDayAs: date(-2)))
    }

    /// Deleted results come back from what's stored, offline (#339).
    @Test func resultsAreRebuiltWithoutAConnection() async throws {
        await importer.importRecent()
        let before = try (days.map(\.steps), days.map(\.overnightHRV), workouts.map(\.summary))
        _ = try await importer.withWriter { try await $0.removeResults(of: GarminSource.sourceID) }
        #expect(try days.isEmpty)
        source.disconnect()
        let sent = requests.count
        await importer.rebuildResults()
        #expect(try days.map(\.steps) == before.0 && days.map(\.overnightHRV) == before.1 && workouts.map(\.summary) == before.2)
        #expect(requests.count == sent)
    }

    /// As when iOS stops the app after the data was saved and before its results were.
    @Test func anInterruptedBuildFinishesOnTheNextLaunch() async throws {
        try await source.fetch(DateInterval(start: date(-2), end: date(1)), scope: .changes)
        #expect(try days.isEmpty)
        let relaunched = HealthImporter(sources: [source], fitFiles: try .inMemory(), container: results)
        await relaunched.rebuildResults()
        #expect(try days.map(\.steps) == [9_000])
        #expect(try await source.pendingResults(in: nil).isEmpty)
    }

    @Test func aNewKeyForTheSameAccountContinues() async throws {
        await importer.importRecent()
        importer.disconnectGarmin()
        #expect(try days.map(\.steps) == [9_000], "The last account's data stays")
        try await source.connect(key: "new key")
        #expect(source.progress.historyDone, "Continues where it stopped")
        await importer.syncGarmin()
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<GarminAccount>()) == 1)
        #expect(try days.map(\.steps) == [9_000])
    }

    @Test func twoAccountsNeverMix() async throws {
        await importer.importRecent()
        importer.disconnectGarmin()
        (guid, profile, steps, activityStart) = ("guid-2", 2, nil, nil)
        try await source.connect(key: "someone else's")
        #expect(!source.progress.historyDone)
        await importer.importRecent(.userRefresh)
        #expect(try days.map(\.steps) == [nil], "Only the new account's HRV")
        #expect(try workouts.isEmpty)

        // And back: the first account's data is still there, and only its.
        importer.disconnectGarmin()
        (guid, profile) = ("guid-1", 1)
        try await source.connect(key: "the first again")
        await importer.rebuildResults()
        #expect(try days.map(\.steps) == [9_000])
        #expect(try workouts.count == 1)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<GarminAccount>()) == 2)
    }

    /// The token names the account even when no response does.
    @Test(arguments: [true, false]) func theTokenNamesTheAccount(isSame: Bool) async throws {
        await importer.importRecent()
        importer.disconnectGarmin()
        profile = nil
        if !isSame { guid = "guid-2" }
        try await source.connect(key: "new key")
        #expect(source.isAvailable)
        #expect(source.progress.historyDone == isSame)
        #expect(try accounts.compactMap(\.serviceID) == (isSame ? ["guid-1"] : ["guid-1", "guid-2"]))
    }

    /// Without an ID in the token, the profile ID decides, and with neither the current account continues.
    @Test(arguments: [(1, 1), (2, 2), (nil, 1)] as [(Int?, Int)]) func aTokenWithoutAnIDFallsBackToTheProfile(profile: Int?, count: Int) async throws {
        await importer.importRecent()
        importer.disconnectGarmin()
        (guid, self.profile) = (nil, profile)
        try await source.connect(key: "new key")
        #expect(source.isAvailable)
        #expect(try accounts.count == count)
        #expect(source.progress.historyDone == (count == 1))
    }

    /// Data stored before Grada read the token's ID: the profile ID links it, or shows it's another account's.
    @Test(arguments: [1, 2]) func anAccountWithoutATokenIDIsLinked(profile: Int) async throws {
        guid = nil
        await importer.importRecent()
        importer.disconnectGarmin()
        (guid, self.profile) = ("guid-\(profile)", profile)
        try await source.connect(key: "new key")
        #expect(try accounts.map(\.serviceID) == (profile == 1 ? ["guid-1"] : [nil, "guid-2"]))
        #expect(try accounts.map(\.profileID) == (profile == 1 ? ["1"] : ["1", "2"]))
    }

    /// A lookup that fails could mix two accounts, so the key isn't kept.
    @Test func aKeyWhoseAccountCantBeLookedUpIsntKept() async throws {
        guid = nil
        await importer.importRecent()
        importer.disconnectGarmin()
        failing = "service"
        await #expect(throws: GarminFailure.self) { try await source.connect(key: "new key") }
        #expect(keys.key == nil)
        #expect(!source.isConnected)
        #expect(try accounts.count == 1)
    }

    /// iOS stops the app while a new key is checked: the next launch has the key, and the account before is still current.
    @Test(arguments: [true, false]) func aKeyWhoseCheckWasInterruptedFindsItsAccount(isSame: Bool) async throws {
        await importer.importRecent()
        importer.disconnectGarmin()
        keys.key = "new key"
        if !isSame { (guid, profile, steps) = ("guid-2", 2, 5_000) }
        let next = relaunched()
        #expect(next.isAvailable)
        let launch = HealthImporter(sources: [next], fitFiles: try .inMemory(), container: results)
        await launch.importRecent()
        #expect(next.progress.historyDone == isSame)
        #expect(try accounts.filter(\.isCurrent).map(\.serviceID) == [isSame ? "guid-1" : "guid-2"])
        #expect(try days.map(\.steps) == [isSame ? 9_000 : 5_000])
        #expect(try records.filter { $0.account == "first" && $0.kind == "daily" }.allSatisfy { String(decoding: $0.payload, as: UTF8.self).contains("9000") })
    }

    /// The first key, stopped the same way, imports on every launch after.
    @Test func aFirstKeyWhoseCheckWasInterruptedKeepsImporting() async throws {
        let fresh = try ModelStores.makeInMemoryContainer(for: .garmin)
        for _ in 0..<2 {
            let next = GarminSource(container: fresh, keyStore: keys, transport: { [unowned self] request in
                let (status, body) = respond(request)
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }, defaults: defaults)
            #expect(next.isAvailable)
            try await next.fetch(DateInterval(start: date(-2), end: date(1)), scope: .changes)
        }
        #expect(try ModelContext(fresh).fetch(FetchDescriptor<GarminAccount>()).map(\.serviceID) == ["guid-1"])
    }

    /// Whatever let another account's data in, it isn't saved under this one (#339).
    @Test func dataGarminNamesAnotherAccountsIsRefused() async throws {
        await importer.importRecent()
        let before = try records.map(\.payload)
        (profile, steps) = (2, 5_000)
        await #expect(throws: AccountMismatch.self) {
            try await source.fetch(DateInterval(start: date(-2), end: date(1)), scope: .changes)
        }
        #expect(try records.map(\.payload) == before)
        #expect(try accounts.map(\.profileID) == ["1"])
    }
}
