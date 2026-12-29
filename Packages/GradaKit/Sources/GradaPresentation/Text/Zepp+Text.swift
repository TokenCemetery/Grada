import Foundation
import GradaDomain

nonisolated extension ZeppFailure {
    var text: String {
        switch self {
        case .missingSession: String(localized: "The user ID or token is empty.", bundle: .module)
        case .rejected: String(localized: "Zepp didn't accept the token. Sign in again.", bundle: .module)
        case .rateLimited: String(localized: "Zepp asked Grada to slow down. Try again later.", bundle: .module)
        case .http(let status): String(localized: "Zepp answered with HTTP \(status).", bundle: .module)
        }
    }

    /// Any error from `ZeppCapturing`, the system's own included.
    public static func text(for error: any Error) -> String {
        (error as? ZeppFailure)?.text ?? error.localizedDescription
    }
}

nonisolated extension ZeppSyncError {
    /// "HRVRMSSD 2026-12: Zepp answered with HTTP 500." Requests keep Zepp's own names, which the saved data has too.
    public var text: String { "\(request): \(ZeppFailure.text(for: error))" }
}
