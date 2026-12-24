import Foundation
import GradaDomain

nonisolated extension HRVSourceSummary {
    /// "Apple Watch · Apple Health": the origins as stored, then the connection's name, from `names` by ID.
    public static func label(_ source: NightSource, names: [String: String]) -> String {
        let connection = names[source.connection] ?? source.connection
        let origins = source.origins.filter { $0 != connection }
        return origins.isEmpty ? connection : (origins + [connection]).joined(separator: " · ")
    }
}
