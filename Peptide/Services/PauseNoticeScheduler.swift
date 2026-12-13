import Foundation
import UserNotifications

/// "The pause is over" on the first day back. It fires by itself, so the
/// end of a pause is never silent, and a tap opens Atlas, which re-plans
/// every reminder the pause held (see `PauseEngine`). Lives in the
/// ad-hoc namespace, which the dose scheduler preserves.
@MainActor
enum PauseNoticeScheduler {

    nonisolated static let id = "routinePause.resume"

    static func reconcile(pause: RoutinePause?) async {
        NotificationService.cancelOneShot(id: id)
        let calendar = Calendar.current
        guard let pause, let fire = PauseEngine.noticeDate(for: pause, now: Date(), calendar: calendar) else { return }
        let content = NotificationService.oneShotContent(
            title: String(localized: "The pause is over", comment: "Notification title on the first day back after a pause"),
            body: String(localized: "Your reminders are on again.", comment: "Notification body on the first day back after a pause"),
            deeplink: nil,
            urgency: .canWait
        )
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire),
            repeats: false
        )
        let request = UNNotificationRequest(
            identifier: "\(NotificationService.adHocIDPrefix)\(id)",
            content: content,
            trigger: trigger
        )
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            AppLog.notifications.error("Pause notice add failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
