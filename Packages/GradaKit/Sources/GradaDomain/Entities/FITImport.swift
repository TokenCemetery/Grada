import Foundation

/// What FIT files the user picked add to Grada: workouts from activity files, and sleep stages, overnight
/// HRV and resting heart rate from a watch's daily files. Read on the device; nothing is uploaded.
public nonisolated struct FITImport: Sendable {
    public struct Failure: Equatable, Sendable {
        public let file: String
        public let reason: Reason

        public init(file: String, reason: Reason) {
            self.file = file
            self.reason = reason
        }
    }

    public enum Reason: Equatable, Sendable {
        /// A zip file, which Grada doesn't open.
        case zipped
        case undecodable(FITError)
        /// The file couldn't be opened, in the system's own words.
        case unreadable(String)
    }

    public var workouts: [WorkoutSummary] = []
    public var sleepNights: [SleepNight] = []
    /// Every sleep with its stage timeline, naps included.
    public var sleepSessions: [SleepRecording] = []
    public var overnight: [OvernightVitals] = []
    /// How the files' HRV was measured.
    public var hrvMethod = HRVMethod.rmssd
    public var restingHeartRate: [DayValue] = []
    public var origins: [DataKind: [Date: [String]]] = [:]
    public var filesRead = 0
    public var failures: [Failure] = []

    public init(workouts: [WorkoutSummary] = [], sleepNights: [SleepNight] = [], sleepSessions: [SleepRecording] = [],
                overnight: [OvernightVitals] = [], restingHeartRate: [DayValue] = [],
                origins: [DataKind: [Date: [String]]] = [:], filesRead: Int = 0, failures: [Failure] = []) {
        self.workouts = workouts
        self.sleepNights = sleepNights
        self.sleepSessions = sleepSessions
        self.overnight = overnight
        self.restingHeartRate = restingHeartRate
        self.origins = origins
        self.filesRead = filesRead
        self.failures = failures
    }
}

public nonisolated enum FITError: Error, Equatable {
    case notFIT, truncated, badChecksum, undefinedMessage
}
