import Foundation
import GradaData

nonisolated extension GarminClient.Failure {
    var text: String {
        switch self {
        case .noKey: String(localized: "No Garmin key is saved.")
        case .keyRejected: String(localized: "Garmin didn't accept the key. It may have expired or been deleted.")
        case .rateLimited: String(localized: "Garmin asked Grada to slow down. Grada will try again later.")
        case .http(let status): String(localized: "Garmin answered with HTTP \(status).")
        case .notGarminToken: String(localized: "Garmin's answer didn't contain a token.")
        }
    }
}

nonisolated extension GarminSyncError {
    /// "Daily summaries: Garmin answered with HTTP 500."
    var text: String { "\(request.title): \(cause.text)" }
}

nonisolated extension GarminSyncError.Request {
    var title: String {
        switch self {
        case .dailySummaries: String(localized: "Daily summaries")
        case .sleep: String(localized: "Sleep")
        case .hrv: String(localized: "HRV")
        case .activities: String(localized: "Activities")
        case .heartRate: String(localized: "Heart rate")
        }
    }
}

nonisolated extension GarminSyncError.Cause {
    var text: String {
        switch self {
        case .garmin(let failure): return failure.text
        case .unexpectedData(let path, let detail):
            let location = path.isEmpty ? String(localized: "top level") : path
            return String(localized: "unexpected data at \(location): \(detail)")
        case .other(let error): return error.localizedDescription
        }
    }
}
