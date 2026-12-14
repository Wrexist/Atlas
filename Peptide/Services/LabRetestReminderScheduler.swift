import Foundation
@preconcurrency import UserNotifications

/// "Time to book a blood test" a week before `LabRetestEngine`'s due date.
/// One pending request, replaced whenever the lab history changes and on
/// every activation, so it takes one of iOS's 64 slots (reserved in
/// `NotificationService.isOwnedByAnotherScheduler`, which counts it in
/// `ReminderBudgetEngine`'s pending guard). Nothing without a lab value.
/// Held through a pause like the everyday reminders. Never asks for
/// permission.
@MainActor
enum LabRetestReminderScheduler {

    nonisolated static let identifier = "atlas.labs.retest"
    /// Whether the user wants the due date and its reminder; on until
    /// switched off in Settings → Reminders.
    static let enabledKey = "atlas.labRetest.enabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static func reconcile(dataStore: DataStore) async {
        cancel()
        let now = Date()
        let calendar = Calendar.current
        let profile = dataStore.profile
        guard isEnabled,
              let due = LabRetestEngine.due(history: profile.labHistory, sex: profile.bodyMetrics.sex, calendar: calendar),
              let fireDate = LabRetestEngine.reminderDate(for: due, now: now, calendar: calendar),
              !PauseEngine.isHeld(fireDate, until: PauseEngine.heldUntil(.daily, pause: profile.routinePause, now: now)),
              await isAuthorised
        else { return }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Time to book a blood test", comment: "Notification title a week before the next blood test is due")
        let last = due.lastDraw.formatted(date: .abbreviated, time: .omitted)
        if due.outOfRange.isEmpty {
            content.body = String(localized: "Your last one was on \(last).", comment: "Blood test reminder body. The value is the date of the last blood draw.")
        } else {
            let markers = ListFormatter.localizedString(byJoining: due.outOfRange.map(\.displayName))
            content.body = String(
                localized: "Your last one was on \(last). Outside the typical range then: \(markers).",
                comment: "Blood test reminder body. The first value is the date of the last blood draw, the second a list of lab markers."
            )
        }
        content.sound = .default
        NotificationUrgency.canWait.apply(to: content)
        content.threadIdentifier = identifier

        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        do {
            try await UNUserNotificationCenter.current()
                .add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            NotificationService.shared.trackExternalReminder(identifier, isPending: true)
        } catch {
            AppLog.notifications.error("Lab retest reminder add failed: \(error.localizedDescription, privacy: .public)")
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
