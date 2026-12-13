import Foundation
import UserNotifications

/// "Bedtime in 30 min" for the bedtime picked when the day was closed.
/// Only a bedtime the user chose rings, never a guess, and only one a
/// night. One pending request, replaced with every close, so it takes one
/// of iOS's 64 slots (reserved in `NotificationService.isOwnedByAnotherScheduler`).
/// Never asks for permission.
@MainActor
enum BedtimeReminderScheduler {

    nonisolated static let identifier = "atlas.bedtime.windDown"
    /// How long before bed it rings.
    static let leadMinutes = 30
    /// Whether the user wants it; on until switched off in the close sheet.
    static let enabledKey = "atlas.bedtimeReminder.enabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// When the reminder for `close` rings: `leadMinutes` before its
    /// bedtime, on the wall clock of that evening. Nil once that is past.
    nonisolated static func fireDate(for close: EveningClose, now: Date, calendar: Calendar) -> Date? {
        let minute = close.bedtimeMinute - leadMinutes
        let day = calendar.date(byAdding: .day, value: minute / (24 * 60), to: calendar.startOfDay(for: close.closedOn)) ?? close.closedOn
        let wall = minute % (24 * 60)
        guard let fire = calendar.date(bySettingHour: wall / 60, minute: wall % 60, second: 0, of: day), fire > now else { return nil }
        return fire
    }

    static func reconcile(close: EveningClose?) async {
        cancel()
        let calendar = Calendar.current
        guard isEnabled, let close,
              let fire = fireDate(for: close, now: Date(), calendar: calendar),
              await isAuthorised
        else { return }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Bedtime in 30 min", comment: "Notification title half an hour before the bedtime picked when closing the day")
        content.body = String(
            localized: "Bed at \(CloseDaySheet.label(close.bedtimeMinute, on: close.closedOn)). Start winding down now.",
            comment: "Notification body before bedtime. The value is the bedtime, e.g. 22:30."
        )
        content.sound = .default
        NotificationUrgency.routine.apply(to: content)
        content.threadIdentifier = identifier

        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        do {
            try await UNUserNotificationCenter.current()
                .add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            NotificationService.shared.trackExternalReminder(identifier, isPending: true)
        } catch {
            AppLog.notifications.error("Bedtime reminder add failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
        NotificationService.shared.trackExternalReminder(identifier, isPending: false)
    }

    private static var isAuthorised: Bool {
        get async {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .ephemeral, .provisional:
                return true
            default:
                return false
            }
        }
    }
}
