import Foundation
import GradaDomain
import Observation
import SwiftData

nonisolated struct ZeppSession: Codable, Equatable {
    var host: ZeppHost
    var userID: String
    var token: String
}

/// One of the requests #338 lists. Each asks for little: on some networks a response from Zepp stalls for good after its first
/// kilobytes. There a month of HRV, 23 KB, never arrived, while responses up to 11 KB did.
nonisolated struct ZeppRequest {
    let name: String
    /// See `ZeppResponse.month`.
    var month = ""
    /// The days asked for.
    var start = Date.distantPast, end = Date.distantFuture
    let path: String
    var query: [String: String] = [:]

    func urlRequest(_ session: ZeppSession) -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = session.host.rawValue
        components.path = path
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        // Zepp answers within 2 seconds, so a longer wait means the response stalled or the connection is lost.
        request.timeoutInterval = 10
        request.setValue(session.token, forHTTPHeaderField: "apptoken")
        request.setValue("web", forHTTPHeaderField: "appPlatform")
        request.setValue("com.xiaomi.hm.health", forHTTPHeaderField: "appname")
        return request
    }

    static let eventLimit = 1000

    /// Which days have data, with each day's sleep and totals.
    static let summary = "band_summary"

    static func summary(_ days: DateInterval, userID: String, calendar: Calendar) -> ZeppRequest {
        band(summary, "summary", days, userID: userID, calendar: calendar)
    }

    private static func band(_ name: String, _ type: String, _ days: DateInterval, userID: String, calendar: Calendar) -> ZeppRequest {
        let first = DayKey.make(days.start, calendar: calendar)
        return ZeppRequest(name: name, month: first, start: days.start, end: days.end, path: "/v1/data/band_data.json", query: [
            "query_type": type, "device_type": "android_phone", "userid": userID, "from_date": first,
            "to_date": DayKey.make(calendar.dayStart(byAdding: -1, to: days.end), calendar: calendar),
        ])
    }

    private static func events(_ type: String, _ subType: String?, path: String = "/v2/users/me/events", _ days: DateInterval,
                               calendar: Calendar) -> ZeppRequest {
        var query = ["eventType": type, "from": milliseconds(days.start), "to": milliseconds(days.end), "limit": "\(eventLimit)"]
        query["subType"] = subType
        return ZeppRequest(name: type, month: DayKey.make(days.start, calendar: calendar), start: days.start, end: days.end,
                           path: path, query: query)
    }

    /// Days per request that keep a response under about 9 KB: a day of minutes takes 4 KB, a night of HRV 2.3 KB.
    static let minutesDays = 2, hrvDays = 4

    /// Every minute of up to `minutesDays` days.
    static func minutes(_ days: DateInterval, userID: String, calendar: Calendar) -> ZeppRequest {
        band("band_data", "detail", days, userID: userID, calendar: calendar)
    }

    static func hrv(_ days: DateInterval, calendar: Calendar) -> ZeppRequest { events("HRVRMSSD", "real_data", days, calendar: calendar) }

    /// The data that stays small for a whole week.
    static func week(_ week: DateInterval, userID: String, calendar: Calendar) -> [ZeppRequest] {
        [events("hrv_sdnn", "real_data", week, calendar: calendar), events("RespiratoryRate", "real_data", week, calendar: calendar),
         events("readiness", "watch_score", week, calendar: calendar),
         events("blood_oxygen", nil, path: "/users/\(userID)/events", week, calendar: calendar)]
    }

    /// `month` in parts of `days` days, newest first; the last part can be shorter. Always the same parts, so a request
    /// replaces what's stored.
    static func parts(of month: DateInterval, days: Int, calendar: Calendar) -> [DateInterval] {
        var parts: [DateInterval] = [], start = month.start
        while start < month.end {
            let end = min(calendar.dayStart(byAdding: days, to: start), month.end)
            parts.append(DateInterval(start: start, end: end))
            start = end
        }
        return parts.reversed()
    }

    static let workouts = "workouts"

    /// The page that starts at the workout `start`; empty for the newest.
    static func workouts(from start: String) -> ZeppRequest {
        ZeppRequest(name: workouts, month: start, path: "/v1/sport/run/history.json", query: start.isEmpty ? [:] : ["trackid": start])
    }

    private static func milliseconds(_ date: Date) -> String { String(Int64(date.timeIntervalSince1970 * 1000)) }
}

/// Asks iOS to let the app run on for a while, usually about 30 seconds, after it leaves the screen or the phone locks.
private nonisolated final class BackgroundTime: Sendable {
    private let done = DispatchSemaphore(value: 0)

    init() {
#if os(iOS)
        // The time lasts until the block returns. iOS calls it again with `true` when the time runs out.
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Zepp sync") { [done] isExpired in
            if isExpired { done.signal() } else { done.wait() }
        }
#endif
    }

    func end() { done.signal() }
}

/// See `ZeppCapturing`. The token is kept in this iPhone's Keychain, sent only to the chosen `ZeppHost`, and never logged.
@Observable
public final class ZeppCapture: ZeppCapturing {
    public private(set) var isConnected: Bool
    public private(set) var needsReconnect: Bool {
        didSet { defaults.set(needsReconnect, forKey: Self.needsReconnectKey) }
    }
    public private(set) var progress: String?
    public private(set) var lastSync: Date? {
        didSet { defaults.set(lastSync, forKey: Self.lastSyncKey) }
    }
    public private(set) var lastError: ZeppSyncError?

    /// Shortest time between syncs that nobody asked for, and how long a rate limit pauses all of them; as for Garmin.
    nonisolated static let refreshInterval: TimeInterval = 15 * 60
    /// The history ends after this many months in a row without any data, as Zepp doesn't say when it began. Long enough for
    /// a break from wearing the device.
    nonisolated static let emptyMonths = 6
    nonisolated static let maxMonths = 120, maxWorkoutPages = 100
    /// Data is read again until this many days after its last day, as a device can sync late: with every sync for
    /// `freshDays`, then once a day.
    nonisolated static let settleDays = 7, freshDays = 2
    /// How often a lost request is sent again, and how many in a row may stay lost before the sync stops.
    nonisolated static let retries = 2, maxLost = 3
    private static let needsReconnectKey = "zepp.needsReconnect"
    private static let lastSyncKey = "zepp.lastSync"
    private static let isUnfinishedKey = "zepp.isUnfinished"

    @ObservationIgnored private let store: ZeppCaptureStore
    @ObservationIgnored private let keyStore: any GarminKeyStoring
    @ObservationIgnored private let transport: GarminClient.Transport
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var isSyncing = false
    /// A sync was asked for while one ran.
    @ObservationIgnored private var askedAgain = false
    @ObservationIgnored private var pausedUntil: Date?
    /// Requests that got no answer in the running sync: the ones since the last answer, and whether there were any.
    @ObservationIgnored private var lostInARow = 0
    @ObservationIgnored private var hasLost = false
    /// Kept across launches, as iOS can end a suspended app.
    @ObservationIgnored private var isUnfinished: Bool {
        get { defaults.bool(forKey: Self.isUnfinishedKey) }
        set { defaults.set(newValue, forKey: Self.isUnfinishedKey) }
    }

    private enum Outcome {
        case finished
        /// The connection was lost, as when iOS suspends the app, or the session changed.
        case interrupted
        /// Zepp rejected the token or asked to slow down.
        case refused
    }

    /// A connection of its own for every request, since a stall comes after so many kilobytes on one connection. Keeps no
    /// cookies and follows no redirect, so the token can't reach another host.
    static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let session = URLSession(configuration: .ephemeral, delegate: GarminNoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ZeppFailure.http(0) }
        return (data, http)
    }

    init(container: ModelContainer, keyStore: any GarminKeyStoring = GarminKeyStore(service: "Grada.ZeppCaptureSession"),
         transport: @escaping GarminClient.Transport = ZeppCapture.send, timeZone: TimeZone = .autoupdatingCurrent,
         defaults: UserDefaults = .standard, now: @escaping () -> Date = { .now }) {
        store = ZeppCaptureStore(modelContainer: container)
        self.keyStore = keyStore
        self.transport = transport
        // Zepp's dates are Gregorian, whatever calendar the phone shows.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
        self.defaults = defaults
        self.now = now
        isConnected = keyStore.key != nil
        needsReconnect = defaults.bool(forKey: Self.needsReconnectKey)
        lastSync = defaults.object(forKey: Self.lastSyncKey) as? Date
    }

    private var session: ZeppSession? {
        keyStore.key.flatMap { try? JSONDecoder().decode(ZeppSession.self, from: Data($0.utf8)) }
    }

    public func connect(host: ZeppHost, userID: String, token: String) async throws {
        let session = ZeppSession(host: host, userID: userID.trimmingCharacters(in: .whitespacesAndNewlines),
                                  token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !session.userID.isEmpty, !session.token.isEmpty else { throw ZeppFailure.missingSession }
        let today = calendar.dateInterval(of: .day, for: now())!
        _ = try await send(.summary(today, userID: session.userID, calendar: calendar), session)
        try keyStore.save(String(decoding: try JSONEncoder().encode(session), as: UTF8.self))
        isConnected = true
        needsReconnect = false
        lastError = nil
        pausedUntil = nil
    }

    /// A sync that runs stops before its next request, and doesn't save the response it waits for.
    public func disconnect() {
        keyStore.delete()
        isConnected = false
        needsReconnect = false
        lastSync = nil
        lastError = nil
    }

    /// Syncs if the last one is old enough, or didn't finish. Called whenever the app has imported from other sources.
    public func syncIfDue() async {
        if !isSyncing, !isUnfinished, let lastSync, (0..<Self.refreshInterval).contains(now().timeIntervalSince(lastSync)) { return }
        await syncNow()
    }

    public func syncNow() async {
        // iOS may have suspended the app during a request. Back on screen, this can be called before that request fails.
        guard !isSyncing else { return askedAgain = true }
        isSyncing = true
        let backgroundTime = BackgroundTime()
        defer {
            backgroundTime.end()
            isSyncing = false
            progress = nil
        }
        var outcome: Outcome
        repeat {
            askedAgain = false
            outcome = await sync()
        } while askedAgain && outcome == .interrupted
    }

    /// What a running sync knows.
    private struct Progress {
        let session: ZeppSession
        var saved: [String: [String: ZeppCaptureStore.Saved]]
        /// Data that Zepp refused in this sync, so not every week asks for it again.
        var refused = Set<String>()
    }

    /// Reads the workouts, then week by week, newest first, what isn't stored yet or may still change. Each response is
    /// saved as it arrives, so the next sync goes on where one stopped.
    private func sync() async -> Outcome {
        guard let session, !needsReconnect else { return .refused }
        if let pausedUntil, pausedUntil > now() { return .refused }
        // An interrupted sync is due again at once.
        isUnfinished = true
        lastError = nil
        lostInARow = 0
        hasLost = false
        do {
            let (store, account) = (store, session.userID)
            var state = Progress(session: session, saved: try await offMainActor { try await store.saved(account: account) })
            try await syncWorkouts(session)
            var empty = 0
            var month = calendar.dateInterval(of: .month, for: now())!
            for _ in 0..<Self.maxMonths where empty < Self.emptyMonths {
                var hasData = false
                for week in ZeppRequest.parts(of: month, days: 7, calendar: calendar) where week.start <= now() {
                    if try await syncWeek(week, &state) { hasData = true }
                }
                empty = hasData ? 0 : empty + 1
                month = calendar.dateInterval(of: .month, for: calendar.dayStart(byAdding: -1, to: month.start))!
            }
            lastSync = now()
            isUnfinished = hasLost
            return .finished
        } catch ZeppFailure.rejected {
            needsReconnect = true
            return .refused
        } catch ZeppFailure.rateLimited {
            pausedUntil = now().addingTimeInterval(Self.refreshInterval)
            return .refused
        } catch {
            return .interrupted
        }
    }

    /// Returns false for a week without data, which nothing more is asked about.
    private func syncWeek(_ week: DateInterval, _ state: inout Progress) async throws -> Bool {
        let account = state.session.userID
        // Unknown if it didn't arrive: the history mustn't end there.
        guard let summary = try await current(.summary(week, userID: account, calendar: calendar), &state) else { return true }
        guard !summary.days.isEmpty else { return false }
        for days in ZeppRequest.parts(of: week, days: ZeppRequest.hrvDays, calendar: calendar) where days.start <= now() {
            _ = try await current(.hrv(days, calendar: calendar), &state)
        }
        for days in ZeppRequest.parts(of: week, days: ZeppRequest.minutesDays, calendar: calendar)
        where !summary.days.isDisjoint(with: calendar.dayKeys(in: days)) {
            _ = try await current(.minutes(days, userID: account, calendar: calendar), &state)
        }
        for request in ZeppRequest.week(week, userID: account, calendar: calendar) { _ = try await current(request, &state) }
        return true
    }

    /// The stored response, read first if it's missing or may have changed; nil if Zepp refuses it or it doesn't arrive.
    private func current(_ request: ZeppRequest, _ state: inout Progress) async throws -> ZeppCaptureStore.Saved? {
        let settled = calendar.dayStart(byAdding: Self.settleDays, to: request.end)
        let stored = state.saved[request.name]
        if let response = stored?[request.month] {
            let isFresh = request.end > calendar.date(byAdding: .day, value: -Self.freshDays, to: now())!
            let isRecent = response.fetchedAt > calendar.date(byAdding: .day, value: -1, to: now())!
            if response.fetchedAt >= settled || (!isFresh && isRecent) { return response }
        }
        // The first version read whole months.
        if let month = stored?[String(request.month.prefix(7))], month.fetchedAt >= settled { return month }
        guard !state.refused.contains(request.name) else { return nil }
        let lostBefore = lostInARow
        guard let new = try await read(request, state.session) else {
            if lostInARow == lostBefore { state.refused.insert(request.name) }
            return nil
        }
        state.saved[request.name, default: [:]][request.month] = new.saved
        return new.saved
    }

    private func syncWorkouts(_ session: ZeppSession) async throws {
        var starts: Set<String> = [], next: String? = ""
        while let start = next, starts.count < Self.maxWorkoutPages, starts.insert(start).inserted {
            guard let page = try await read(.workouts(from: start), session) else { return }
            next = ZeppJSON.nextWorkout(page.data)
        }
        let (store, account, pages) = (store, session.userID, starts)
        try await offMainActor { try await store.keepWorkoutPages(pages, account: account) }
    }

    /// Reads and saves one response. Nil if Zepp refuses only this request, or if it stays lost; anything else that fails,
    /// or `maxLost` lost requests in a row, ends the sync.
    private func read(_ request: ZeppRequest, _ session: ZeppSession) async throws -> (data: Data, saved: ZeppCaptureStore.Saved)? {
        let title = "\(request.name) \(request.month)".trimmingCharacters(in: .whitespaces)
        guard self.session == session else { throw CancellationError() }
        progress = title
        do {
            let data = try await sendAgainIfLost(request, session)
            lostInARow = 0
            guard self.session == session else { throw CancellationError() }
            let (store, now) = (store, now())
            return (data, try await offMainActor {
                try await store.save(data, account: session.userID, name: request.name, month: request.month, now: now)
            })
        } catch {
            // After disconnecting there's nothing to report.
            guard self.session == session else { throw CancellationError() }
            lastError = ZeppSyncError(request: title, error: error)
            if case ZeppFailure.http = error { return nil }
            guard (error as? URLError)?.code == .timedOut else { throw error }
            hasLost = true
            lostInARow += 1
            guard lostInARow < Self.maxLost else { throw error }
            return nil
        }
    }

    /// A response can stall, and iOS can suspend the app during a request, which then fails once the app is back: its
    /// connection is gone, or its time ran out meanwhile.
    private func sendAgainIfLost(_ request: ZeppRequest, _ session: ZeppSession) async throws -> Data {
        for _ in 0..<Self.retries {
            do {
                return try await send(request, session)
            } catch let error as URLError where [.networkConnectionLost, .timedOut].contains(error.code) {
                guard self.session == session else { throw CancellationError() }
            }
        }
        return try await send(request, session)
    }

    private func send(_ request: ZeppRequest, _ session: ZeppSession) async throws -> Data {
        let (data, response) = try await transport(request.urlRequest(session))
        switch response.statusCode {
        case 200: return data
        case 401: throw ZeppFailure.rejected
        case 429: throw ZeppFailure.rateLimited
        default: throw ZeppFailure.http(response.statusCode)
        }
    }
}

extension DataStores {
    /// Nil if its store can't be opened.
    public func zeppCapture() -> ZeppCapture? {
        (try? ZeppCaptureStore.makeContainer(inMemory: isInMemory)).map { ZeppCapture(container: $0) }
    }
}
