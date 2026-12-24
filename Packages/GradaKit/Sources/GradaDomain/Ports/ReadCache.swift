import Foundation

/// Reads shared by every screen, so one asked again with the same arguments is answered once (#258). A morning
/// report alone asked for the same sleep, workouts and heart rate over a hundred times.
///
/// What's kept, and for how long:
/// - Stored days (daily values, nights, overnight vitals, workouts) until new data is saved or a new day begins:
///   "the last n days" are other days after midnight.
/// - Live reads that reach into the present (heart rate, sleep periods, highest heart rate) for `liveLifetime`
///   only, since samples keep arriving without a save.
/// - A workout's detail once it ended more than `liveLifetime` ago, and only the latest `detailLimit`: routes are big.
/// - Never a failure, so the next ask retries; never the profile, which Settings › Profile changes without a save.
public nonisolated final class ReadCache: @unchecked Sendable {
    public static let liveLifetime: TimeInterval = 60
    static let detailLimit = 24

    private struct Entry {
        let task: Task<Box, Error>
        /// Nil to keep it until `clear()`.
        let expires: Date?
        let isDetail: Bool
    }

    /// Results are the sources' own value types; the box only gets them through `Task`.
    private struct Box: @unchecked Sendable { let value: Any }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    /// Workout detail keys, oldest first.
    private var details: [String] = []
    private var day: Date?
    private var clears = 0
    private let calendar: Calendar
    private let now: @Sendable () -> Date
    private var reads = 0
    /// Reads actually made, not answered from here, for tests.
    var readCount: Int { lock.withLock { reads } }

    public init(calendar: Calendar = .autoupdatingCurrent, now: @escaping @Sendable () -> Date = { .now }) {
        self.calendar = calendar
        self.now = now
    }

    /// Advances with every `clear()`, so a source that read its rows earlier can tell they may be old (#336).
    public var generation: Int { lock.withLock { clears } }

    /// Drops everything: new data was saved, or the user asked to refresh.
    public func clear() {
        lock.withLock {
            entries = [:]
            details = []
            clears += 1
        }
    }

    /// `read`'s result, from an earlier ask when there is one. The read runs on its own task, so a caller that
    /// stops waiting doesn't cancel it for others waiting on it.
    /// With a `generation` that has passed, `read` is made for this caller alone: its rows may be older than the last
    /// save, so its result isn't kept for others, and what others kept isn't from its rows (#336).
    public func value<T>(_ key: String, lifetime: TimeInterval? = nil, isDetail: Bool = false, generation: Int? = nil,
                  _ read: @escaping @Sendable () async throws -> T) async throws -> T {
        let task: Task<Box, Error> = lock.withLock {
            if let generation, generation != clears {
                reads += 1
                return Task { Box(value: try await read()) }
            }
            let now = now()
            let today = calendar.startOfDay(for: now)
            if day != today { (entries, details, day) = ([:], [], today) }
            if let entry = entries[key], entry.expires.map({ $0 > now }) ?? true { return entry.task }
            reads += 1
            let task = Task<Box, Error> { Box(value: try await read()) }
            entries[key] = Entry(task: task, expires: lifetime.map { now.addingTimeInterval($0) }, isDetail: isDetail)
            if isDetail {
                details.append(key)
                if details.count > Self.detailLimit { entries[details.removeFirst()] = nil }
            }
            return task
        }
        do {
            return try await task.value.value as! T
        } catch {
            // Only this read's own entry: a newer one may have replaced it since.
            lock.withLock {
                if let entry = entries[key], entry.task == task { entries[key] = nil }
            }
            throw error
        }
    }
}
