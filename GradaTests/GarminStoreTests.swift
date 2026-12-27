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

    /// Who the key belongs to, nil when Garmin doesn't say; and yesterday's data.
    private var profile: Int? = 1
    private var steps: Int? = 9_000
    private var spO2 = true
    private var activityStart: String?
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
        context.insert(GarminAccount(id: "first", profileID: nil, added: .now))
        try context.save()
        results = try ModelStores.makeInMemoryContainer()
        var answer: ((URLRequest) -> (Int, String))!
        source = GarminSource(container: container, keyStore: keys, transport: { request in
            let (status, body) = answer(request)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        importer = HealthImporter(sources: [source], fitFiles: try .inMemory(), container: results)
        source.progress.historyDone = true
        activityStart = "\(day(-1)) 07:30:00"
        answer = { [unowned self] in respond($0) }
    }

    private func date(_ offset: Int) -> Date { calendar.dayStart(byAdding: offset, to: .now) }
    private func day(_ offset: Int) -> String { DayKey.make(date(offset), calendar: calendar) }

    private func respond(_ request: URLRequest) -> (Int, String) {
        if request.httpMethod == "POST" { return (200, "a.b.c") }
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
        return (200, "[]")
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
        #expect(!source.needsAccountChoice)
        #expect(source.progress.historyDone, "Continues where it stopped")
        await importer.syncGarmin()
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<GarminAccount>()) == 1)
        #expect(try days.map(\.steps) == [9_000])
    }

    @Test func twoAccountsNeverMix() async throws {
        await importer.importRecent()
        importer.disconnectGarmin()
        (profile, steps, activityStart) = (2, nil, nil)
        try await source.connect(key: "someone else's")
        #expect(!source.progress.historyDone)
        await importer.importRecent(.userRefresh)
        #expect(try days.map(\.steps) == [nil], "Only the new account's HRV")
        #expect(try workouts.isEmpty)

        // And back: the first account's data is still there, and only its.
        importer.disconnectGarmin()
        profile = 1
        try await source.connect(key: "the first again")
        await importer.rebuildResults()
        #expect(try days.map(\.steps) == [9_000])
        #expect(try workouts.count == 1)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<GarminAccount>()) == 2)
    }

    @Test(arguments: [true, false]) func anUnnamedAccountIsAskedAbout(isSame: Bool) async throws {
        await importer.importRecent()
        importer.disconnectGarmin()
        profile = nil
        try await source.connect(key: "new key")
        #expect(source.needsAccountChoice)
        #expect(!source.isAvailable, "Nothing is imported until the user answers")
        try await source.chooseAccount(isSame: isSame)
        #expect(source.isAvailable)
        #expect(source.progress.historyDone == isSame)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<GarminAccount>()) == (isSame ? 1 : 2))
    }

    /// Garmin names the account only after the user was asked: its ID decides over the answer.
    @Test(arguments: [true, false]) func garminsIDDecidesOverTheAnswer(isSame: Bool) async throws {
        await importer.importRecent()
        importer.disconnectGarmin()
        profile = nil
        try await source.connect(key: "new key")
        #expect(source.needsAccountChoice)
        // The answer is wrong both times: "same" for another account, "another" for the same one.
        profile = isSame ? 2 : 1
        try await source.chooseAccount(isSame: isSame)
        #expect(source.progress.historyDone == !isSame)
        let accounts = try ModelContext(container).fetch(FetchDescriptor<GarminAccount>())
        #expect(accounts.compactMap(\.profileID).sorted() == (isSame ? ["1", "2"] : ["1"]))
        #expect(accounts.filter(\.isCurrent).map(\.profileID) == [isSame ? "2" : "1"])
    }
}
