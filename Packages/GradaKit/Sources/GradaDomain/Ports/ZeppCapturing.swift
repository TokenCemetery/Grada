import Foundation

/// Zepp's API hosts; the account's region decides which one has its data.
public nonisolated enum ZeppHost: String, CaseIterable, Codable, Sendable {
    case eu = "api-mifit-de2.zepp.com"
    case us2 = "api-mifit-us2.zepp.com"
    case us3 = "api-mifit-us3.zepp.com"
}

public nonisolated enum ZeppCookies {
    /// What Zepp's website keeps after sign-in; nil until both cookies are there. Other sites' cookies are ignored.
    public static func credentials(in cookies: [HTTPCookie]) -> (userID: String, token: String)? {
        let own = cookies.filter { cookie in
            ["huami.com", "zepp.com"].contains { cookie.domain == $0 || cookie.domain.hasSuffix(".\($0)") }
        }
        func value(_ name: String) -> String? { own.first { $0.name == name && !$0.value.isEmpty }?.value }
        guard let userID = value("userid"), let token = value("apptoken") else { return nil }
        return (userID, token)
    }
}

public nonisolated enum ZeppFailure: Error, Equatable {
    case missingSession, rejected, rateLimited, http(Int)
}

/// A request that failed in the last sync.
public nonisolated struct ZeppSyncError: Sendable {
    /// Zepp's name for the data, and the month.
    public let request: String
    public let error: any Error

    public init(request: String, error: any Error) {
        self.request = request
        self.error = error
    }
}

/// Saves the user's own Zepp data as Zepp's cloud sends it, to study before a connector is designed (#338). No card
/// reads it.
@MainActor
public protocol ZeppCapturing: AnyObject {
    var isConnected: Bool { get }
    /// Zepp rejected the token. Syncs stop until the user signs in again.
    var needsReconnect: Bool { get }
    /// What the running sync is reading; nil when none runs.
    var progress: String? { get }
    var lastSync: Date? { get }
    /// Why the last sync failed or left something out; nil after one that got everything.
    var lastError: ZeppSyncError? { get }
    /// Saves the session once Zepp accepts it.
    func connect(host: ZeppHost, userID: String, token: String) async throws
    /// Reads the history that's still missing and the latest data, ignoring the 15-minute wait.
    func syncNow() async
    /// Deletes the session. Responses already saved stay.
    func disconnect()
}
