import Foundation

/// Why Garmin refused a request.
public nonisolated enum GarminFailure: Error, Equatable {
    case noKey, keyRejected, rateLimited, http(Int), notGarminToken
}

/// Why an import from Garmin failed, and on which request; `GradaPresentation/Text` words it.
public nonisolated struct GarminSyncError: Sendable {
    /// Raw values are for the log only.
    public enum Request: String, CaseIterable, Sendable {
        case dailySummaries, sleep, hrv, activities, heartRate
    }

    public enum Cause: Sendable {
        case garmin(GarminFailure)
        /// Names the field, so a change in Garmin's JSON can be found from a screenshot. `path` is empty at the top level.
        case unexpectedData(path: String, detail: String)
        /// The system's own error, such as no connection.
        case other(any Error)

        public init(_ error: any Error) {
            if let failure = error as? GarminFailure {
                self = .garmin(failure)
                return
            }
            let context: DecodingError.Context
            switch error as? DecodingError {
            case .typeMismatch(_, let found), .valueNotFound(_, let found), .keyNotFound(_, let found), .dataCorrupted(let found): context = found
            case nil: self = .other(error); return
            @unknown default: self = .other(error); return
            }
            let path = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            self = .unexpectedData(path: path, detail: context.debugDescription)
        }
    }

    public let request: Request
    public let cause: Cause

    public init(request: Request, cause: Cause) {
        self.request = request
        self.cause = cause
    }
}
