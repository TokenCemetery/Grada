import Foundation
import GradaDomain

nonisolated extension GarminFailure {
    var text: String {
        switch self {
        case .noKey: String(localized: "No Garmin key is saved.", bundle: .module)
        case .keyRejected: String(localized: "Garmin didn't accept the key. It may have expired or been deleted.", bundle: .module)
        case .rateLimited: String(localized: "Garmin asked Grada to slow down. Grada will try again later.", bundle: .module)
        case .http(let status): String(localized: "Garmin answered with HTTP \(status).", bundle: .module)
        case .notGarminToken: String(localized: "Garmin's answer didn't contain a token.", bundle: .module)
        }
    }
}

nonisolated extension GarminSyncError {
    /// "Daily summaries: Garmin answered with HTTP 500."
    public var text: String { "\(request.title): \(cause.text)" }
}

nonisolated extension GarminSyncError.Request {
    var title: String {
        switch self {
        case .dailySummaries: String(localized: "Daily summaries", bundle: .module)
        case .sleep: String(localized: "Sleep", bundle: .module)
        case .hrv: String(localized: "HRV", bundle: .module)
        case .activities: String(localized: "Activities", bundle: .module)
        case .heartRate: String(localized: "Heart rate", bundle: .module)
        }
    }
}

nonisolated extension GarminSyncError.Cause {
    public var text: String {
        switch self {
        case .garmin(let failure): return failure.text
        case .unexpectedData(let path, let detail):
            let location = path.isEmpty ? String(localized: "top level", bundle: .module) : path
            return String(localized: "unexpected data at \(location): \(detail)", bundle: .module)
        case .other(let error): return error.localizedDescription
        }
    }
}
