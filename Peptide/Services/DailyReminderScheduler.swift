import Foundation
@preconcurrency import UserNotifications

/// Turns `DailyReminderEngine`'s plan into pending notification requests.
///
/// Reconciled whenever the app becomes active or goes to the background,
/// and after anything the reminders depend on changes, so a meal logged
/// before its reminder silently cancels that day's nudge.
@MainActor
enum DailyReminderScheduler {
    nonisolated static let mealCategoryID = "MEAL_REMINDER"
    nonisolated static let mealRepeatCategoryID = "MEAL_REMINDER_REPEAT"
    /// The meal reminders again, with a prep box in the fridge to eat.
    nonisolated static let mealBoxCategoryID = "MEAL_REMINDER_BOX"
    nonisolated static let mealRepeatBoxCategoryID = "MEAL_REMINDER_REPEAT_BOX"
    nonisolated static let workoutCategoryID = "WORKOUT_REMINDER"
    nonisolated static let weighInCategoryID = "WEIGH_IN_REMINDER"
    nonisolated static let supplementCategoryID = "SUPPLEMENT_REMINDER"

    nonisolated static let scanMealAction = "SCAN_MEAL"
    nonisolated static let repeatMealAction = "REPEAT_MEAL"
    nonisolated static let eatBoxAction = "EAT_PREP_BOX"
    nonisolated static let startWorkoutAction = "START_WORKOUT"
    nonisolated static let logWeightAction = "LOG_WEIGHT"
    nonisolated static let supplementTakenAction = "SUPPLEMENT_TAKEN"
    /// A category's twin that also offers "After work", picked when the
    /// reminder is planned (see `LaterReminderEngine.offersAfterWork`).
    nonisolated static let afterWorkCategorySuffix = "_AFTER_WORK"
    /// When a put-off reminder was first delivered: its day is the one
    /// logging cancels it for.
    nonisolated static let remindedAtKey = "laterRemindedAt"

    /// When the reminder behind a delivered notification first rang: a
    /// put-off's original delivery, `deliveredAt` otherwise. Its day is
    /// the one a Done or Log my usual tapped on it logs, so an "In 1 h"
    /// that rings after midnight still ticks off the reminder's own day.
    nonisolated static func remindedAt(in userInfo: [AnyHashable: Any], deliveredAt: Date) -> Date {
        (userInfo[remindedAtKey] as? Double).map(Date.init(timeIntervalSince1970:)) ?? deliveredAt
    }

    private static var inFlight: Task<Void, Never>?

    /// Runs after any reconcile already in flight: interleaved remove and
    /// add steps from two passes could drop the other's reminders.
    /// Tonight's bedtime reminder and the next blood test's are planned with them.
    static func reconcile(dataStore: DataStore) async {
        let previous = inFlight
        let task = Task {
            await previous?.value
            await replacePending(dataStore: dataStore)
            await BedtimeReminderScheduler.reconcile(dataStore: dataStore)
            // A pause that starts holds today's dip heads-up too; the
            // energy refresh plans it again once the pause is over.
            if PauseEngine.isActive(dataStore.profile.routinePause, now: Date()) { EnergyDipReminderScheduler.cancel() }
            await LabRetestReminderScheduler.reconcile(dataStore: dataStore)
        }
        inFlight = task
        await task.value
    }

    private static func replacePending(dataStore: DataStore) async {
        let center = UNUserNotificationCenter.current()
        let calendar = Calendar.current
        // Withdraw finished put-offs first, so the budget below never counts
        // a slot that was just freed.
        let withdrawn = await withdrawFinishedPutOffs(dataStore: dataStore, calendar: calendar)
        let pending = await center.pendingNotificationRequests().map(\.identifier)
            .filter { !withdrawn.contains($0) }
        let stale = pending.filter { $0.hasPrefix(NotificationService.dailyIDPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        let others = pending.filter { !$0.hasPrefix(NotificationService.dailyIDPrefix) }

        let profile = dataStore.profile
        await withdrawFinishedDeliveries(dataStore: dataStore, calendar: calendar)
        let settings = DailyReminderSettings.load(training: profile.trainingPreferences)
        // A supplement taken "with lunch" rings at today's lunch time, and
        // the saved time follows so the list and Today show and sort by it.
        // On a day work moves lunch it moves with the lunch reminder.
        let times = SupplementPlanEngine.Times(
            settings: settings,
            bedtime: SupplementPlanEngine.bedtime(
                work: profile.workSchedule, tonight: Date(), calendar: calendar,
                closed: EveningClose.closed(on: Date(), calendar: calendar)
            )
        )
        dataStore.storeResolvedSupplementTimes(times)
        let supplements = dataStore.profile.supplements
        let hasSupplementReminders = supplements.contains { $0.reminderEnabled && $0.minuteOfDay != nil }
        let authorised = await isAuthorised
        guard settings.hasAnyEnabled || hasSupplementReminders, authorised else {
            NotificationService.shared.trackDailyReminders([])
            IgnoredReminderStore.shared.replanned([], settings: settings, dataStore: dataStore, isAuthorised: authorised)
            return
        }

        let trainingWeekdays = Set((profile.trainingPreferences?.preferredDays ?? []).map(\.calendarWeekdayValue))
        // Only today can already hold a finished workout; checking the
        // whole horizon ran one SwiftData fetch per future day.
        let today = calendar.startOfDay(for: Date())
        let trainedDays = dataStore.hasTrained(on: today, calendar: calendar) ? [today] : []
        let thisWeek = dataStore.trainedDaysInWeek(of: today, calendar: calendar)
        // Lunch and dinner offer a box only while one is in the fridge;
        // the action itself checks again when tapped.
        let hasBox = !WeeklyPrepStore.shared.freshBoxes(on: Date(), calendar: calendar).isEmpty
        // Doses and the one-off reminders are counted first; these take
        // what they leave of the pending budget (see `ReminderBudgetEngine`).
        var budgetCounts = NotificationService.budgetCounts(others)
        let fast = FastingStore.shared.active
        let workoutRunning = WorkoutSessionService.shared.activeSession != nil
        let planned = DailyReminderEngine.plan(
            settings: settings,
            trainingWeekdays: trainingWeekdays,
            now: Date(),
            calendar: calendar,
            limit: NotificationService.budgetRoom(for: .daily, pending: budgetCounts),
            work: profile.workSchedule,
            heldUntil: PauseEngine.heldUntil(.daily, pause: profile.routinePause, now: Date()),
            pickedTrainingDays: pickedTrainingDays(from: today, calendar: calendar)
        ) { kind, day in
            isInsideFast(kind, at: day, fast: fast)
                || isWorkoutUnderway(kind, on: day, running: workoutRunning, calendar: calendar)
                || isAlreadyDone(
                kind, day: day, profile: profile, trainedDays: trainedDays, thisWeek: thisWeek,
                plannedRest: plannedRest(for: day, dataStore: dataStore, calendar: calendar),
                calendar: calendar
            )
        }
        budgetCounts[.daily] = planned.count
        let dives = dataStore.recentDives
        let restAdvisedToday = isRestAdvised(dataStore: dataStore, calendar: calendar)
        let supplementReminders = SupplementEngine.reminderPlan(
            supplements, now: Date(), calendar: calendar, anchors: mergeAnchors(settings),
            limit: NotificationService.budgetRoom(for: .supplement, pending: budgetCounts),
            work: profile.workSchedule, times: times, fast: FastingStore.shared.active,
            heldUntil: PauseEngine.heldUntil(.supplement, pause: profile.routinePause, now: Date()),
            budget: ReminderBudgetPlanner.plan(
                profile: dataStore.profile, habits: dataStore.activeHabits, entries: profile.habitEntries,
                settings: settings, calendar: calendar
            ),
            isTrainingOff: { day in
                Self.isTrainingOff(
                    day, profile: profile, trainingWeekdays: trainingWeekdays,
                    trainedDays: trainedDays, thisWeek: thisWeek, dives: dives,
                    restAdvisedToday: restAdvisedToday, calendar: calendar
                )
            }
        )
        budgetCounts[.supplement] = supplementReminders.count
        // Habits planned before these grew make room until their own pass.
        NotificationService.shared.evictOverBudget(budgetCounts, among: others)

        for reminder in planned {
            // A close that chose "No box" for the reminder's day offers none.
            let offersBox = hasBox && (EveningClose.plan(for: reminder.fireDate, calendar: calendar).map { $0.boxBatchID != nil } ?? true)
            let alert = content(for: reminder, profile: profile, hasBox: offersBox, calendar: calendar)
            alert.categoryIdentifier = category(alert.categoryIdentifier, for: reminder.trigger, work: profile.workSchedule, calendar: calendar)
            await add(reminder.id, content: alert, trigger: reminder.trigger)
        }
        for reminder in supplementReminders {
            let alert = supplementContent(for: reminder.supplements, joining: reminder.joined)
            alert.categoryIdentifier = category(alert.categoryIdentifier, for: reminder.trigger, work: profile.workSchedule, calendar: calendar)
            await add(reminder.id, content: alert, trigger: reminder.trigger)
        }
        NotificationService.shared.trackDailyReminders(Set(planned.map(\.id) + supplementReminders.map(\.id)))
        IgnoredReminderStore.shared.replanned(planned, settings: settings, dataStore: dataStore, isAuthorised: true)
    }

    /// Clears delivered reminders that no longer ask for anything, so
    /// Notification Center shows only what is still open: one done since
    /// it arrived, or one from an earlier day.
    private static func withdrawFinishedDeliveries(dataStore: DataStore, calendar: Calendar) async {
        let center = UNUserNotificationCenter.current()
        let now = Date()
        let finished = await center.deliveredNotifications()
            .filter { $0.request.identifier.hasPrefix(NotificationService.dailyIDPrefix) }
            .filter { delivered in
                let day = delivered.date
                guard calendar.isDate(day, inSameDayAs: now) else { return true }
                if kind(forRequestID: delivered.request.identifier) != nil {
                    return isAlreadyDone(requestID: delivered.request.identifier, on: day, dataStore: dataStore, calendar: calendar)
                }
                let ids = delivered.request.content.userInfo["supplementIds"] as? [String] ?? []
                return !ids.isEmpty && dataStore.profile.supplements
                    .filter { ids.contains($0.id.uuidString) }
                    .allSatisfy { SupplementEngine.isTaken($0, on: day, calendar: calendar) }
            }
            .map(\.request.identifier)
        if !finished.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: finished)
        }
    }

    private static func add(_ id: String, content: UNMutableNotificationContent, trigger planned: ReminderTriggerEngine.Trigger) async {
        let trigger = UNCalendarNotificationTrigger(dateMatching: planned.components, repeats: planned.repeats)
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        } catch {
            AppLog.notifications.error("Daily reminder add failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The meal and weigh-in reminders that are on: supplement and habit
    /// reminders close to one ring with it (see `ReminderMergeEngine`),
    /// a supplement wherever work moves it on a day.
    /// The workout reminder isn't one, as it skips rest days.
    nonisolated static func mergeAnchors(_ settings: DailyReminderSettings) -> [ReminderMergeEngine.Anchor] {
        [DailyReminderKind.weighIn, .breakfast, .lunch, .dinner].compactMap { kind in
            let slot = settings.slot(kind)
            guard slot.isEnabled else { return nil }
            return ReminderMergeEngine.Anchor(
                minute: slot.hour * 60 + slot.minute, thread: NotificationService.dailyIDPrefix + kind.rawValue, kind: kind
            )
        }
    }

    /// The reminder kind a daily request was planned for; nil for
    /// supplement reminders and every other namespace.
    nonisolated static func kind(forRequestID id: String) -> DailyReminderKind? {
        guard id.hasPrefix(NotificationService.dailyIDPrefix) else { return nil }
        let rest = id.dropFirst(NotificationService.dailyIDPrefix.count)
        return DailyReminderKind(rawValue: String(rest.prefix { $0 != "-" }))
    }

    /// Whether a daily reminder about to show while Atlas is open was
    /// already done in the app. Logging a meal, weigh-in or workout does
    /// not re-plan reminders until the next background or activation, so
    /// the foreground banner checks again at delivery.
    static func isAlreadyDone(requestID: String, on day: Date, dataStore: DataStore, calendar: Calendar = .current) -> Bool {
        guard let reminderKind = Self.kind(forRequestID: requestID) else { return false }
        let running = WorkoutSessionService.shared.activeSession != nil
        if isWorkoutUnderway(reminderKind, on: day, running: running, calendar: calendar) { return true }
        let trainedDays = dataStore.hasTrained(on: day, calendar: calendar) ? [day] : []
        let thisWeek = reminderKind == .workout ? dataStore.trainedDaysInWeek(of: day, calendar: calendar) : nil
        return isAlreadyDone(
            reminderKind, day: day, profile: dataStore.profile, trainedDays: trainedDays, thisWeek: thisWeek,
            plannedRest: plannedRest(for: day, dataStore: dataStore, calendar: calendar),
            calendar: calendar
        )
    }

    /// The evening close's pick for `day` (see `EveningClose.plannedRest`),
    /// or rest once a dive ended today: the dive day quiets today's
    /// workout reminder the way "Not today" does, while Today plans the
    /// day around it (`TrainingPreferences.plansDay`). A rest or walk day
    /// from two nights of raised readings quiets it too: the Now card
    /// asks for no workout then.
    static func plannedRest(for day: Date, dataStore: DataStore, now: Date = Date(), calendar: Calendar) -> Bool? {
        plannedRest(
            for: day,
            closed: EveningClose.plannedRest(for: day, calendar: calendar),
            dives: dataStore.recentDives,
            plansDay: dataStore.profile.trainingPreferences?.plansDay ?? true,
            restAdvised: calendar.isDate(day, inSameDayAs: now) && isRestAdvised(dataStore: dataStore, now: now, calendar: calendar),
            now: now,
            calendar: calendar
        )
    }

    /// Today is a rest or walk day by the same lighter day the Now card
    /// plans from (`LighterDayEngine.Reason.advisesRest`).
    static func isRestAdvised(dataStore: DataStore, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        NowInputReader.lighterDay(dataStore: dataStore, now: now, calendar: calendar)?.advisesRest ?? false
    }

    /// `plannedRest(for:dataStore:)` from its parts. Only today: a dive
    /// says nothing about tomorrow's workout.
    nonisolated static func plannedRest(
        for day: Date,
        closed: Bool?,
        dives: [ImportedCardioWorkout],
        plansDay: Bool,
        restAdvised: Bool = false,
        now: Date,
        calendar: Calendar
    ) -> Bool? {
        let isToday = calendar.isDate(day, inSameDayAs: now)
        let diveDay = plansDay && isToday && NowInputEngine.divedToday(dives, now: now, calendar: calendar)
        return diveDay || (isToday && restAdvised) ? true : closed
    }

    /// A workout already running covers today's "Training day" reminder:
    /// it must not ring between sets. Only today: the session says nothing
    /// about tomorrow's.
    nonisolated static func isWorkoutUnderway(_ kind: DailyReminderKind, on day: Date, running: Bool, calendar: Calendar) -> Bool {
        kind == .workout && running && calendar.isDateInToday(day)
    }

    /// Whether the day containing `day` has no workout left in it: a
    /// weekday off the picked training days (unless the evening close
    /// planned training), a paused day, or one already trained or planned
    /// as rest, a dive day included. A pre-workout supplement stays quiet
    /// then.
    static func isTrainingOff(
        _ day: Date,
        profile: UserProfile,
        trainingWeekdays: Set<Int>,
        trainedDays: [Date],
        thisWeek: (week: DateInterval, count: Int)?,
        dives: [ImportedCardioWorkout] = [],
        restAdvisedToday: Bool = false,
        calendar: Calendar
    ) -> Bool {
        let picked = plannedRest(
            for: day, closed: EveningClose.plannedRest(for: day, calendar: calendar), dives: dives,
            plansDay: profile.trainingPreferences?.plansDay ?? true, restAdvised: restAdvisedToday,
            now: Date(), calendar: calendar
        )
        let offWeekday = !trainingWeekdays.isEmpty && picked != false
            && !trainingWeekdays.contains(calendar.component(.weekday, from: day))
        return offWeekday || TodayChecklistEngine.isPaused(day, profile: profile, calendar: calendar) || isAlreadyDone(
            .workout, day: day, profile: profile, trainedDays: trainedDays, thisWeek: thisWeek,
            plannedRest: picked, calendar: calendar
        )
    }

    /// `isTrainingOff` for today, read from the store.
    static func isTrainingOffToday(_ now: Date, dataStore: DataStore, calendar: Calendar = .current) -> Bool {
        let profile = dataStore.profile
        let today = calendar.startOfDay(for: now)
        return isTrainingOff(
            today,
            profile: profile,
            trainingWeekdays: Set((profile.trainingPreferences?.preferredDays ?? []).map(\.calendarWeekdayValue)),
            trainedDays: dataStore.hasTrained(on: today, calendar: calendar) ? [today] : [],
            thisWeek: dataStore.trainedDaysInWeek(of: today, calendar: calendar),
            dives: dataStore.recentDives,
            restAdvisedToday: isRestAdvised(dataStore: dataStore, now: now, calendar: calendar),
            calendar: calendar
        )
    }

    /// Whether a meal reminder ringing at `date` would fire inside the
    /// open fast, before its target: asking for a meal then would only
    /// break it. A fast started or ended reschedules.
    static func isInsideFast(_ kind: DailyReminderKind, at date: Date, fast: FastSession?) -> Bool {
        kind.mealCategory != nil && FastingEngine.isFasting(fast, at: date)
    }

    /// Today and tomorrow, where an evening close planned a workout.
    private static func pickedTrainingDays(from today: Date, calendar: Calendar) -> [Date] {
        [0, 1].compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            .filter { EveningClose.plannedRest(for: $0, calendar: calendar) == false }
    }

    /// Whether `kind` is already logged on the day containing `day`, so
    /// its reminder would only nag: a weigh-in that day, a trained day,
    /// or a meal logged under that same category. With no training
    /// weekdays picked, a day of a week whose target `thisWeek` already
    /// meets is recovery, as Today's checklist calls it, so the workout
    /// reminder stays quiet until the next week. The evening close's pick
    /// beats that guess: `plannedRest` true is recovery, false is a
    /// training day, nil means no close planned the day.
    static func isAlreadyDone(
        _ kind: DailyReminderKind,
        day: Date,
        profile: UserProfile,
        trainedDays: [Date],
        thisWeek: (week: DateInterval, count: Int)? = nil,
        plannedRest: Bool? = nil,
        calendar: Calendar
    ) -> Bool {
        switch kind {
        case .weighIn:
            profile.weightHistory.contains { calendar.isDate($0.date, inSameDayAs: day) }
        case .workout:
            plannedRest == true
                || trainedDays.contains { calendar.isDate($0, inSameDayAs: day) }
                || (plannedRest == nil
                    && isRecoveryDay(day, preferences: profile.trainingPreferences, thisWeek: thisWeek, calendar: calendar))
        case .breakfast, .lunch, .dinner:
            profile.mealHistory.contains {
                $0.category == kind.mealCategory && calendar.isDate($0.date, inSameDayAs: day)
            }
        }
    }

    private static func isRecoveryDay(
        _ day: Date,
        preferences: TrainingPreferences?,
        thisWeek: (week: DateInterval, count: Int)?,
        calendar: Calendar
    ) -> Bool {
        guard let thisWeek, thisWeek.week.contains(day) else { return false }
        return !TodayChecklistEngine.isTrainingDay(
            preferences: preferences,
            trainedToday: false,
            weekTrainedDays: thisWeek.count,
            now: day,
            calendar: calendar
        )
    }

    static var categories: Set<UNNotificationCategory> {
        let scan = UNNotificationAction(
            identifier: scanMealAction,
            title: String(localized: "Scan meal", comment: "Meal reminder action — opens the meal scanner"),
            options: [.foreground],
            icon: UNNotificationActionIcon(systemImageName: "camera.viewfinder")
        )
        let repeatMeal = UNNotificationAction(
            identifier: repeatMealAction,
            title: String(localized: "Log my usual", comment: "Meal reminder action — logs the meal the user usually has here, else yesterday's"),
            options: [.authenticationRequired],
            icon: UNNotificationActionIcon(systemImageName: "arrow.uturn.backward")
        )
        let startWorkout = UNNotificationAction(
            identifier: startWorkoutAction,
            title: String(localized: "Start workout", comment: "Workout reminder action"),
            options: [.foreground],
            icon: UNNotificationActionIcon(systemImageName: "play.fill")
        )
        let logWeight = UNTextInputNotificationAction(
            identifier: logWeightAction,
            title: String(localized: "Log weight", comment: "Weigh-in reminder action"),
            options: [.authenticationRequired],
            icon: UNNotificationActionIcon(systemImageName: "scalemass.fill"),
            textInputButtonTitle: String(localized: "Save"),
            textInputPlaceholder: String(localized: "Today's weight", comment: "Weigh-in reply field placeholder")
        )
        let eatBox = UNNotificationAction(
            identifier: eatBoxAction,
            title: String(localized: "Eat a prep box", comment: "Meal reminder action — logs one meal-prep box from the fridge"),
            options: [.authenticationRequired],
            icon: UNNotificationActionIcon(systemImageName: "shippingbox.fill")
        )
        let supplementTaken = UNNotificationAction(
            identifier: supplementTakenAction,
            title: String(localized: "Done", comment: "Supplement or habit reminder action — ticks it off for the day"),
            options: [.authenticationRequired],
            icon: UNNotificationActionIcon(systemImageName: "checkmark")
        )
        return Set(
            laterCategories(supplementCategoryID, actions: [supplementTaken])
                + laterCategories(mealCategoryID, actions: [scan])
                + laterCategories(mealRepeatCategoryID, actions: [repeatMeal, scan])
                + laterCategories(mealBoxCategoryID, actions: [eatBox, scan])
                + laterCategories(mealRepeatBoxCategoryID, actions: [eatBox, repeatMeal, scan])
                + laterCategories(workoutCategoryID, actions: [startWorkout])
                + laterCategories(weighInCategoryID, actions: [logWeight])
                + [UNNotificationCategory(identifier: PrepBoxReminderScheduler.categoryID, actions: [eatBox], intentIdentifiers: [])]
        )
    }

    /// iOS shows at most this many actions on a notification.
    private static let maxActions = 4

    /// A reminder's category with "In 1 h" after its own actions, and its
    /// `afterWorkCategorySuffix` twin with "After work" too, where both
    /// still fit in iOS's four.
    static func laterCategories(_ id: String, actions: [UNNotificationAction]) -> [UNNotificationCategory] {
        let inAnHour = UNNotificationAction(
            identifier: LaterReminderEngine.Choice.inAnHour.rawValue,
            title: String(localized: "In 1 h", comment: "Reminder action — rings again in an hour. Keep it very short."),
            options: [],
            icon: UNNotificationActionIcon(systemImageName: "clock.arrow.circlepath")
        )
        let afterWork = UNNotificationAction(
            identifier: LaterReminderEngine.Choice.afterWork.rawValue,
            title: String(localized: "After work", comment: "Reminder action — rings again once the user is home from today's shift. Keep it very short."),
            options: [],
            icon: UNNotificationActionIcon(systemImageName: "house")
        )
        let later = UNNotificationCategory(identifier: id, actions: actions + [inAnHour], intentIdentifiers: [])
        guard actions.count + 2 <= maxActions else { return [later] }
        return [
            later,
            UNNotificationCategory(identifier: id + afterWorkCategorySuffix, actions: actions + [inAnHour, afterWork], intentIdentifiers: []),
        ]
    }

    /// `base`, or its twin offering "After work" when that fits the
    /// reminder's day and the twin exists (see `laterCategories`).
    static func category(_ base: String, for trigger: ReminderTriggerEngine.Trigger, work: WorkSchedule?, calendar: Calendar) -> String {
        guard !base.isEmpty, base != mealRepeatBoxCategoryID,
              LaterReminderEngine.offersAfterWork(for: trigger, schedule: work, calendar: calendar)
        else { return base }
        return base + afterWorkCategorySuffix
    }

    // MARK: - Later

    /// Rings the reminder again for `choice`: one request per reminder,
    /// in the snooze namespace, carrying the day it was first delivered
    /// so logging that thing cancels it (see `withdrawFinishedPutOffs`).
    /// Nothing is put off into a running pause.
    static func putOff(
        _ original: UNNotificationContent,
        requestID: String,
        deliveredAt: Date,
        choice: LaterReminderEngine.Choice,
        dataStore: DataStore
    ) async {
        let now = Date()
        guard !PauseEngine.isActive(dataStore.profile.routinePause, now: now),
              let content = original.mutableCopy() as? UNMutableNotificationContent
        else { return }
        let fireDate = LaterReminderEngine.fireDate(for: choice, now: now, schedule: dataStore.profile.workSchedule, calendar: .current)
        if content.userInfo[remindedAtKey] == nil {
            content.userInfo[remindedAtKey] = deliveredAt.timeIntervalSince1970
        }
        let id = LaterReminderEngine.requestID(puttingOff: requestID)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fireDate.timeIntervalSince(now)), repeats: false)
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            NotificationService.shared.registerPendingSnooze(id: id)
        } catch {
            AppLog.notifications.error("Later reminder add failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Drops put-off reminders, pending or delivered, that no longer ask
    /// for anything, every pending one while a pause runs, and delivered
    /// ones from an earlier day, as `withdrawFinishedDeliveries` does.
    /// Returns the pending identifiers it removed.
    @discardableResult
    static func withdrawFinishedPutOffs(dataStore: DataStore, calendar: Calendar) async -> Set<String> {
        let center = UNUserNotificationCenter.current()
        let now = Date()
        let paused = PauseEngine.isActive(dataStore.profile.routinePause, now: now)
        let pending = await center.pendingNotificationRequests()
            .filter { LaterReminderEngine.isPutOff($0.identifier) }
            .filter { paused || isPutOffDone($0.identifier, content: $0.content, dataStore: dataStore, calendar: calendar) }
            .map(\.identifier)
        if !pending.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: pending)
            NotificationService.shared.forgetPending(ids: pending)
        }
        let delivered = await center.deliveredNotifications()
            .filter { LaterReminderEngine.isPutOff($0.request.identifier) }
            .filter {
                !calendar.isDate($0.date, inSameDayAs: now)
                    || isPutOffDone($0.request.identifier, content: $0.request.content, dataStore: dataStore, calendar: calendar)
            }
            .map(\.request.identifier)
        if !delivered.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: delivered)
        }
        return Set(pending)
    }

    /// Whether a put-off reminder no longer asks for anything.
    static func isPutOffDone(_ id: String, content: UNNotificationContent, dataStore: DataStore, calendar: Calendar = .current) -> Bool {
        let info = content.userInfo
        let remindedAt = (info[remindedAtKey] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date()
        return isPutOffDone(
            id,
            subject: PutOffSubject(
                remindedAt: remindedAt,
                supplementIDs: info["supplementIds"] as? [String] ?? [],
                habitIDs: info["habitIds"] as? [String] ?? []
            ),
            dataStore: dataStore,
            calendar: calendar
        )
    }

    /// What a put-off reminder is about, read off its content.
    struct PutOffSubject: Sendable {
        let remindedAt: Date
        let supplementIDs: [String]
        let habitIDs: [String]
    }

    /// Done on the day it was first delivered: its meal, weigh-in or
    /// workout logged (or a workout under way), every supplement it names
    /// taken, every habit it names done. Ones since deleted count as done.
    static func isPutOffDone(_ id: String, subject: PutOffSubject, dataStore: DataStore, calendar: Calendar = .current) -> Bool {
        let original = LaterReminderEngine.originalID(of: id)
        let day = subject.remindedAt
        if let reminderKind = kind(forRequestID: original) {
            if reminderKind == .workout, WorkoutSessionService.shared.activeSession != nil { return true }
            return isAlreadyDone(requestID: original, on: day, dataStore: dataStore, calendar: calendar)
        }
        if !subject.supplementIDs.isEmpty {
            return dataStore.profile.supplements
                .filter { subject.supplementIDs.contains($0.id.uuidString) }
                .allSatisfy { SupplementEngine.isTaken($0, on: day, calendar: calendar) }
        }
        if !subject.habitIDs.isEmpty {
            return dataStore.activeHabits
                .filter { subject.habitIDs.contains($0.id.uuidString) }
                .allSatisfy { HabitReminderEngine.isDone($0, on: day, entries: dataStore.profile.habitEntries, calendar: calendar) }
        }
        return false
    }

    // MARK: - Content

    private static func content(
        for reminder: DailyReminderEngine.Planned,
        profile: UserProfile,
        hasBox: Bool,
        calendar: Calendar
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.sound = .default
        NotificationUrgency.routine.apply(to: content)
        content.threadIdentifier = NotificationService.dailyIDPrefix + reminder.kind.rawValue
        content.title = reminder.kind.displayName

        switch reminder.kind {
        case .weighIn:
            // Names the unit the reply is read in, unless one is typed.
            let unit = profile.bodyMetrics.unit.weightSuffix
            content.body = String(localized: "Step on the scale, then reply with today's weight in \(unit).")
            content.categoryIdentifier = weighInCategoryID
            // A plain tap opens the weight sheet, not just Today.
            if let link = QuickAction.logWeight.url?.absoluteString {
                content.userInfo = ["deeplink": link]
            }
        case .workout:
            content.title = String(localized: "Training day")
            content.body = String(localized: "Your session is on the plan — tap to get started.")
            content.categoryIdentifier = workoutCategoryID
            content.userInfo = ["deeplink": "peptidex://train"]
        case .breakfast, .lunch, .dinner:
            guard let category = reminder.kind.mealCategory else { break }
            content.userInfo = ["deeplink": "peptidex://meals", "mealCategory": category.rawValue]
            guard !reminder.trigger.repeats else {
                // A repeat fires on days not known yet, so it names no
                // meals. The action still logs that day's usual: the
                // delegate reads the delivery date.
                let invite = String(
                    localized: "Or tap Log my usual to log what you usually have.",
                    comment: "Second line of a repeating meal reminder. 'Log my usual' is the notification action's title."
                )
                content.body = String(localized: "Snap your plate — logging takes a few seconds.") + "\n" + invite
                content.categoryIdentifier = mealRepeatCategoryID
                break
            }
            let source = UsualMealEngine.sourceDay(
                for: category, on: reminder.fireDate, in: profile.mealHistory, schedule: profile.workSchedule, calendar: calendar
            )
            let meals = source.map { DailyReminderEngine.meals(category, on: $0.day, in: profile.mealHistory, calendar: calendar) } ?? []
            if meals.isEmpty {
                content.body = String(localized: "Snap your plate — logging takes a few seconds.")
                content.categoryIdentifier = mealCategoryID
            } else {
                let names = meals.map(\.name).joined(separator: ", ")
                let calories = meals.reduce(0) { $0 + $1.calories }
                content.body = source?.isUsual == true
                    ? String(localized: "Your usual? \(names) · \(calories) kcal", comment: "Meal reminder body: the meal the user usually has in this slot, then its calories.")
                    : String(localized: "Same as yesterday? \(names) · \(calories) kcal")
                content.categoryIdentifier = mealRepeatCategoryID
            }
        }
        if hasBox, reminder.kind == .lunch || reminder.kind == .dinner {
            content.categoryIdentifier = content.categoryIdentifier == mealRepeatCategoryID
                ? mealRepeatBoxCategoryID
                : mealBoxCategoryID
        }
        return content
    }

    /// One supplement keeps its name as the title; several due at the
    /// same time share one notification listing each with its dose. One
    /// that rings with a meal or weigh-in reminder stacks under it. It
    /// keeps its sound: the meal reminder is skipped on a day the meal is
    /// already logged, and the supplement must still be heard then.
    private static func supplementContent(
        for supplements: [Supplement],
        joining anchor: ReminderMergeEngine.Anchor?
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.sound = .default
        NotificationUrgency.light.apply(to: content)
        content.threadIdentifier = anchor?.thread ?? NotificationService.dailyIDPrefix + "supplement"
        if supplements.count == 1, let supplement = supplements.first {
            content.title = supplement.name
            content.body = supplement.dose.isEmpty
                ? String(localized: "Time for today's supplement.", comment: "Supplement reminder body without a dose")
                : String(localized: "Time for today's dose: \(supplement.dose)", comment: "Supplement reminder body. The value is the dose, e.g. 5 g.")
        } else {
            let moments = Set(supplements.map(\.moment))
            if moments.count == 1, let moment = moments.first ?? nil {
                content.title = String(
                    localized: "Supplements \(moment.phrase)",
                    comment: "Title of a reminder for several supplements taken together. The value is e.g. 'with lunch'."
                )
            } else {
                content.title = String(localized: "Supplements", comment: "Title of a reminder for several supplements due at the same time")
            }
            content.body = supplements
                .map { $0.dose.isEmpty ? $0.name : "\($0.name) \($0.dose)" }
                .joined(separator: ", ")
        }
        content.categoryIdentifier = supplementCategoryID
        content.userInfo = [
            "deeplink": "peptidex://today",
            "supplementIds": supplements.map(\.id.uuidString),
        ]
        return content
    }

    private static var isAuthorised: Bool {
        get async {
            switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
            case .authorized, .ephemeral, .provisional: true
            default: false
            }
        }
    }
}
