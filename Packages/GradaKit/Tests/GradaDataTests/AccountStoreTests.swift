import Foundation
@testable import GradaData
import GradaDomain
import SwiftData
import Testing

/// Accounts work for any service Grada reads directly (#339). This one is invented, and only its sign-in names the account.
@MainActor struct AccountStoreTests {
    private let container: ModelContainer
    private let store: ServiceStore
    private let calendar = Calendar.current

    init() throws {
        container = try ModelContainer(for: Schema([ServiceAccount.self, ServiceRecord.self, ServiceState.self]),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        store = ServiceStore(modelContainer: container)
    }

    private func connected() -> ConnectedAccount<ServiceStore> { ConnectedAccount(store: store, container: container) }

    private func signIn(_ account: ConnectedAccount<ServiceStore>, as user: String?) async throws -> String {
        account.credentialsChanged()
        return try await account.current(calendar: calendar, now: .now, serviceID: { user })
    }

    @Test func eachAccountKeepsItsRecordsAndProgress() async throws {
        let account = connected()
        let first = try await signIn(account, as: "user-1")
        try await store.save(day: "2026-12-01", account: first)
        account.progress.historyDone = true
        #expect(try await store.mustClearResults() == false, "No account before it")

        let second = try await signIn(account, as: "user-2")
        #expect(second != first)
        #expect(!account.progress.historyDone)
        #expect(try await store.mustClearResults())
        #expect(try await store.allDays(calendar: calendar).isEmpty)

        #expect(try await signIn(account, as: "user-1") == first)
        #expect(account.progress.historyDone, "Continues where it stopped")
        #expect(try await store.pendingDays() == ["2026-12-01"], "Its results are made again")
    }

    @Test func anAccountTheServiceDoesntNameContinues() async throws {
        let account = connected()
        let first = try await signIn(account, as: "user-1")
        #expect(try await signIn(account, as: nil) == first)
    }

    /// After a launch the account is looked up again, once.
    @Test func aLaunchLooksUpTheAccountOnce() async throws {
        let first = try await signIn(connected(), as: "user-1")
        let relaunched = connected()
        #expect(relaunched.id == first)
        var lookups = 0
        var found = Set<String>()
        for _ in 0..<2 {
            found.insert(try await relaunched.current(calendar: calendar, now: .now, serviceID: { lookups += 1; return "user-2" }))
        }
        #expect(lookups == 1)
        #expect(found.count == 1 && !found.contains(first))
    }

    /// A lookup that began before another sign-in mustn't choose the account.
    @Test func aLookupWithEarlierCredentialsIsDropped() async throws {
        let account = connected()
        let first = try await signIn(account, as: "user-1")
        account.credentialsChanged()
        await #expect(throws: CancellationError.self) {
            try await account.current(calendar: calendar, now: .now, serviceID: { account.credentialsChanged(); return "user-2" })
        }
        #expect(account.id == first)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<ServiceAccount>()) == 1)
    }

    @Test func dataReadForAnEarlierAccountIsRefused() async throws {
        let account = connected()
        let first = try await signIn(account, as: "user-1")
        _ = try await signIn(account, as: "user-2")
        await #expect(throws: CancellationError.self) { try await store.save(day: "2026-12-01", account: first) }
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<ServiceRecord>()) == 0)
    }
}

@Model
nonisolated final class ServiceAccount: AccountRow {
    var id: String
    var serviceID: String?
    var profileID: String?
    var isCurrent: Bool
    var added: Date

    init(id: String, serviceID: String?, profileID: String?, added: Date) {
        self.id = id
        self.serviceID = serviceID
        self.profileID = profileID
        self.added = added
        isCurrent = true
    }
}

@Model
nonisolated final class ServiceRecord {
    var account: String
    var day: String

    init(account: String, day: String) {
        self.account = account
        self.day = day
    }
}

@Model
nonisolated final class ServiceState: ImportStateRow {
    var name: String
    var value: Data

    init(name: String, value: Data) {
        self.name = name
        self.value = value
    }
}

@ModelActor
actor ServiceStore: AccountStore {
    typealias Account = ServiceAccount
    typealias StateRow = ServiceState
    static let resultsVersion = 1

    func days(of account: String, calendar: Calendar) throws -> Set<String> {
        Set(try modelContext.fetch(FetchDescriptor<ServiceRecord>(predicate: #Predicate { $0.account == account })).map(\.day))
    }

    func pendingDays() throws -> Set<String> { Set(try pending.days.keys) }

    func save(day: String, account: String) throws {
        try modelContext.commit {
            try requireOwner(account)
            modelContext.insert(ServiceRecord(account: account, day: day))
            try addPending([day])
        }
    }
}
