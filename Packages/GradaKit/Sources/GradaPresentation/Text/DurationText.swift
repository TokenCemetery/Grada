import Foundation

public nonisolated enum DurationText {
    /// "45m" under an hour, "7h 05m" above.
    public static func hoursMinutes(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        guard minutes >= 60 else { return String(localized: "\(minutes)m", bundle: .module, comment: "Duration in minutes, e.g. 45m") }
        let paddedMinutes = String(format: "%02d", minutes % 60)
        return String(localized: "\(minutes / 60)h \(paddedMinutes)m", bundle: .module, comment: "Duration in hours and minutes, e.g. 7h 05m")
    }
}
