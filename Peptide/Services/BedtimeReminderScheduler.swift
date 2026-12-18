import Foundation
@preconcurrency import UserNotifications

/// "Close the day" at 21:30 while the day is open, joining the wind-down
/// when that rings near it (see `CloseDayReminderEngine`).
/// "Bedtime in 30 min" for tonight's bedtime (see `BedtimeReminderEngine`
/// for which one), naming the sleep it gives before tomorrow's wake when
/// a shift says when that is. "15 min more" rings once more a quarter of
/// an hour later; "Going to bed" takes the bedtime off the Now card.
/// Planned with the daily reminders on every activation and after a
/// close, one pending request (plus one put-off), each taking one of
/// iOS's 64 slots (reserved in `NotificationService.isOwnedByAnotherScheduler`).
/// Held through a pause like the everyday reminders. Never asks for
/// permission.
@MainActor
enum BedtimeReminderScheduler {

    nonisolated static let identifier = "atlas.bedtime.windDown"
    /// The one "15 min more".
    nonisolated static let laterIdentifier = "atlas.bedtime.windDown.later"
    nonisolated static let categoryID = "BEDTIME_REMINDER"
    /// The put-off ring: "Going to bed" only, so it is put off once.
    nonisolated static let laterCategoryID = "BEDTIME_REMINDER_LATER"
    nonisolated static let laterAction = "BEDTIME_LATER"
    nonisolated static let inBedAction = "BEDTIME_IN_BED"
    /// Tomorrow's wake and tonight's bed, carried so the put-off ring can
    /// name the shorter night.
    nonisolated static let wakeKey = "bedtimeWake"
    nonisolated static let bedKey = "bedtimeBed"
    /// "Close the day" at 21:30 while the day is open, when no wind-down
    /// rings near it to carry it (see `CloseDayReminderEngine`).
    nonisolated static let closeIdentifier = "atlas.bedtime.closeDay"
    /// A tap on either ring asking to close opens the close sheet.
    nonisolated static let closeDeepLink = "peptidex://close/today"
    /// Whether the user wants it; on until switched off in the close
    /// sheet or in Work & sleep.
    static let enabledKey = "atlas.bedtimeReminder.enabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var categories: Set<UNNotificationCategory> {
        let later = UNNotificationAction(
            identifier: laterAction,
            title: String(localized: "15 min more", comment: "Bedtime reminder action — rings again in 15 minutes, once. Keep it very short."),
            options: [],
            icon: UNNotificationActionIcon(systemImageName: "clock.arrow.circlepath")
        )
        let inBed = UNNotificationAction(
            identifier: inBedAction,
            title: String(localized: "Going to bed", comment: "Bedtime reminder action — the user is going to bed now. Keep it very short."),
            options: [],
            icon: UNNotificationActionIcon(systemImageName: "moon.fill")
        )
        return [
            UNNotificationCategory(identifier: categoryID, actions: [later, inBed], intentIdentifiers: []),
            UNNotificationCategory(identifier: laterCategoryID, actions: [inBed], intentIdentifiers: []),
        ]
    }

    static func reconcile(dataStore: DataStore) async {
        await withdrawStaleDeliveries(now: Date())
        // A closed day's "Close the day" has nothing left to ask.
        if EveningClose.closed(on: Date()) != nil {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [closeIdentifier])
        }
        // Switched off, a put-off ring goes too.
        guard isEnabled else {
            cancel()
            return
        }
        cancelReminder()
        cancelCloseReminder()
        let now = Date()
        let calendar = Calendar.current
        let plan = BedtimeReminderEngine.plan(
            now: now, work: dataStore.profile.workSchedule, calendar: calendar,
            close: { EveningClose.closed(on: $0, calendar: calendar) }
        )
        let heldUntil = PauseEngine.heldUntil(.daily, pause: dataStore.profile.routinePause, now: now)
        // Paused, a put-off ring goes too.
        if let plan, PauseEngine.isHeld(plan.fireDate, until: heldUntil) {
            cancel()
            return
        }
        guard await isAuthorised else { return }
        let close = closePlacement(bedtimeRing: plan?.fireDate, dataStore: dataStore, now: now, calendar: calendar)
        if case .own(let fire) = close, !PauseEngine.isHeld(fire, until: heldUntil) {
            await addCloseReminder(at: fire, calendar: calendar)
        }
        guard let plan else { return }
        await addWindDown(plan, carriesClose: close == .bedtime, dataStore: dataStore, now: now, calendar: calendar)
    }

    /// Where tonight's close rings, as the daily cap leaves room for it.
    private static func closePlacement(
        bedtimeRing: Date?,
        dataStore: DataStore,
        now: Date,
        calendar: Calendar
    ) -> CloseDayReminderEngine.Placement? {
        guard let item = closeItem(work: dataStore.profile.workSchedule, now: now, calendar: calendar) else { return nil }
        let budget = ReminderBudgetPlanner.oneOffPlan(
            profile: dataStore.profile, habits: dataStore.activeHabits, entries: dataStore.profile.habitEntries,
            settings: DailyReminderSettings.load(training: dataStore.profile.trainingPreferences),
            now: now, calendar: calendar
        )
        return CloseDayReminderEngine.placement(
            now: now,
            isClosed: false,
            bedtimeRing: bedtimeRing,
            cappedMinute: budget.minute(for: .close, weekday: item.weekday, minute: item.minute),
            closeMinute: item.minute,
            calendar: calendar
        )
    }

    /// Tonight's close as the daily cap counts it: nil while switched off,
    /// once the day is closed, or home too late tonight for a close ring.
    static func closeItem(work: WorkSchedule?, now: Date, calendar: Calendar) -> ReminderBudgetEngine.Item? {
        guard isEnabled, EveningClose.closed(on: now, calendar: calendar) == nil else { return nil }
        let tonight = WorkScheduleEngine.blocks(on: now, schedule: work?.planning(.bedtime), calendar: calendar)
        let closeMinute = CloseDayReminderEngine.minute(after: tonight)
        guard closeMinute < 24 * 60 else { return nil }
        return ReminderBudgetEngine.Item(priority: .close, weekday: calendar.component(.weekday, from: now), minute: closeMinute)
    }

    /// "Today so far: 68": the result Today last showed, as it stood now.
    private static func closeLine(on day: Date, calendar: Calendar) -> String {
        CloseDayReminderEngine.body(score: LiveDayScore.score(on: day, calendar: calendar))
    }

    private static func addCloseReminder(at fire: Date, calendar: Calendar) async {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Close the day")
        content.body = closeLine(on: fire, calendar: calendar)
        content.sound = .default
        NotificationUrgency.routine.apply(to: content)
        content.threadIdentifier = identifier
        content.userInfo = ["deeplink": closeDeepLink]
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        await add(closeIdentifier, content: content, trigger: trigger)
    }

    /// Tonight's wind-down; with `carriesClose`, it also asks to close the
    /// day and a tap opens the close.
    private static func addWindDown(
        _ plan: BedtimeReminderEngine.Plan,
        carriesClose: Bool,
        dataStore: DataStore,
        now: Date,
        calendar: Calendar
    ) async {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Bedtime in 30 min", comment: "Notification title half an hour before the bedtime picked when closing the day")
        let bed = clock(plan.bed)
        if let sleep = BedtimeReminderEngine.sleepMinutes(from: plan.bed, to: plan.wake), let wake = plan.wake {
            content.body = String(
                localized: "Bed at \(bed) gives \(duration(sleep)) of sleep before you wake at \(clock(wake)).",
                comment: "Bedtime reminder body: the bedtime, the sleep it gives, and tomorrow's wake-up time, e.g. Bed at 22:30 gives 7 h 15 min of sleep before you wake at 05:45."
            )
        } else {
            content.body = String(
                localized: "Bed at \(bed). Start winding down now.",
                comment: "Notification body before bedtime. The value is the bedtime, e.g. 22:30."
            )
        }
        if carriesClose {
            // A tap opens the close, so the title names it.
            content.title = String(localized: "Close the day")
            content.body = closeLine(on: now, calendar: calendar) + "\n" + content.body
        }
        // Before-bed habits this close ring here instead of on their own.
        let habits = HabitAnchorEngine.bedtimeHabits(
            dataStore.activeHabits, entries: dataStore.profile.habitEntries, ring: plan.fireDate,
            work: dataStore.profile.workSchedule, calendar: calendar,
            heldUntil: PauseEngine.heldUntil(.habit, pause: dataStore.profile.routinePause, now: now),
            close: { EveningClose.closed(on: $0, calendar: calendar) }
        )
        if !habits.isEmpty {
            let names = habits.map(\.name).joined(separator: ", ")
            content.body += "\n" + String(
                localized: "Before bed: \(names)",
                comment: "Second line of the bedtime reminder: the habits due before bed, e.g. Before bed: Floss, Charge watch"
            )
        }
        content.sound = .default
        NotificationUrgency.routine.apply(to: content)
        content.threadIdentifier = identifier
        content.categoryIdentifier = categoryID
        var info: [AnyHashable: Any] = [bedKey: plan.bed.timeIntervalSince1970]
        if let wake = plan.wake { info[wakeKey] = wake.timeIntervalSince1970 }
        if carriesClose { info["deeplink"] = closeDeepLink }
        content.userInfo = info

        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: plan.fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        await add(identifier, content: content, trigger: trigger)
    }

    /// When tonight's reminder rings as `reconcile` plans it: nil while
    /// switched off, with no bedtime, or held by a pause. The habit pass
    /// reads it to leave out the before-bed habits this ring names, so
    /// it still counts a ring up to `HabitAnchorEngine.bedtimeFoldMinutes`
    /// ago: a habit it already named must not ring again on its own.
    static func plannedRing(work: WorkSchedule?, pause: RoutinePause?, now: Date, calendar: Calendar) -> Date? {
        let since = now.addingTimeInterval(-TimeInterval(HabitAnchorEngine.bedtimeFoldMinutes * 60))
        guard isEnabled,
              let plan = BedtimeReminderEngine.plan(
                now: since, work: work, calendar: calendar,
                close: { EveningClose.closed(on: $0, calendar: calendar) }
              ),
              !PauseEngine.isHeld(plan.fireDate, until: PauseEngine.heldUntil(.daily, pause: pause, now: now))
        else { return nil }
        return plan.fireDate
    }

    /// "15 min more": rings once more, naming the night left if the user
    /// goes to bed then. Nothing is put off into a pause.
    static func remindLater(bed: Date?, wake: Date?, dataStore: DataStore) async {
        let now = Date()
        guard !PauseEngine.isActive(dataStore.profile.routinePause, now: now) else { return }
        let fire = now.addingTimeInterval(TimeInterval(BedtimeReminderEngine.laterMinutes * 60))
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Time for bed", comment: "Title of the bedtime reminder put off by 15 minutes")
        if let sleep = BedtimeReminderEngine.sleepMinutes(from: fire, to: wake), let wake {
            content.body = String(
                localized: "Bed now gives \(duration(sleep)) of sleep before you wake at \(clock(wake)).",
                comment: "Body of the put-off bedtime reminder: the sleep left, and tomorrow's wake-up time, e.g. Bed now gives 7 h of sleep before you wake at 05:45."
            )
        } else if let bed {
            content.body = String(
                localized: "Bed at \(clock(bed)). Start winding down now.",
                comment: "Notification body before bedtime. The value is the bedtime, e.g. 22:30."
            )
        }
        content.sound = .default
        NotificationUrgency.routine.apply(to: content)
        content.threadIdentifier = identifier
        content.categoryIdentifier = laterCategoryID
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fire.timeIntervalSince(now), repeats: false)
        await add(laterIdentifier, content: content, trigger: trigger)
    }

    /// "Going to bed", or a tap on the Now card's bedtime row: nothing
    /// more rings tonight, and the row goes.
    static func goingToBed(now: Date = Date()) {
        cancel()
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier, laterIdentifier])
        guard var close = NowInputEngine.bedtimeClose(tonight: EveningClose.closed(on: now), plan: EveningClose.plan(for: now)) else { return }
        close.bedtimeAcknowledged = true
        close.save()
    }

    /// Takes tonight's reminder away, a put-off one and the close.
    static func cancel() {
        cancelReminder()
        cancelCloseReminder()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [laterIdentifier])
        NotificationService.shared.trackExternalReminder(laterIdentifier, isPending: false)
    }

    /// Last night's "Bedtime in 30 min" and "Time for bed" have no use by
    /// morning; without "Going to bed" they would sit on the lock screen.
    nonisolated static let staleAfter: TimeInterval = 6 * 3600

    nonisolated static func isStaleDelivery(deliveredAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(deliveredAt) > staleAfter
    }

    private static func withdrawStaleDeliveries(now: Date) async {
        let center = UNUserNotificationCenter.current()
        let stale = await center.deliveredNotifications()
            .filter { [identifier, laterIdentifier, closeIdentifier].contains($0.request.identifier) }
            .filter { isStaleDelivery(deliveredAt: $0.date, now: now) }
            .map(\.request.identifier)
        if !stale.isEmpty { center.removeDeliveredNotifications(withIdentifiers: stale) }
    }

    private static func cancelCloseReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [closeIdentifier])
        NotificationService.shared.trackExternalReminder(closeIdentifier, isPending: false)
    }

    private static func cancelReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
        NotificationService.shared.trackExternalReminder(identifier, isPending: false)
    }

    private static func add(_ id: String, content: UNMutableNotificationContent, trigger: UNNotificationTrigger) async {
        do {
            try await UNUserNotificationCenter.current()
                .add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            NotificationService.shared.trackExternalReminder(id, isPending: true)
        } catch {
            AppLog.notifications.error("Bedtime reminder add failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// "7 h 15 min", or "7 h" on the hour.
    private static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? String(localized: "\(hours) h") : String(localized: "\(hours) h \(rest) min")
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
