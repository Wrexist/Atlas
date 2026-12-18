import Foundation
@preconcurrency import UserNotifications

/// "Use by tomorrow" for the fridge: the evening before the soonest use-by
/// day, naming what is due. One pending request, replaced whenever the
/// fridge changes, so it takes one of iOS's 64 slots (reserved in
/// `NotificationService.isOwnedByAnotherScheduler`). Never asks for
/// permission itself; the fridge asks once, when a first date is set.
@MainActor
enum FridgeReminderScheduler {

    nonisolated static let identifier = "atlas.fridge.expiry"
    nonisolated static let categoryID = "FRIDGE_REMINDER"
    nonisolated static let openFridgeAction = "OPEN_FRIDGE"
    /// The fridge, where what is due can be cooked or thrown out.
    nonisolated static let deeplink = "peptidex://fridge"
    /// The use-by day and the items a delivered reminder named, so the
    /// next reconcile can tell when it went stale.
    nonisolated static let useByKey = "fridgeUseBy"
    nonisolated static let itemIDsKey = "fridgeItemIDs"

    static var category: UNNotificationCategory {
        let open = UNNotificationAction(
            identifier: openFridgeAction,
            title: String(localized: "Open fridge", comment: "Fridge use-by reminder action — opens the fridge"),
            options: [.foreground],
            icon: UNNotificationActionIcon(systemImageName: "refrigerator.fill")
        )
        return UNNotificationCategory(identifier: categoryID, actions: [open], intentIdentifiers: [])
    }

    static func reconcile(items: [FridgeItem], products: [UUID: FridgeProduct]) async {
        cancel()
        let calendar = Calendar.current
        await withdrawStaleDelivery(items: items, calendar: calendar)
        guard await isAuthorised,
              let reminder = FridgeEngine.nextReminder(for: items, now: Date(), calendar: calendar),
              // Quiet through a pause; the next re-plan after it plans again.
              !PauseEngine.isHeld(
                  reminder.fireDate,
                  until: PauseEngine.heldUntil(.fridge, pause: DataStore.current?.profile.routinePause, now: Date())
              ),
              // Past the daily cap it joins a later moment that evening.
              let fire = ReminderBudgetPlanner.placed(reminder.fireDate, priority: .fridge, now: Date(), calendar: calendar)
        else { return }

        let names = reminder.itemIDs.compactMap { id in
            items.first { $0.id == id }.flatMap { products[$0.productID]?.name }
        }
        let content = UNMutableNotificationContent()
        content.title = calendar.isDate(reminder.fireDate, inSameDayAs: reminder.useBy)
            ? String(localized: "Use today", comment: "Notification title the morning fridge items reach their use-by date")
            : String(localized: "Use by tomorrow", comment: "Notification title the evening before fridge items reach their use-by date")
        let list = ListFormatter.localizedString(byJoining: Array(Set(names)).sorted())
        let recipe = FridgeEngine.reminderRecipe(
            for: reminder, items: items, products: products,
            recipes: RecipeLibraryEngine.bundled, now: Date(), calendar: calendar
        )
        content.body = recipe.map {
            String(localized: "\(list)\nIdea: \($0.displayName(locale: .current))", comment: "Fridge use-by reminder body: what is due, then a recipe that uses it. The second value is the recipe's name.")
        } ?? list
        content.sound = .default
        NotificationUrgency.canWait.apply(to: content)
        content.threadIdentifier = identifier
        content.categoryIdentifier = categoryID
        content.userInfo = [
            "deeplink": deeplink,
            useByKey: reminder.useBy.timeIntervalSince1970,
            itemIDsKey: reminder.itemIDs.map(\.uuidString),
        ]

        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        do {
            try await UNUserNotificationCenter.current()
                .add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            NotificationService.shared.trackExternalReminder(identifier, isPending: true)
        } catch {
            AppLog.notifications.error("Fridge reminder add failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
        NotificationService.shared.trackExternalReminder(identifier, isPending: false)
    }

    /// "Use by tomorrow: milk" leaves Notification Center once the milk is
    /// used up or its day is over.
    private static func withdrawStaleDelivery(items: [FridgeItem], calendar: Calendar) async {
        let center = UNUserNotificationCenter.current()
        guard let delivered = await center.deliveredNotifications().first(where: { $0.request.identifier == identifier })
        else { return }
        let info = delivered.request.content.userInfo
        let stale = FridgeEngine.isDeliveredReminderStale(
            useBy: (info[useByKey] as? Double).map(Date.init(timeIntervalSince1970:)),
            itemIDs: info[itemIDsKey] as? [String],
            deliveredAt: delivered.date,
            items: items,
            now: Date(),
            calendar: calendar
        )
        if stale { center.removeDeliveredNotifications(withIdentifiers: [identifier]) }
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
