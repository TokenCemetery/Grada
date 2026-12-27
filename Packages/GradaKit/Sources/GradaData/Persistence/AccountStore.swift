import Foundation
import GradaDomain
import SwiftData

/// An account at a service Grada reads directly. Each such source has its own model for it, in its own store. Two
/// accounts' histories never mix (#339).
nonisolated protocol AccountRow: PersistentModel {
    /// Grada's own ID, which records and import progress are kept under.
    var id: String { get }
    /// The service's ID for the account behind the user's key or sign-in; nil until the service names it.
    var serviceID: String? { get set }
    /// A second ID, for a service whose data names the account in another way; nil if it doesn't, or not yet.
    var profileID: String? { get set }
    /// The account results are made from: the connected one, or the last one after disconnecting.
    var isCurrent: Bool { get set }
    init(id: String, serviceID: String?, profileID: String?, added: Date)
}

/// Data to be saved names another account than the one it would be saved under.
nonisolated struct AccountMismatch: Error {}

/// A raw store whose records belong to accounts.
protocol AccountStore: RawStore {
    associatedtype Account: AccountRow
    /// The days `account` has stored data for that has results.
    func days(of account: String, calendar: Calendar) throws -> Set<String>
}

extension AccountStore {
    private func accounts() throws -> [Account] { try modelContext.fetch(FetchDescriptor<Account>()) }

    // Filtered here, not in the store: a predicate can't use a protocol's property, and there are only a few accounts.
    func currentAccount() throws -> Account? { try accounts().first(where: \.isCurrent) }

    func allDays(calendar: Calendar) throws -> Set<String> {
        try currentAccount().map { try days(of: $0.id, calendar: calendar) } ?? []
    }

    /// Whether `serviceID` alone can't tell which account it is, so its profile ID is needed too: the service named none,
    /// or data was stored before its account's ID was known.
    func needsProfileID(serviceID: String?) throws -> Bool {
        let accounts = try accounts()
        if let serviceID, accounts.contains(where: { $0.serviceID == serviceID }) { return false }
        return accounts.contains { serviceID == nil || $0.serviceID == nil }
    }

    /// Makes the account with these IDs the current one, and returns its `id`. The current account continues if nothing
    /// says it's another one; an account not seen before starts with no history.
    func useAccount(serviceID: String?, profileID: String?, calendar: Calendar, now: Date) throws -> String {
        let accounts = try accounts()
        func fits(_ stored: String?, _ id: String?) -> Bool { stored == nil || id == nil || stored == id }
        let known = accounts.first { serviceID != nil && $0.serviceID == serviceID }
            ?? accounts.first { profileID != nil && $0.profileID == profileID && fits($0.serviceID, serviceID) }
            ?? accounts.first { $0.isCurrent && fits($0.serviceID, serviceID) && fits($0.profileID, profileID) }
        let account = known ?? Account(id: UUID().uuidString, serviceID: serviceID, profileID: profileID, added: now)
        try modelContext.commit {
            if account.serviceID == nil, let serviceID { account.serviceID = serviceID }
            if account.profileID == nil, let profileID { account.profileID = profileID }
            try switchTo(account, calendar: calendar)
        }
        return account.id
    }

    /// Results of the account before are cleared, then made from `account`'s records. For use inside
    /// `ModelContext.commit`.
    private func switchTo(_ account: Account, calendar: Calendar) throws {
        let previous = try currentAccount()
        guard previous?.id != account.id else { return }
        previous?.isCurrent = false
        if account.modelContext == nil { modelContext.insert(account) }
        account.isCurrent = true
        var pending = PendingDays()
        pending.version = Self.resultsVersion
        pending.revision = try self.pending.revision + 1
        pending.clearsFirst = previous != nil
        pending.add(try days(of: account.id, calendar: calendar))
        try setPending(pending)
    }

    /// Call inside `ModelContext.commit`, before saving data read for `account`. Throws if it's no longer the current one,
    /// or `AccountMismatch` if the `profileIDs` the data names are another account's.
    func requireOwner(_ account: String, profileIDs: Set<String> = []) throws {
        guard let owner = try currentAccount(), owner.id == account else { throw CancellationError() }
        guard let profileID = profileIDs.first else { return }
        let known = try accounts().first { $0.profileID == profileID }
        guard profileIDs.count == 1, known?.id == owner.id || (known == nil && owner.profileID == nil) else { throw AccountMismatch() }
        owner.profileID = profileID
    }
}

/// Which account a source's key or sign-in belongs to, and that account's import progress.
final class ConnectedAccount<Store: AccountStore> {
    /// The current account, once there is one.
    private(set) var id: String?
    /// Whether `id` is known to be the credentials' account. Not at launch: iOS may have stopped the app while new
    /// credentials were checked.
    private var isConfirmed = false
    /// Counts credential changes, so a lookup that began with earlier ones can't choose the account.
    private var changes = 0
    private let store: Store
    private let progressStore: ProgressStore<Store.StateRow>

    init(store: Store, container: ModelContainer) {
        self.store = store
        progressStore = ProgressStore(container: container)
        id = (try? ModelContext(container).fetch(FetchDescriptor<Store.Account>()))?.first(where: \.isCurrent)?.id
    }

    /// Per account, so another account starts from nothing and a known one continues.
    var progress: ImportProgress {
        get { id.map { progressStore[progressName($0)] } ?? ImportProgress() }
        set { if let id { progressStore[progressName(id)] = newValue } }
    }

    private func progressName(_ account: String) -> String { "\(ImportStateName.progress).\(account)" }

    func credentialsChanged() {
        isConfirmed = false
        changes += 1
    }

    /// Has the next import look the account up again, after an `AccountMismatch`.
    func recheck() { isConfirmed = false }

    /// The account to save under. Looked up before the first import of each launch and after the credentials changed.
    /// `profileID` is asked only when `serviceID` can't tell; it throws if the service couldn't be asked, as a guess could
    /// mix two accounts.
    func current(calendar: Calendar, now: Date, serviceID: () async throws -> String?,
                 profileID: () async throws -> String? = { nil }) async throws -> String {
        if let id, isConfirmed { return id }
        let (store, change) = (store, changes)
        let service = try await serviceID()
        let needsProfile = try await offMainActor { try await store.needsProfileID(serviceID: service) }
        let profile = needsProfile ? try await profileID() : nil
        guard change == changes else { throw CancellationError() }
        let found = try await offMainActor {
            try await store.useAccount(serviceID: service, profileID: profile, calendar: calendar, now: now)
        }
        guard change == changes else { throw CancellationError() }
        id = found
        isConfirmed = true
        return found
    }
}
