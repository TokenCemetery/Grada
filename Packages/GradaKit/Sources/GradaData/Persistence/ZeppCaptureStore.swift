import Foundation
import SwiftData

/// One whole response from Zepp, byte for byte (#338).
@Model
nonisolated final class ZeppResponse {
    /// Zepp's user ID.
    var account: String
    /// `ZeppRequest.name`.
    var name: String
    /// The first day asked for, "yyyy-MM-dd", or in responses saved by the first version the month, "yyyy-MM". For workouts,
    /// the `trackid` the page starts from, empty for the first page.
    var month: String
    var payload: Data
    var fetchedAt: Date
    /// See `ZeppJSON.hasRecords`. True for responses saved before this was stored.
    var hasRecords: Bool = true

    init(account: String, name: String, month: String, payload: Data, fetchedAt: Date, hasRecords: Bool) {
        self.account = account
        self.name = name
        self.month = month
        self.payload = payload
        self.fetchedAt = fetchedAt
        self.hasRecords = hasRecords
    }
}

nonisolated enum ZeppJSON {
    /// Whether a list in `payload` holds anything, at the top level or inside one of its objects, such as `data`.
    static func hasRecords(_ payload: Data) -> Bool {
        func isFilled(_ value: Any) -> Bool { (value as? [Any])?.isEmpty == false }
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return false }
        return object.values.contains { isFilled($0) || ($0 as? [String: Any])?.values.contains(where: isFilled) == true }
    }

    /// The days a `band_data` response has.
    static func days(_ payload: Data) -> Set<String> {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let days = object["data"] as? [[String: Any]] else { return [] }
        return Set(days.compactMap { $0["date_time"] as? String })
    }

    /// The `trackid` that the next page of workouts starts from; nil on the last page.
    static func nextWorkout(_ payload: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let next = (object["data"] as? [String: Any])?["next"],
              let id = (next as? NSNumber)?.int64Value ?? (next as? String).flatMap({ Int64($0) }), id > 0 else { return nil }
        return String(id)
    }
}

/// Kept in a file of its own, apart from `ModelStores.Source`, so it can be dropped once the real connector has its store.
@ModelActor
actor ZeppCaptureStore {
    @MainActor static func makeContainer(inMemory: Bool, in directory: URL = .applicationSupportDirectory) throws -> ModelContainer {
        let schema = Schema([ZeppResponse.self])
        let configuration = inMemory
            ? ModelConfiguration("ZeppCapture", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            : ModelConfiguration("ZeppCapture", schema: schema, url: try ModelStores.makeHealthDirectory(in: directory).appending(path: "ZeppCapture.store"),
                                 cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: configuration)
    }

    struct Saved {
        var fetchedAt: Date
        /// For `ZeppRequest.summary` only: the days with data.
        var days: Set<String> = []
    }

    private func saved(_ response: ZeppResponse) -> Saved {
        Saved(fetchedAt: response.fetchedAt, days: response.name == ZeppRequest.summary ? ZeppJSON.days(response.payload) : [])
    }

    /// What's stored for `account`, by name and month, without the payloads.
    func saved(account: String) throws -> [String: [String: Saved]] {
        var responses = FetchDescriptor<ZeppResponse>(predicate: #Predicate { $0.account == account })
        responses.propertiesToFetch = [\.name, \.month, \.fetchedAt]
        return try modelContext.fetch(responses).reduce(into: [:]) {
            $0[$1.name, default: [:]][$1.month] = saved($1)
        }
    }

    /// Replaces the response to the same request, so reading it again adds no copies. A response without records doesn't
    /// replace one that has some: an error can come as HTTP 200 too.
    func save(_ payload: Data, account: String, name: String, month: String, now: Date) throws -> Saved {
        try modelContext.commit {
            let hasRecords = ZeppJSON.hasRecords(payload)
            let stored = try modelContext.fetch(FetchDescriptor<ZeppResponse>(predicate: #Predicate {
                $0.account == account && $0.name == name && $0.month == month
            })).first
            guard let stored else {
                let response = ZeppResponse(account: account, name: name, month: month, payload: payload, fetchedAt: now,
                                            hasRecords: hasRecords)
                modelContext.insert(response)
                return saved(response)
            }
            stored.fetchedAt = now
            if hasRecords || !ZeppJSON.hasRecords(stored.payload) {
                stored.payload = payload
                stored.hasRecords = hasRecords
            }
            return saved(stored)
        }
    }

    /// Deletes the pages of workouts that start elsewhere than `starts`: a new workout moves where later pages start.
    func keepWorkoutPages(_ starts: Set<String>, account: String) throws {
        let name = ZeppRequest.workouts
        try modelContext.commit {
            for page in try modelContext.fetch(FetchDescriptor<ZeppResponse>(predicate: #Predicate {
                $0.account == account && $0.name == name
            })) where !starts.contains(page.month) { modelContext.delete(page) }
        }
    }
}
