import Foundation
@preconcurrency import UserNotifications

/// "Eat by tomorrow" for meal-prep boxes: the evening before the soonest
/// fridge box's eat-by day, or "eat today" that morning when the evening
/// has gone. One pending request, replaced whenever the
/// boxes change, so it takes one of iOS's 64 slots (reserved in
/// `NotificationService.isOwnedByAnotherScheduler`). Never asks for
/// permission: without it the colours on the Weekly prep screen do the job.
@MainActor
enum PrepBoxReminderScheduler {

    nonisolated static let identifier = "atlas.weeklyPrep.boxExpiry"
    /// Carries the meal reminders' "Eat a prep box" (see
    /// `DailyReminderScheduler.categories`), logging the box as a meal of
    /// the time it is tapped.
    nonisolated static let categoryID = "PREP_BOX_REMINDER"

    static func reconcile(boxes: [PrepBoxBatch], recipes: [String: LibraryRecipe]) async {
        cancel()
        let calendar = Calendar.current
        await withdrawStaleDelivery(calendar: calendar)
        guard await isAuthorised,
              let reminder = WeeklyPrepEngine.nextReminder(for: boxes, recipes: recipes, now: Date(), calendar: calendar),
              // Quiet through a pause; the next re-plan after it plans again.
              !PauseEngine.isHeld(
                  reminder.fireDate,
                  until: PauseEngine.heldUntil(.prepBox, pause: DataStore.current?.profile.routinePause, now: Date())
              ),
              // Past the daily cap it joins a later moment that evening.
              let fire = ReminderBudgetPlanner.placed(reminder.fireDate, priority: .prepBox, now: Date(), calendar: calendar)
        else { return }

        let locale = Locale.current
        let names = reminder.recipeIDs.compactMap { recipes[$0]?.displayName(locale: locale) }
        let content = UNMutableNotificationContent()
        content.title = calendar.isDate(reminder.fireDate, inSameDayAs: reminder.eatBy)
            ? String(localized: "Meal prep boxes to eat today", comment: "Notification title the morning meal-prep boxes expire")
            : String(localized: "Meal prep boxes to eat by tomorrow", comment: "Notification title the evening before meal-prep boxes expire")
        content.body = ListFormatter.localizedString(byJoining: names)
        // Keeps its sound: a box forgotten in Notification Center spoils.
        content.sound = .default
        NotificationUrgency.light.apply(to: content)
        content.threadIdentifier = identifier
        content.categoryIdentifier = categoryID

        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        do {
            try await UNUserNotificationCenter.current()
                .add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            NotificationService.shared.trackExternalReminder(identifier, isPending: true)
        } catch {
            AppLog.notifications.error("Prep box reminder add failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
        NotificationService.shared.trackExternalReminder(identifier, isPending: false)
    }

    private static func withdrawStaleDelivery(calendar: Calendar) async {
        let center = UNUserNotificationCenter.current()
        guard let delivered = await center.deliveredNotifications().first(where: { $0.request.identifier == identifier }),
              WeeklyPrepEngine.isDeliveredReminderStale(deliveredAt: delivered.date, now: Date(), calendar: calendar)
        else { return }
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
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
