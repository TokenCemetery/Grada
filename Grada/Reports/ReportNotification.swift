import Foundation
import UserNotifications

/// The morning and evening reports as notifications: `ReportNotifier` sends them, and Settings withdraws them.
enum ReportNotification {
    static let morningID = "morningReport"
    static let eveningID = "eveningReport"
    /// The day the latest morning report was scheduled for, in seconds since 1970.
    static let morningScheduledDayKey = "morningReport.scheduledDay"

    /// Withdraws a pending report. The morning one also forgets it was scheduled today, so turning it back on
    /// later that day sends it.
    static func withdraw(_ id: String, defaults: UserDefaults = .standard) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
        if id == morningID { defaults.removeObject(forKey: morningScheduledDayKey) }
    }
}
