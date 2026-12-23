import Foundation
import UserNotifications

/// The morning and evening reports as notifications: `ReportNotifier` sends them, and Settings withdraws them.
public enum ReportNotification {
    public static let morningID = "morningReport"
    public static let eveningID = "eveningReport"
    /// The day the latest morning report was scheduled for, in seconds since 1970.
    public static let morningScheduledDayKey = "morningReport.scheduledDay"

    /// Withdraws a pending report. The morning one also forgets it was scheduled today, so turning it back on
    /// later that day sends it.
    public static func withdraw(_ id: String, defaults: UserDefaults = .standard) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
        if id == morningID { defaults.removeObject(forKey: morningScheduledDayKey) }
    }
}
