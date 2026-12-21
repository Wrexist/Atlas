import SwiftUI
@preconcurrency import UserNotifications

@MainActor
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    let dataStore: DataStore
    let appState: AppState

    init(dataStore: DataStore, appState: AppState) {
        self.dataStore = dataStore
        self.appState = appState
        super.init()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let action = response.actionIdentifier
        let requestID = response.notification.request.identifier
        let deliveredAt = response.notification.date
        Task { @MainActor in
            IgnoredReminderStore.shared.opened(requestID: requestID, deliveredAt: deliveredAt)
        }

        // "Later" on an everyday reminder: one request per reminder, which
        // logging that thing cancels (see `DailyReminderScheduler.putOff`).
        if let choice = LaterReminderEngine.Choice(rawValue: action) {
            let content = response.notification.request.content
            Task { @MainActor [dataStore] in
                defer { completionHandler() }
                await DailyReminderScheduler.putOff(
                    content, requestID: requestID, deliveredAt: deliveredAt, choice: choice, dataStore: dataStore
                )
            }
            return
        }

        // Snooze handling: any of the three snooze action IDs
        // resolves to a duration through the service. Single
        // reschedule path keeps the durations + identifiers in
        // sync — adding a fourth duration only requires a new
        // case in the service's switch, not a delegate change.
        if let snoozeSeconds = NotificationService.snoozeDuration(forActionIdentifier: action) {
            guard let content = response.notification.request.content.mutableCopy() as? UNMutableNotificationContent else {
                completionHandler()
                return
            }
            if let followUp = NotificationService.followUpID(
                ofDoseReminder: content.userInfo,
                deliveredAt: deliveredAt,
                calendar: .current
            ) {
                center.removePendingNotificationRequests(withIdentifiers: [followUp])
            }
            let snoozeID = "\(NotificationService.snoozeIDPrefix)\(UUID().uuidString)"
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: snoozeSeconds, repeats: false)
            let request = UNNotificationRequest(identifier: snoozeID, content: content, trigger: trigger)
            center.add(request) { error in
                if let error {
                    AppLog.notifications.error("Snooze reschedule failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            Task { @MainActor in
                NotificationService.shared.registerPendingSnooze(id: snoozeID)
            }
            completionHandler()
            return
        }

        switch action {
        case "MARK_TAKEN":
            let userInfo = response.notification.request.content.userInfo
            let protocolIdStr = userInfo["protocolId"] as? String
            let scheduledHour = userInfo["hour"] as? Int
            let scheduledMinute = userInfo["minute"] as? Int
            let takenAt = Date()

            Task { @MainActor [dataStore] in
                defer { completionHandler() }

                guard let protocolIdStr,
                      let protocolId = UUID(uuidString: protocolIdStr),
                      let hour = scheduledHour,
                      let minute = scheduledMinute else { return }

                // Today's doses are generated when the app comes to the
                // foreground. A morning reminder tapped while Atlas sat
                // suspended overnight reaches a store that has none yet.
                dataStore.regenerateTodayEntries()
                let due = Self.entriesDue(
                    in: dataStore.entries,
                    protocolId: protocolId,
                    hour: hour,
                    minute: minute
                )
                for entry in due {
                    dataStore.markEntryComplete(entry.id, at: takenAt)
                }
                dataStore.flushPendingSave()
                if due.isEmpty && !Self.isSlotLogged(
                    in: dataStore.entries, protocolId: protocolId, hour: hour, minute: minute, now: takenAt
                ) {
                    await Self.reportDoseNotLogged()
                }
            }
            return

        case DailyReminderScheduler.repeatMealAction:
            let userInfo = response.notification.request.content.userInfo
            let categoryRaw = userInfo["mealCategory"] as? String
            let firedAt = DailyReminderScheduler.remindedAt(in: userInfo, deliveredAt: response.notification.date)
            Task { @MainActor [dataStore] in
                defer { completionHandler() }
                guard let categoryRaw, let category = MealCategory(rawValue: categoryRaw) else { return }
                let copies = dataStore.repeatMeals(category, from: firedAt)
                // A background action: iOS may suspend the moment the
                // completion handler runs, before the debounced save lands.
                dataStore.flushPendingSave()
                if !copies.isEmpty {
                    await Self.reportRepeatedMeals(copies, category: category)
                } else if !dataStore.mealEntries(for: firedAt).contains(where: { $0.category == category }) {
                    await Self.reportNothingToRepeat(category)
                }
                await DailyReminderScheduler.reconcile(dataStore: dataStore)
            }
            return

        case DailyReminderScheduler.eatBoxAction:
            let categoryRaw = response.notification.request.content.userInfo["mealCategory"] as? String
            Task { @MainActor [dataStore] in
                defer { completionHandler() }
                let category = categoryRaw.flatMap(MealCategory.init(rawValue:))
                if let entry = Self.eatPrepBox(as: category, dataStore: dataStore) {
                    await Self.reportBoxEaten(entry)
                } else {
                    await Self.reportNoBox()
                }
                await DailyReminderScheduler.reconcile(dataStore: dataStore)
            }
            return

        case DailyReminderScheduler.scanMealAction:
            // Straight into the root scanner, which logs to now — not the
            // Meals tab's own, which logs to whatever day the tab shows.
            Task { @MainActor [appState] in
                defer { completionHandler() }
                appState.openOnToday(.meals)
                appState.pendingQuickAction = .scanMeal
            }
            return

        case DailyReminderScheduler.logWeightAction:
            let typed = (response as? UNTextInputNotificationResponse)?.userText ?? ""
            Task { @MainActor [dataStore] in
                defer { completionHandler() }
                guard let kilograms = DailyReminderEngine.parsedWeightKilograms(
                    typed,
                    unit: dataStore.profile.bodyMetrics.unit
                ) else {
                    AppLog.notifications.warning("Weigh-in reply was not a usable weight")
                    await Self.reportUnreadableWeight()
                    return
                }
                // The in-app sheet asks for a second look at a jump this
                // big; with no sheet here, send the user to it instead.
                if let jump = DailyReminderEngine.unusualWeightJump(kilograms, history: dataStore.dedupedWeightHistory) {
                    await Self.reportUnusualWeight(kilograms, jump: jump, unit: dataStore.profile.bodyMetrics.unit)
                    return
                }
                dataStore.logWeight(kg: kilograms)
                dataStore.flushPendingSave()
                await DailyReminderScheduler.reconcile(dataStore: dataStore)
            }
            return

        case DailyReminderScheduler.supplementTakenAction:
            let userInfo = response.notification.request.content.userInfo
            let ids = (userInfo["supplementIds"] as? [String] ?? [])
                .compactMap(UUID.init(uuidString:))
            let firedAt = DailyReminderScheduler.remindedAt(in: userInfo, deliveredAt: response.notification.date)
            Task { @MainActor [dataStore] in
                defer { completionHandler() }
                let calendar = Calendar.current
                for supplement in dataStore.profile.supplements
                where ids.contains(supplement.id) && !SupplementEngine.isTaken(supplement, on: firedAt, calendar: calendar) {
                    dataStore.toggleSupplement(id: supplement.id, on: firedAt)
                }
                dataStore.flushPendingSave()
                await DailyReminderScheduler.reconcile(dataStore: dataStore)
            }
            return

        case NotificationService.habitDoneAction:
            let userInfo = response.notification.request.content.userInfo
            let habitID = (userInfo["habitId"] as? String).flatMap(UUID.init(uuidString:))
            let firedAt = DailyReminderScheduler.remindedAt(in: userInfo, deliveredAt: response.notification.date)
            Task { @MainActor [dataStore] in
                defer { completionHandler() }
                guard let habitID,
                      let habit = dataStore.profile.habits.first(where: { $0.id == habitID }),
                      !HabitsService.summary(for: habit, entries: dataStore.profile.habitEntries, on: firedAt).isCompletedToday
                else { return }
                dataStore.toggleHabitEntry(habitId: habitID, on: firedAt)
                dataStore.flushPendingSave()
                await dataStore.rescheduleHabitReminders()
            }
            return

        case NotificationService.lifeDoneAction, NotificationService.lifeLaterAction:
            let reminderID = (response.notification.request.content.userInfo[NotificationService.lifeReminderIDKey] as? String)
                .flatMap(UUID.init(uuidString:))
            let isDone = action == NotificationService.lifeDoneAction
            Task { @MainActor [dataStore] in
                defer { completionHandler() }
                guard let reminderID else { return }
                if isDone {
                    dataStore.completeLifeReminder(id: reminderID)
                } else {
                    dataStore.postponeLifeReminder(id: reminderID, by: LaterReminderEngine.hour)
                }
                // A background action: iOS may suspend once the handler runs.
                dataStore.flushPendingSave()
                await dataStore.rescheduleHabitReminders()
            }
            return

        case NotificationService.goalLogAction:
            let goalID = (response.notification.request.content.userInfo[NotificationService.goalIDKey] as? String)
                .flatMap(UUID.init(uuidString:))
            Task { @MainActor [dataStore] in
                defer { completionHandler() }
                guard let goalID,
                      let goal = dataStore.profile.personalGoals.first(where: { $0.id == goalID })
                else { return }
                dataStore.logPersonalGoal(id: goalID, amount: goal.step)
                // A background action: iOS may suspend once the handler runs.
                dataStore.flushPendingSave()
                await dataStore.rescheduleHabitReminders()
            }
            return

        case DailyReminderScheduler.startWorkoutAction:
            // The button names the thing it does, so start the session
            // rather than only switching tabs.
            Task { @MainActor [appState] in
                defer { completionHandler() }
                appState.pendingQuickAction = .startWorkout
            }
            return

        case BedtimeReminderScheduler.laterAction:
            let info = response.notification.request.content.userInfo
            let bed = (info[BedtimeReminderScheduler.bedKey] as? Double).map(Date.init(timeIntervalSince1970:))
            let wake = (info[BedtimeReminderScheduler.wakeKey] as? Double).map(Date.init(timeIntervalSince1970:))
            Task { @MainActor [dataStore] in
                defer { completionHandler() }
                await BedtimeReminderScheduler.remindLater(bed: bed, wake: wake, dataStore: dataStore)
            }
            return

        case BedtimeReminderScheduler.inBedAction:
            Task { @MainActor in
                defer { completionHandler() }
                BedtimeReminderScheduler.goingToBed()
            }
            return

        case FastingStore.endFastAction:
            let fastID = (response.notification.request.content.userInfo[FastingStore.fastIDKey] as? String)
                .flatMap(UUID.init(uuidString:))
            let tappedAt = Date()
            Task { @MainActor in
                defer { completionHandler() }
                guard let fastID else { return }
                // The Live Activity's End fast path: a fast ended or
                // replaced since the alert fired is left alone.
                PendingFastEndStore.enqueue(PendingFastEndStore.Pending(fastId: fastID, endedAt: tappedAt))
                FastingActivityActionProcessor.drain()
            }
            return

        default:
            break
        }

        // Deep-link routing for a plain tap on the notification body, or
        // an action that only opens what the notification is about.
        // Local-notification taps never pass through `onOpenURL`, so mirror
        // it: hand the embedded `deeplink` to the same router the widgets
        // and Live Activities use.
        if Self.routesDeepLink(action),
           let deeplink = response.notification.request.content.userInfo["deeplink"] as? String,
           let url = URL(string: deeplink) {
            Task { @MainActor [appState] in
                defer { completionHandler() }
                DeepLinkRouter.route(url, appState: appState, isPro: await StoreService.shared.resolvedProStatus())
            }
            return
        }

        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        let identifier = notification.request.identifier
        let deliveredAt = notification.date
        let info = notification.request.content.userInfo
        let putOff = DailyReminderScheduler.PutOffSubject(
            remindedAt: DailyReminderScheduler.remindedAt(in: info, deliveredAt: deliveredAt),
            supplementIDs: info["supplementIds"] as? [String] ?? [],
            habitIDs: info["habitIds"] as? [String] ?? []
        )
        let isRestEnd = identifier.hasPrefix(
            NotificationService.adHocIDPrefix + WorkoutSessionService.restNotificationPrefix
        )
        Task { @MainActor [appState, dataStore] in
            // A meal, weigh-in or workout logged in the app since the last
            // reconcile makes its reminder redundant: drop it and re-plan.
            // A put-off reminder whose thing was logged since is dropped too.
            let isPutOffDone = LaterReminderEngine.isPutOff(identifier)
                && DailyReminderScheduler.isPutOffDone(identifier, subject: putOff, dataStore: dataStore)
            if isPutOffDone || DailyReminderScheduler.isAlreadyDone(requestID: identifier, on: deliveredAt, dataStore: dataStore) {
                completionHandler([])
                await DailyReminderScheduler.reconcile(dataStore: dataStore)
                return
            }
            // The workout screen marks rest end with a haptic and an
            // announcement; a banner over it on top of that is noise.
            // Everything else also goes to Notification Center, so a
            // reminder delivered while Atlas is open keeps its actions.
            let workoutOnScreen = isRestEnd && appState.isActiveWorkoutVisible
            completionHandler(workoutOnScreen ? [] : [.banner, .list, .sound])
        }
    }

    /// Whether `action` opens the notification's own `deeplink`: a tap on
    /// the body, or an Open action whose screen the deeplink names.
    nonisolated static func routesDeepLink(_ action: String) -> Bool {
        switch action {
        case UNNotificationDefaultActionIdentifier,
             FridgeReminderScheduler.openFridgeAction,
             WeeklySummaryNotificationScheduler.openSummaryAction:
            true
        default:
            false
        }
    }

    /// The reply was typed from the notification, so the user would
    /// otherwise believe it was saved. Says so at once, and a tap opens
    /// the weight sheet.
    private static func reportUnreadableWeight() async {
        await postNotice(
            id: "weigh-in-unread",
            title: String(localized: "Weight not saved", comment: "Notification title when a weigh-in reply could not be read"),
            body: String(localized: "Couldn't read that weight. Open Winday to log it.", comment: "Notification body when a weigh-in reply could not be read"),
            deeplink: QuickAction.logWeight.url?.absoluteString
        )
    }

    /// The dose was paused, moved or left too long since the reminder
    /// rang, so the tap matched nothing; the user would otherwise believe
    /// it was logged.
    private static func reportDoseNotLogged() async {
        await postNotice(
            id: "dose-not-logged",
            title: String(localized: "Dose not logged", comment: "Notification title when 'Mark as taken' found no matching dose to log"),
            body: String(localized: "Couldn't find this dose. Open Winday to log it.", comment: "Notification body when 'Mark as taken' found no matching dose to log"),
            deeplink: "peptidex://today"
        )
    }

    private static func reportUnusualWeight(_ kilograms: Double, jump: Double, unit: MeasurementUnit) async {
        let typed = unit.weightLabel(kilograms, fractionDigits: 1)
        let change = unit.weightLabel(jump, fractionDigits: 1)
        await postNotice(
            id: "weigh-in-unusual",
            title: String(localized: "Weight not saved", comment: "Notification title when a weigh-in reply could not be read"),
            body: String(
                localized: "\(typed) is \(change) from your last weigh-in. Open Winday to check it and log it.",
                comment: "Notification body when a weigh-in reply differs a lot from the last weigh-in. The first value is the typed weight, the second the difference."
            ),
            deeplink: QuickAction.logWeight.url?.absoluteString
        )
    }

    /// Logs one prep box, last night's pick while it's still good, as the
    /// reminder's meal and takes it out of the fridge, as eating it in
    /// the app does. Nil when the fridge has no good box left. Judged at
    /// the tap, not the delivery: a reminder left in Notification Center
    /// overnight must not offer a box that went off since.
    @MainActor
    static func eatPrepBox(as category: MealCategory?, dataStore: DataStore) -> MealEntry? {
        let locale = Locale(identifier: AppLanguage.current?.rawValue ?? "en")
        guard let entry = WeeklyPrepStore.shared.eatPlannedBox(as: category, into: dataStore, locale: locale) else { return nil }
        // A background action: iOS may suspend once the handler returns.
        dataStore.flushPendingSave()
        return entry
    }

    static func reportBoxEaten(_ entry: MealEntry) async {
        await postNotice(
            id: "prep-box-eaten",
            title: String(localized: "\(entry.category.displayName) logged", comment: "Notification title after 'Log my usual' copied a meal. The value is the meal slot, e.g. Lunch."),
            body: String(localized: "\(entry.name) · \(entry.calories) kcal", comment: "Notification body after eating a prep box from a reminder: the dish, then its calories."),
            deeplink: "peptidex://meals",
            sound: nil
        )
    }

    /// The box was eaten or went off since the reminder was planned.
    static func reportNoBox() async {
        await postNotice(
            id: "prep-box-empty",
            title: String(localized: "No prep box left", comment: "Notification title when 'Eat a prep box' found no good box in the fridge"),
            body: String(localized: "Tap to log what you ate instead.", comment: "Notification body when 'Eat a prep box' found no box"),
            deeplink: QuickAction.scanMeal.url?.absoluteString
        )
    }

    /// "Log my usual" ran from the lock screen, so confirm what it
    /// logged. Quiet: the user just asked for it.
    static func reportRepeatedMeals(_ copies: [MealEntry], category: MealCategory) async {
        let names = copies.map(\.name).joined(separator: ", ")
        let calories = copies.reduce(0) { $0 + $1.calories }
        await postNotice(
            id: "meal-repeat-done",
            title: String(localized: "\(category.displayName) logged", comment: "Notification title after 'Log my usual' copied a meal. The value is the meal slot, e.g. Lunch."),
            body: String(localized: "\(names) · \(calories) kcal", comment: "Notification body after 'Log my usual': the meals copied, then their total calories."),
            deeplink: "peptidex://meals",
            sound: nil
        )
    }

    /// Yesterday had nothing in that slot, so the action logged nothing;
    /// without this the user would believe the meal is in.
    static func reportNothingToRepeat(_ category: MealCategory) async {
        await postNotice(
            id: "meal-repeat-empty",
            title: String(localized: "Nothing to repeat", comment: "Notification title when 'Log my usual' found no meal to copy"),
            body: String(localized: "\(category.displayName) wasn't logged yesterday. Tap to log it now.", comment: "Notification body when 'Log my usual' found no meal to copy. The value is the meal slot, e.g. Lunch."),
            deeplink: QuickAction.scanMeal.url?.absoluteString
        )
    }

    /// What the "Log my usual" control did, since a control press shows
    /// no result of its own.
    static func reportUsualMeal(_ result: LogUsualMealIntent.Resolution) async {
        switch result {
        case .logged(let category, let names, let calories):
            await postNotice(
                id: "meal-repeat-done",
                title: String(localized: "\(category.displayName) logged", comment: "Notification title after 'Log my usual' copied a meal. The value is the meal slot, e.g. Lunch."),
                body: String(localized: "\(names) · \(calories) kcal", comment: "Notification body after 'Log my usual': the meals copied, then their total calories."),
                deeplink: "peptidex://meals",
                sound: nil
            )
        case .alreadyLogged(let category):
            await postNotice(
                id: "meal-repeat-empty",
                title: String(localized: "\(category.displayName) is already logged today."),
                body: "",
                deeplink: "peptidex://meals",
                sound: nil
            )
        case .noUsual(let category):
            await postNotice(
                id: "meal-repeat-empty",
                title: String(localized: "Nothing to repeat", comment: "Notification title when 'Log my usual' found no meal to copy"),
                body: String(localized: "There's no usual \(category.displayName.localizedLowercase) yet. Log it in Winday a few times first."),
                deeplink: QuickAction.scanMeal.url?.absoluteString
            )
        case .notMealTime:
            await postNotice(
                id: "meal-repeat-empty",
                title: String(localized: "Nothing to repeat", comment: "Notification title when 'Log my usual' found no meal to copy"),
                body: String(localized: "It isn't breakfast, lunch or dinner time right now."),
                deeplink: nil
            )
        case .saveFailed:
            await postNotice(
                id: "meal-repeat-empty",
                title: String(localized: "The meal couldn't be saved. Open Winday and retry."),
                body: "",
                deeplink: "peptidex://meals"
            )
        }
    }

    /// What the "Supplements taken" control did, quietly: the control
    /// itself shows nothing after a press.
    static func reportSupplementsTaken(_ result: RoutineQuickLog.SupplementsResult) async {
        switch result {
        case .taken(let names):
            await postNotice(
                id: "supplements-taken",
                title: String(localized: "Supplements taken", comment: "Notification title after the Supplements taken control checked supplements off"),
                body: names.formatted(.list(type: .and)),
                deeplink: "peptidex://today",
                sound: nil
            )
        case .alreadyTaken:
            await postNotice(
                id: "supplements-taken",
                title: String(localized: "Your supplements for now are already checked off.", comment: "Shown when the Supplements taken control found the current moment's supplements already taken"),
                body: "",
                deeplink: "peptidex://today",
                sound: nil
            )
        case .nothingDue:
            await postNotice(
                id: "supplements-taken",
                title: String(localized: "No supplements are due right now.", comment: "Shown when the Supplements taken control found nothing due"),
                body: "",
                deeplink: "peptidex://today",
                sound: nil
            )
        }
    }

    /// What a "Habit done" control press did.
    static func reportHabitDone(_ result: RoutineQuickLog.HabitResult) async {
        await postNotice(
            id: "habit-done",
            title: String(localized: habitDoneMessage(result)),
            body: "",
            deeplink: "peptidex://habits",
            sound: nil
        )
    }

    /// One sentence for a "Habit done" outcome, shared by the control's
    /// notice and the Shortcuts action's reply.
    static func habitDoneMessage(_ result: RoutineQuickLog.HabitResult) -> LocalizedStringResource {
        switch result {
        case .done(let name):
            LocalizedStringResource("\(name) done for today.", comment: "After marking a habit done from a control or Shortcut. The value is the habit's name.")
        case .counted(let name, let value, let target):
            LocalizedStringResource("\(name): \(value) of \(target) today.", comment: "After adding one to a counted habit from a control or Shortcut: habit name, today's count, the goal.")
        case .alreadyDone(let name):
            LocalizedStringResource("\(name) is already done today.", comment: "When a habit marked done from a control or Shortcut was already done. The value is the habit's name.")
        case .missing:
            LocalizedStringResource("That habit isn't in Winday anymore.", comment: "When the habit picked for a control or Shortcut was deleted")
        }
    }

    /// An immediate local notice reporting the outcome of an action taken
    /// from a notification, which otherwise completes without a trace.
    private static func postNotice(
        id: String,
        title: String,
        body: String,
        deeplink: String?,
        sound: UNNotificationSound? = .default
    ) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = sound
        if let deeplink {
            content.userInfo = ["deeplink": deeplink]
        }
        let request = UNNotificationRequest(
            identifier: NotificationService.adHocIDPrefix + id,
            content: content,
            trigger: nil
        )
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            AppLog.notifications.error("Action notice failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Every incomplete dose a combined reminder covers: the newest day in
    /// the last 24 hours with an already-due entry at `hour:minute` for
    /// `protocolId`, and all of that day's entries in the slot. The 24-hour window lets
    /// a snooze that fires after midnight still reach yesterday's doses;
    /// keeping to one day stops it from also marking an older dose at the
    /// same time the user never took.
    static func entriesDue(
        in entries: [ProtocolEntry],
        protocolId: UUID,
        hour: Int,
        minute: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [ProtocolEntry] {
        let cutoff = now.addingTimeInterval(-24 * 60 * 60)
        let inSlot = entries.filter { entry in
            guard entry.protocolId == protocolId,
                  !entry.completed,
                  entry.date >= cutoff,
                  entry.date <= now else { return false }
            return calendar.component(.hour, from: entry.date) == hour
                && calendar.component(.minute, from: entry.date) == minute
        }
        guard let newest = inSlot.map(\.date).max() else { return [] }
        return inSlot.filter { calendar.isDate($0.date, inSameDayAs: newest) }
    }

    /// True when a dose at `hour:minute` for `protocolId` was already
    /// logged in the last 24 hours: "Mark as taken" finding nothing due
    /// then has nothing to report.
    static func isSlotLogged(
        in entries: [ProtocolEntry],
        protocolId: UUID,
        hour: Int,
        minute: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        let cutoff = now.addingTimeInterval(-24 * 60 * 60)
        return entries.contains { entry in
            entry.protocolId == protocolId
                && entry.completed
                && entry.date >= cutoff
                && entry.date <= now
                && calendar.component(.hour, from: entry.date) == hour
                && calendar.component(.minute, from: entry.date) == minute
        }
    }
}
