import Foundation
@preconcurrency import UserNotifications

/// Outcome of a `scheduleNotifications` call. Surfaces what couldn't be scheduled
/// so the UI can warn the user (e.g., "3 reminders couldn't be scheduled").
struct ScheduleReport: Equatable {
    let requested: Int
    let scheduled: Int
    /// Protocol IDs that had at least one request dropped because of the iOS 64
    /// pending-notification limit. A protocol may also still have *some*
    /// reminders scheduled — this just means coverage is partial.
    let droppedProtocolIDs: Set<UUID>
    /// Time strings that couldn't be parsed (e.g., "25:99"). Format is
    /// "h:mm a" — anything else lands here.
    let invalidTimes: [String]
    /// Weekday values outside the ISO 1...7 range that were dropped.
    let invalidWeekdays: [Int]

    static let empty = ScheduleReport(
        requested: 0,
        scheduled: 0,
        droppedProtocolIDs: [],
        invalidTimes: [],
        invalidWeekdays: []
    )

    var hasAnyIssue: Bool {
        !droppedProtocolIDs.isEmpty || !invalidTimes.isEmpty || !invalidWeekdays.isEmpty
    }
}

@MainActor @Observable
final class NotificationService {
    static let shared = NotificationService()
    private let center = UNUserNotificationCenter.current()

    private(set) var scheduledCount = 0
    private(set) var requestedCount = 0
    private(set) var lastReport: ScheduleReport = .empty

    /// Identifiers we believe are currently pending. Used to compute the delta
    /// against new schedules so we never go through a zero-pending window.
    @ObservationIgnored private var currentIDs: Set<String> = []

    /// (weekday, hour, minute) for every dose reminder scheduled by the
    /// most recent `scheduleNotifications` call. `scheduleHabitReminders`
    /// reads this so a habit reminder never lands within
    /// `crossTypeCooldownMinutes` of a dose reminder — see
    /// `resolvedHabitFireTime`.
    ///
    /// Each app activation plans doses before habits, so this is normally
    /// the current dose schedule. A habit pass that runs first (a habit
    /// edit, the once-per-launch sync) reads the previous one, and the
    /// next activation corrects it.
    @ObservationIgnored private(set) var doseReminderSlots: [(weekday: Int, hour: Int, minute: Int)] = []

    /// iOS limit on pending notification requests per app.
    static let pendingRequestLimit = 64

    /// Slice of `pendingRequestLimit` reserved for habit reminders.
    /// Habit reminders and dose reminders share iOS's global 64-slot
    /// budget; capping habits here (and reserving the remainder for
    /// doses in `scheduleNotifications`) stops a habit-heavy user from
    /// silently evicting dose reminders past the limit. With the daily
    /// (21) and supplement (12) shares this leaves doses the same room
    /// as before those reminders became repeating.
    nonisolated static let habitRequestLimit = 26

    /// Prefix used by user-initiated snoozes. scheduleNotifications preserves
    /// IDs starting with this prefix when computing stale-dose removal.
    /// `nonisolated` so the delegate's nonisolated callback can read it without
    /// a MainActor hop.
    nonisolated static let snoozeIDPrefix = "snooze-"

    /// Prefix used by habit reminders so the peptide scheduler's set-diff
    /// doesn't sweep them away (and vice versa). Each habit reserves up to
    /// 7 weekday slots, kept distinct from the protocol/snooze namespaces.
    nonisolated static let habitIDPrefix = "habit-"

    /// Yes/no habit reminders carry a "Done" action that ticks the habit
    /// off from the lock screen. A countable habit needs a number, so its
    /// reminder only opens Habits.
    nonisolated static let habitCategoryID = "HABIT_REMINDER"
    nonisolated static let habitDoneAction = "HABIT_DONE"
    /// Countable habits and several at once: no Done, only "Later".
    nonisolated static let habitLaterCategoryID = "HABIT_REMINDER_LATER"

    /// Prefix for the user's own reminders (`LifeReminder`): one
    /// non-repeating request per reminder, owned by
    /// `scheduleLifeReminders`. They count as external requests, and as
    /// fixed moments under the daily reminder cap: the user set each one
    /// by hand, so the cap never moves them.
    nonisolated static let lifeIDPrefix = "life-"
    nonisolated static let lifeCategoryID = "LIFE_REMINDER"
    nonisolated static let lifeDoneAction = "LIFE_DONE"
    nonisolated static let lifeLaterAction = "LIFE_LATER"
    nonisolated static let lifeReminderIDKey = "lifeReminderId"

    /// Prefix for the nudges toward the user's goals (`PersonalGoal`): one
    /// non-repeating request per nudge, owned by `scheduleGoalNudges`.
    nonisolated static let goalIDPrefix = "goal-"
    nonisolated static let goalCategoryID = "GOAL_NUDGE"
    nonisolated static let goalLogAction = "GOAL_LOG"
    nonisolated static let goalIDKey = "personalGoalId"

    /// Prefix for one-shot local notifications scheduled outside the dose
    /// and habit calendar schedulers — the workout rest timer's "Rest's
    /// up" buzz and the fasting tracker's end-of-fast reminder. Before
    /// this, the rest timer talked to `UNUserNotificationCenter`
    /// directly, invisible to every other
    /// notification-coordination concern this service owns (retention
    /// audit: notifications, Phase 13 — "the rest-timer notification
    /// bypasses NotificationService entirely").
    nonisolated static let adHocIDPrefix = "adhoc-"

    /// Prefix for the meal / workout / weigh-in reminders. Their lifecycle
    /// belongs to `DailyReminderScheduler`; the dose scheduler reserves
    /// and preserves them the same way it does habits.
    nonisolated static let dailyIDPrefix = "daily-"

    /// Fixed identifier for the one "your free trial ends in 2 days"
    /// reminder. One slot at most, so re-scheduling replaces rather than
    /// stacks, and the dose scheduler reserves and preserves it the same
    /// way it does the habit and snooze namespaces.
    nonisolated static let trialReminderID = "atlas.trialReminder.ending"

    /// Minimum gap, in minutes, `scheduleHabitReminders` keeps between a
    /// habit reminder and any already-scheduled dose reminder on the same
    /// weekday. Dose reminders schedule first each launch, so habits are
    /// the side that yields — see `resolvedHabitFireTime`.
    nonisolated static let crossTypeCooldownMinutes = 10

    private init() {}

    /// Schedules a one-shot, time-interval-triggered local notification
    /// outside the dose/habit calendar schedulers — e.g. the workout rest
    /// timer's "Rest's up" buzz. `nonisolated` because its call sites
    /// (`RestTimerState`, a plain value type mutated from view code) are
    /// not themselves MainActor-isolated, matching how they already called
    /// `UNUserNotificationCenter` directly; the center itself is
    /// thread-safe. Namespaced under `adHocIDPrefix` so these requests are
    /// at least visible under one shared prefix instead of disappearing
    /// into ad hoc call sites.
    /// `deeplink` routes a tap to the screen the alert is about, like the
    /// calendar reminders' `userInfo["deeplink"]`.
    nonisolated static func scheduleOneShot(
        id: String,
        title: String,
        body: String,
        after seconds: TimeInterval,
        deeplink: String? = nil,
        categoryIdentifier: String? = nil,
        userInfo: [String: String] = [:],
        urgency: NotificationUrgency = .routine
    ) {
        let content = oneShotContent(
            title: title,
            body: body,
            deeplink: deeplink,
            categoryIdentifier: categoryIdentifier,
            userInfo: userInfo,
            urgency: urgency
        )
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
        let request = UNNotificationRequest(identifier: "\(adHocIDPrefix)\(id)", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request) { _ in /* best effort */ }
    }

    /// `categoryIdentifier` gives the alert its lock-screen actions;
    /// `userInfo` carries what the action needs, such as the fast it ends.
    nonisolated static func oneShotContent(
        title: String,
        body: String,
        deeplink: String?,
        categoryIdentifier: String? = nil,
        userInfo: [String: String] = [:],
        urgency: NotificationUrgency = .routine
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        urgency.apply(to: content)
        var info = userInfo
        if let deeplink { info["deeplink"] = deeplink }
        if !info.isEmpty { content.userInfo = info }
        if let categoryIdentifier { content.categoryIdentifier = categoryIdentifier }
        return content
    }

    /// Cancels a pending `scheduleOneShot(id:...)` request and leaves a
    /// delivered one in Notification Center.
    nonisolated static func cancelPendingOneShot(id: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["\(adHocIDPrefix)\(id)"])
    }

    /// Cancels a request previously scheduled via `scheduleOneShot(id:...)`,
    /// and clears it from Notification Center if it already fired — a
    /// "Rest's up" alert for a finished or discarded workout is stale.
    nonisolated static func cancelOneShot(id: String) {
        let identifiers = ["\(adHocIDPrefix)\(id)"]
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    /// Pure collision check + resolution for `scheduleHabitReminders`: if
    /// `(hour, minute)` lands within `crossTypeCooldownMinutes` of any
    /// entry in `occupied` — matching weekday, or any weekday when
    /// `weekday` is `nil` (a "daily" habit can collide with a dose
    /// reminder on any day of the week) — shifts the candidate forward by
    /// `crossTypeCooldownMinutes` (or, when forward would cross midnight,
    /// back to a full cooldown before every slot it would collide with) so
    /// the two don't land in the same
    /// notification-center pull. Deterministic: the same inputs always
    /// produce the same shifted time, so a reschedule never nudges an
    /// already-resolved reminder a second time.
    ///
    /// This is Atlas's only *temporal* collision guard across notification
    /// categories — the existing 64-slot budget split prevents overflow,
    /// but two reminders firing in the same minute is a UX problem the
    /// budget alone doesn't catch (retention audit, Phase 16).
    nonisolated static func resolvedHabitFireTime(
        hour: Int,
        minute: Int,
        weekday: Int?,
        avoiding occupied: [(weekday: Int, hour: Int, minute: Int)]
    ) -> (hour: Int, minute: Int) {
        let candidateMinuteOfDay = hour * 60 + minute
        let slotMinutes = occupied
            .filter { weekday == nil || $0.weekday == weekday }
            .map { $0.hour * 60 + $0.minute }
        func earliestCollision(at minuteOfDay: Int) -> Int? {
            slotMinutes.filter { abs($0 - minuteOfDay) < crossTypeCooldownMinutes }.min()
        }
        guard let firstCollision = earliestCollision(at: candidateMinuteOfDay) else { return (hour, minute) }
        let forward = candidateMinuteOfDay + crossTypeCooldownMinutes
        if forward < 24 * 60 { return (forward / 60, forward % 60) }
        // The caller keeps the weekday, so a shift past midnight would fire
        // at the start of the same day; late reminders step back a full
        // cooldown before each slot they still collide with.
        var shifted = max(0, firstCollision - crossTypeCooldownMinutes)
        while shifted > 0, let collision = earliestCollision(at: shifted) {
            shifted = max(0, collision - crossTypeCooldownMinutes)
        }
        return (shifted / 60, shifted % 60)
    }

    /// Identifies one dose reminder slot, a protocol at a wall-clock
    /// minute, so a logged dose can be matched to the reminder it makes
    /// redundant.
    nonisolated static func doseSlotKey(protocolID: UUID, date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let stamp = String(format: "%04d%02d%02d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
        return "\(protocolID.uuidString)-\(stamp)"
    }

    /// The second ring `DoseFollowUpEngine` plans for the dose at `doseTime`.
    nonisolated static func followUpID(protocolID: UUID, doseTime: Date, calendar: Calendar) -> String {
        "\(doseSlotKey(protocolID: protocolID, date: doseTime, calendar: calendar))-again"
    }

    /// The second ring of the dose a delivered reminder is for, or nil for
    /// any other reminder. Snoozing the dose withdraws it, or "Remind in
    /// 1 hour" would still ring after 30 minutes.
    nonisolated static func followUpID(
        ofDoseReminder userInfo: [AnyHashable: Any],
        deliveredAt: Date,
        calendar: Calendar
    ) -> String? {
        guard let protocolID = (userInfo["protocolId"] as? String).flatMap(UUID.init(uuidString:)),
              let hour = userInfo["hour"] as? Int,
              let minute = userInfo["minute"] as? Int,
              let doseTime = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: deliveredAt)
        else { return nil }
        return followUpID(protocolID: protocolID, doseTime: doseTime, calendar: calendar)
    }

    /// Trigger for a weekly dose slot (Calendar `weekday`, 1 = Sunday):
    /// a weekly repeat, or, when the next occurrence is already logged, a
    /// one-shot a week later (see `ReminderTriggerEngine`).
    nonisolated static func weeklyDoseTrigger(
        weekday: Int,
        hour: Int,
        minute: Int,
        now: Date,
        calendar: Calendar,
        isLogged: (Date) -> Bool
    ) -> ReminderTriggerEngine.Trigger? {
        let slot = ReminderTriggerEngine.Slot(weekday: weekday, hour: hour, minute: minute)
        return ReminderTriggerEngine.triggers(for: [slot], now: now, calendar: calendar, isSkipped: isLogged).first
    }

    func requestAuthorization() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            AppLog.notifications.error("Authorization request failed: \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    func checkAuthorization() async -> UNAuthorizationStatus {
        let settings = await center.notificationSettings()
        return settings.authorizationStatus
    }

    /// Schedules dose reminders, honoring each peptide's individual schedule. Peptides that
    /// share the same (day, time) within a protocol get consolidated into one notification
    /// to stay within the iOS 64-pending-request limit.
    ///
    /// Drop policy when over the limit: requests are sorted by next-fire-time
    /// ascending so the user keeps coverage for the soonest doses; the tail is
    /// dropped. Protocols whose requests were partially or fully dropped land
    /// in `ScheduleReport.droppedProtocolIDs` so the UI can surface a banner.
    ///
    /// `loggedSlots` holds the `doseSlotKey`s of doses already taken: their
    /// reminder is skipped for that day only.
    @discardableResult
    func scheduleNotifications(for protocols: [PeptideProtocol], loggedSlots: Set<String> = []) -> ScheduleReport {
        let calendar = Calendar.current
        let now = Date()
        var pendingRequests: [PendingRequest] = []
        // Dedup so the report shows distinct issues even when many peptides
        // share the same bad weekday or time string within a protocol.
        var invalidTimesSet: Set<String> = []
        var invalidWeekdaysSet: Set<Int> = []

        for proto in protocols where proto.status == .active {
            // Interval cadence: coalesce per-protocol by (occurrence date, time)
            // so two interval-scheduled peptides that share a slot fire one
            // notification, mirroring the weekly path's behaviour.
            appendIntervalRequestsForProtocol(
                proto,
                loggedSlots: loggedSlots,
                invalidTimes: &invalidTimesSet,
                into: &pendingRequests
            )

            let grouped = Self.weeklySlotGroups(for: proto, invalidWeekdays: &invalidWeekdaysSet)

            if Self.needsDatedWeeklyReminders(proto, now: now, calendar: calendar) {
                appendCycleBoundedWeeklyRequests(
                    proto,
                    grouped: grouped,
                    loggedSlots: loggedSlots,
                    invalidTimes: &invalidTimesSet,
                    into: &pendingRequests
                )
                continue
            }

            for (slot, peptides) in grouped {
                guard let (hour, minute) = Self.parseTime(slot.time) else {
                    if invalidTimesSet.insert(slot.time).inserted {
                        AppLog.notifications.error("Skipping invalid time \"\(slot.time, privacy: .public)\" for protocol \(proto.id.uuidString, privacy: .public)")
                    }
                    continue
                }

                let calendarWeekday = slot.day == 7 ? 1 : slot.day + 1
                guard let planned = Self.weeklyDoseTrigger(
                    weekday: calendarWeekday,
                    hour: hour,
                    minute: minute,
                    now: now,
                    calendar: calendar,
                    isLogged: { loggedSlots.contains(Self.doseSlotKey(protocolID: proto.id, date: $0, calendar: calendar)) }
                ) else { continue }

                let content = makeContent(
                    proto: proto,
                    peptides: peptides,
                    hour: hour,
                    minute: minute
                )

                let trigger = UNCalendarNotificationTrigger(
                    dateMatching: planned.components,
                    repeats: planned.repeats
                )

                // One identifier for both shapes, so swapping between the
                // weekly repeat and its skip-a-day one-shot replaces the
                // pending request in place.
                let id = "\(proto.id)-\(slot.day)-\(slot.time)"
                let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
                pendingRequests.append(PendingRequest(
                    request: request,
                    protocolID: proto.id,
                    nextFireDate: planned.nextFireDate
                ))
            }
        }

        // Sort by next-fire-time ascending so we keep coverage for the soonest
        // doses; over-the-limit requests fall off the tail.
        pendingRequests.sort { $0.nextFireDate < $1.nextFireDate }

        // Doses yield only to the one-off requests (snoozes, timers, the
        // fridge and the like); daily, supplement and habit reminders past
        // the planned limit make room instead (see `ReminderBudgetEngine`).
        let owned = currentIDs.filter { Self.isOwnedByAnotherScheduler($0) }
        var budgetCounts = Self.budgetCounts(Array(owned))
        let doseLimit = ReminderBudgetEngine.room(for: .dose, pending: budgetCounts)
        let kept = Array(pendingRequests.prefix(doseLimit))
        let dropped = Array(pendingRequests.dropFirst(doseLimit))
        let droppedProtocolIDs = Set(dropped.map(\.protocolID))
        // Second rings take only the room the doses themselves leave.
        let followUps = Array(
            followUpRequests(for: protocols, loggedSlots: loggedSlots, now: now, calendar: calendar)
                .prefix(max(0, doseLimit - kept.count))
        )
        budgetCounts[.dose] = kept.count + followUps.count
        let preserved = owned.subtracting(evictOverBudget(budgetCounts, among: Array(owned)))

        let newIDs = Set((kept + followUps).map(\.request.identifier))
        // Snoozes, habit / daily / ad-hoc reminders, the trial reminder and
        // the Sunday recap share the pending pool but belong to other
        // schedulers; the set-diff must never sweep them.
        let toRemove = currentIDs.subtracting(newIDs).subtracting(preserved)

        if !toRemove.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: Array(toRemove))
        }
        for entry in kept + followUps {
            center.add(entry.request)
        }

        currentIDs = newIDs.union(preserved)
        requestedCount = pendingRequests.count
        scheduledCount = kept.count

        // Snapshot (weekday, hour, minute) for every surviving dose
        // reminder so `scheduleHabitReminders` can steer clear of them.
        // `nextFireDate` is the concrete next occurrence already computed
        // above, so deriving weekday/hour/minute back out of it (rather
        // than plumbing the original DateComponents through PendingRequest)
        // keeps this a read-only addition to an already-built value.
        doseReminderSlots = kept.map { entry in
            let comps = calendar.dateComponents([.weekday, .hour, .minute], from: entry.nextFireDate)
            return (weekday: comps.weekday ?? 1, hour: comps.hour ?? 0, minute: comps.minute ?? 0)
        }

        let report = ScheduleReport(
            requested: pendingRequests.count,
            scheduled: kept.count,
            droppedProtocolIDs: droppedProtocolIDs,
            invalidTimes: Array(invalidTimesSet),
            invalidWeekdays: Array(invalidWeekdaysSet)
        )
        lastReport = report

        if report.hasAnyIssue {
            AppLog.notifications.warning(
                "Schedule issues — requested: \(report.requested, privacy: .public), scheduled: \(report.scheduled, privacy: .public), dropped protocols: \(report.droppedProtocolIDs.count, privacy: .public), invalid times: \(report.invalidTimes.count, privacy: .public), invalid weekdays: \(report.invalidWeekdays.count, privacy: .public)"
            )
        }

        return report
    }

    /// Reconciles in-memory tracker against actual pending requests. Call on app
    /// activation to recover from force-quit states where stale pending requests
    /// from a previous run exist that we no longer track.
    func reconcilePendingState() async {
        let pending = await center.pendingNotificationRequests()
        currentIDs = Set(pending.map(\.identifier))
    }

    /// The habit pass in flight, so two passes never interleave their
    /// remove and add steps and drop each other's reminders.
    @ObservationIgnored private var habitReminderPass: Task<Void, Never>?

    /// Replaces every pending habit reminder with `HabitReminderEngine`'s
    /// plan: repeating triggers, skipping a day the habit is already
    /// done. Only habits with a `reminderTime` produce requests. Uses the
    /// `habit-` ID namespace so the dose scheduler's set-diff leaves them
    /// alone. Runs after any pass already in flight.
    func scheduleHabitReminders(for habits: [Habit], entries: [HabitEntry]) async {
        let previous = habitReminderPass
        let pass = Task {
            await previous?.value
            await replaceHabitReminders(habits: habits, entries: entries)
        }
        habitReminderPass = pass
        await pass.value
    }

    private func replaceHabitReminders(habits: [Habit], entries: [HabitEntry]) async {
        // Read from iOS rather than `currentIDs`, which is empty until
        // `reconcilePendingState` runs and would miss requests from an
        // earlier launch, including the repeating ones older builds made.
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let stale = pending.filter { $0.hasPrefix(Self.habitIDPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        currentIDs = currentIDs.filter { !$0.hasPrefix(Self.habitIDPrefix) }

        let calendar = Calendar.current
        await withdrawFinishedHabitDeliveries(habits: habits, entries: entries, calendar: calendar)
        let settings = DailyReminderSettings.load(training: nil)
        let profile = DataStore.current?.profile
        // Habits rank last: they take what every other source leaves.
        let budgetCounts = Self.budgetCounts(pending.filter { !$0.hasPrefix(Self.habitIDPrefix) })
        let planned = HabitReminderEngine.plan(
            habits: habits,
            entries: entries,
            now: Date(),
            calendar: calendar,
            occupied: doseReminderSlots,
            anchors: DailyReminderScheduler.mergeAnchors(settings),
            limit: Self.budgetRoom(for: .habit, pending: budgetCounts),
            work: profile?.workSchedule,
            heldUntil: PauseEngine.heldUntil(.habit, pause: profile?.routinePause, now: Date()),
            budget: profile.map {
                ReminderBudgetPlanner.plan(profile: $0, habits: habits, entries: entries, settings: settings, calendar: calendar)
            } ?? .off,
            bedtime: BedtimeReminderScheduler.plannedRing(
                work: profile?.workSchedule, pause: profile?.routinePause, now: Date(), calendar: calendar
            ),
            close: { EveningClose.closed(on: $0, calendar: calendar) }
        )
        for reminder in HabitReminderEngine.batched(planned) {
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: reminder.trigger.components,
                repeats: reminder.trigger.repeats
            )
            let content = habitReminderContent(for: reminder.habits, hour: reminder.trigger.components.hour ?? 0, joining: reminder.joined)
            content.categoryIdentifier = DailyReminderScheduler.category(
                content.categoryIdentifier, for: reminder.trigger, work: profile?.workSchedule, calendar: calendar
            )
            let request = UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger)
            do {
                try await center.add(request)
                currentIDs.insert(reminder.id)
            } catch {
                AppLog.notifications.error("Habit reminder add failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    @ObservationIgnored private var lifeReminderPass: Task<Void, Never>?
    @ObservationIgnored private var goalNudgePass: Task<Void, Never>?

    /// Replaces every pending goal nudge with the plan for the next few
    /// days (`GoalEngine.plan`): one in the start of a free gap, soonest
    /// first. A routine pause holds them like habit reminders. Runs after
    /// any pass already in flight.
    func scheduleGoalNudges(
        goals: [PersonalGoal], logs: [PersonalGoalLog], work: WorkSchedule?, pause: RoutinePause?,
        conditions: GoalEngine.Conditions = GoalEngine.Conditions()
    ) async {
        let previous = goalNudgePass
        let pass = Task {
            await previous?.value
            await replaceGoalNudges(goals: goals, logs: logs, work: work, pause: pause, conditions: conditions)
        }
        goalNudgePass = pass
        await pass.value
    }

    private func replaceGoalNudges(
        goals: [PersonalGoal], logs: [PersonalGoalLog], work: WorkSchedule?, pause: RoutinePause?,
        conditions: GoalEngine.Conditions
    ) async {
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let stale = pending.filter { $0.hasPrefix(Self.goalIDPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        currentIDs = currentIDs.filter { !$0.hasPrefix(Self.goalIDPrefix) }

        let calendar = Calendar.current
        let now = Date()
        let held = PauseEngine.heldUntil(.habit, pause: pause, now: now)
        let nudges = GoalEngine.plan(goals: goals, entries: logs, work: work, now: now, calendar: calendar, conditions: conditions)
            .filter { !PauseEngine.isHeld($0.fireDate, until: held) }
        for nudge in nudges {
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: nudge.fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let identifier = Self.goalIDPrefix + nudge.id
            let request = UNNotificationRequest(identifier: identifier, content: goalNudgeContent(nudge), trigger: trigger)
            do {
                try await center.add(request)
                currentIDs.insert(identifier)
            } catch {
                AppLog.notifications.error("Goal nudge add failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func goalNudgeContent(_ nudge: GoalEngine.Nudge) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = nudge.goal.title
        content.body = GoalFormat.nudgeBody(nudge)
        content.categoryIdentifier = Self.goalCategoryID
        content.userInfo = [Self.goalIDKey: nudge.goal.id.uuidString, "deeplink": "peptidex://goals"]
        content.sound = .default
        content.threadIdentifier = "atlas.goals"
        return content
    }

    /// Replaces every pending life reminder with the soonest ones still to
    /// come (`LifeReminderEngine.toSchedule`), each at its exact date.
    /// They ring through a routine pause: each was set by hand for that
    /// moment. Runs after any pass already in flight.
    func scheduleLifeReminders(_ reminders: [LifeReminder]) async {
        let previous = lifeReminderPass
        let pass = Task {
            await previous?.value
            await replaceLifeReminders(reminders)
        }
        lifeReminderPass = pass
        await pass.value
    }

    private func replaceLifeReminders(_ reminders: [LifeReminder]) async {
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let stale = pending.filter { $0.hasPrefix(Self.lifeIDPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        currentIDs = currentIDs.filter { !$0.hasPrefix(Self.lifeIDPrefix) }
        await withdrawFinishedLifeDeliveries(reminders)

        let calendar = Calendar.current
        for reminder in LifeReminderEngine.toSchedule(reminders, now: Date()) {
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.dueAt)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let identifier = Self.lifeIDPrefix + reminder.id.uuidString
            let request = UNNotificationRequest(identifier: identifier, content: lifeReminderContent(reminder), trigger: trigger)
            do {
                try await center.add(request)
                currentIDs.insert(identifier)
            } catch {
                AppLog.notifications.error("Life reminder add failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Clears a delivered reminder once it is done, moved or deleted.
    private func withdrawFinishedLifeDeliveries(_ reminders: [LifeReminder]) async {
        let byID = Dictionary(reminders.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        let finished = await center.deliveredNotifications()
            .filter { $0.request.identifier.hasPrefix(Self.lifeIDPrefix) }
            .filter { delivered in
                let id = delivered.request.content.userInfo[Self.lifeReminderIDKey] as? String ?? ""
                guard let reminder = byID[id], !reminder.isFinished else { return true }
                return reminder.dueAt > delivered.date
            }
            .map(\.request.identifier)
        if !finished.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: finished)
        }
    }

    private func lifeReminderContent(_ reminder: LifeReminder) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.repeatRule?.displayName
            ?? String(localized: "Reminder", comment: "Body of a one-off reminder the user set for themselves.")
        content.categoryIdentifier = Self.lifeCategoryID
        content.userInfo = [Self.lifeReminderIDKey: reminder.id.uuidString, "deeplink": "peptidex://habits"]
        content.sound = .default
        content.threadIdentifier = "atlas.lifeReminders"
        return content
    }

    /// Clears delivered habit reminders that no longer ask for anything:
    /// every habit it names is done since, archived or deleted, or the
    /// reminder is from an earlier day.
    private func withdrawFinishedHabitDeliveries(habits: [Habit], entries: [HabitEntry], calendar: Calendar) async {
        let now = Date()
        let finished = await center.deliveredNotifications()
            .filter { $0.request.identifier.hasPrefix(Self.habitIDPrefix) }
            .filter { delivered in
                guard calendar.isDate(delivered.date, inSameDayAs: now) else { return true }
                let named = delivered.request.content.userInfo["habitIds"] as? [String] ?? []
                let open = habits.filter { named.contains($0.id.uuidString) }
                return open.allSatisfy {
                    HabitReminderEngine.isDone($0, on: delivered.date, entries: entries, calendar: calendar)
                }
            }
            .map(\.request.identifier)
        if !finished.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: finished)
        }
    }

    /// One habit reads as itself; several due at once share one banner
    /// that names them. All habit reminders stack in one thread.
    /// One that rings with a meal or weigh-in reminder stacks under it,
    /// keeping its sound for a day that reminder is skipped.
    private func habitReminderContent(
        for habits: [Habit],
        hour: Int,
        joining anchor: ReminderMergeEngine.Anchor?
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        let ids = habits.map(\.id.uuidString)
        if habits.count == 1, let habit = habits.first {
            content.title = habit.name
            if let target = habit.targetValue {
                content.body = String(localized: "Goal today: \(target). Tap to log it.", comment: "Habit reminder body — countable habits, value is the target.")
                content.categoryIdentifier = Self.habitLaterCategoryID
            } else {
                content.body = String(localized: "Tap to tick it off for today.", comment: "Habit reminder body — yes/no habits.")
                content.categoryIdentifier = Self.habitCategoryID
            }
            content.userInfo = ["habitId": habit.id.uuidString, "habitIds": ids, "deeplink": "peptidex://habits"]
        } else {
            content.categoryIdentifier = Self.habitLaterCategoryID
            content.title = Self.habitBatchTitle(hour: hour)
            content.body = habits.map(\.name).formatted(.list(type: .and))
            content.userInfo = ["habitIds": ids, "deeplink": "peptidex://habits"]
        }
        content.sound = .default
        NotificationUrgency.light.apply(to: content)
        content.threadIdentifier = anchor?.thread ?? "atlas.habits"
        return content
    }

    private static func habitBatchTitle(hour: Int) -> String {
        switch hour {
        case ..<12: String(localized: "Morning habits", comment: "Title of one reminder for several habits due in the morning.")
        case ..<17: String(localized: "Afternoon habits", comment: "Title of one reminder for several habits due in the afternoon.")
        default:    String(localized: "Evening habits", comment: "Title of one reminder for several habits due in the evening.")
        }
    }

    /// Withdraws what still nags about a dose the user just logged: any
    /// snooze of its reminder, and the reminder already sitting in
    /// Notification Center. A reminder still to come today is dropped by
    /// re-planning with the slot in `scheduleNotifications`' `loggedSlots`.
    func clearReminders(for entry: ProtocolEntry) async {
        let calendar = Calendar.current
        let protocolId = entry.protocolId.uuidString
        let hour = calendar.component(.hour, from: entry.date)
        let minute = calendar.component(.minute, from: entry.date)
        func isForDose(_ content: UNNotificationContent) -> Bool {
            content.userInfo["protocolId"] as? String == protocolId
                && content.userInfo["hour"] as? Int == hour
                && content.userInfo["minute"] as? Int == minute
        }
        let snoozes = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(Self.snoozeIDPrefix) && isForDose($0.content) }
            .map(\.identifier)
        if !snoozes.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: snoozes)
            currentIDs.subtract(snoozes)
        }
        let delivered = await center.deliveredNotifications()
            .filter { isForDose($0.request.content) }
            .map(\.request.identifier)
        if !delivered.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: delivered)
        }
    }

    /// Tracks a snooze identifier the delegate just submitted to UNUserNotificationCenter
    /// so subsequent scheduleNotifications calls can preserve it across set-diff.
    /// The actual UN add happens in the delegate's nonisolated callback because
    /// UNUserNotificationCenter is thread-safe and UNNotificationRequest is not Sendable.
    func registerPendingSnooze(id: String) {
        currentIDs.insert(id)
    }

    /// Stops tracking requests another scheduler just removed, so budget
    /// counts don't hold on to slots that are free again.
    func forgetPending(ids: [String]) {
        currentIDs.subtract(ids)
    }

    /// Schedules the trial-ending reminder at `fireDate`. Never prompts for
    /// permission — a purchase is not the moment to ask — so it silently
    /// skips when notifications aren't already authorised.
    func scheduleTrialReminder(body: String, fireDate: Date) async {
        switch await checkAuthorization() {
        case .authorized, .provisional, .ephemeral: break
        default: return
        }
        let interval = fireDate.timeIntervalSinceNow
        guard interval > 0 else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Winday Pro trial", comment: "Trial-ending reminder title.")
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(identifier: Self.trialReminderID, content: content, trigger: trigger)
        center.removePendingNotificationRequests(withIdentifiers: [Self.trialReminderID])
        do {
            try await center.add(request)
            currentIDs.insert(Self.trialReminderID)
        } catch {
            AppLog.notifications.error("Trial reminder add failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Drops the trial-ending reminder once auto-renew is off: its "you'll
    /// be charged" line is false for a trial the user already cancelled.
    func cancelTrialReminder() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.trialReminderID])
        currentIDs.remove(Self.trialReminderID)
    }

    struct TimeslotKey: Hashable {
        let day: Int
        let time: String
    }

    /// Weekly cadence: peptides grouped by (day, time) so co-scheduled
    /// peptides combine into one notification. A time or weekday listed
    /// twice still names each peptide once.
    static func weeklySlotGroups(
        for proto: PeptideProtocol,
        invalidWeekdays: inout Set<Int>
    ) -> [TimeslotKey: [Peptide]] {
        var grouped: [TimeslotKey: [Peptide]] = [:]
        for peptide in proto.peptides {
            let schedule = proto.schedule(for: peptide.id)
            if schedule.isInterval { continue }
            for timeString in schedule.preferredTimes {
                for day in schedule.daysOfWeek {
                    guard (1...7).contains(day) else {
                        if invalidWeekdays.insert(day).inserted {
                            AppLog.notifications.error("Skipping invalid weekday \(day, privacy: .public) for protocol \(proto.id.uuidString, privacy: .public)")
                        }
                        continue
                    }
                    let key = TimeslotKey(day: day, time: timeString)
                    if grouped[key]?.contains(where: { $0.id == peptide.id }) == true { continue }
                    grouped[key, default: []].append(peptide)
                }
            }
        }
        return grouped
    }

    private struct PendingRequest {
        let request: UNNotificationRequest
        let protocolID: UUID
        let nextFireDate: Date
    }

    func registerCategories() {
        // Logs in place: the delegate marks the doses and flushes the
        // save without UI, so launching the app only added friction. An
        // unlocked device is still required to write to the log.
        let markAction = UNNotificationAction(
            identifier: "MARK_TAKEN",
            title: String(localized: "Mark as taken", comment: "Dose reminder action — logs the dose."),
            options: [.authenticationRequired]
        )
        // Three snooze options instead of one — long-press on the
        // notification banner reveals up to 4 actions on iOS, so
        // we can give the user a real choice instead of one fixed
        // 15-min default. The action identifier carries the
        // duration in minutes so the delegate can branch with a
        // single shared handler.
        let snooze15 = UNNotificationAction(
            identifier: "SNOOZE_15",
            title: String(localized: "Remind in 15 min", comment: "Dose reminder action — snooze 15 minutes."),
            options: []
        )
        let snooze30 = UNNotificationAction(
            identifier: "SNOOZE_30",
            title: String(localized: "Remind in 30 min", comment: "Dose reminder action — snooze 30 minutes."),
            options: []
        )
        let snooze60 = UNNotificationAction(
            identifier: "SNOOZE_60",
            title: String(localized: "Remind in 1 hour", comment: "Dose reminder action — snooze 1 hour."),
            options: []
        )
        let category = UNNotificationCategory(
            identifier: "DOSE_REMINDER",
            actions: [markAction, snooze15, snooze30, snooze60],
            intentIdentifiers: []
        )
        let habitDone = UNNotificationAction(
            identifier: Self.habitDoneAction,
            title: String(localized: "Done", comment: "Supplement or habit reminder action — ticks it off for the day"),
            options: [.authenticationRequired],
            icon: UNNotificationActionIcon(systemImageName: "checkmark")
        )
        let habitCategories = DailyReminderScheduler.laterCategories(Self.habitCategoryID, actions: [habitDone])
            + DailyReminderScheduler.laterCategories(Self.habitLaterCategoryID, actions: [])
        let lifeCategory = UNNotificationCategory(
            identifier: Self.lifeCategoryID,
            actions: [
                UNNotificationAction(
                    identifier: Self.lifeDoneAction,
                    title: String(localized: "Done", comment: "Supplement or habit reminder action — ticks it off for the day"),
                    options: [.authenticationRequired],
                    icon: UNNotificationActionIcon(systemImageName: "checkmark")
                ),
                UNNotificationAction(
                    identifier: Self.lifeLaterAction,
                    title: String(localized: "In 1 h", comment: "Reminder action — rings again in an hour. Keep it very short."),
                    options: [],
                    icon: UNNotificationActionIcon(systemImageName: "clock.arrow.circlepath")
                ),
            ],
            intentIdentifiers: []
        )
        let goalCategory = UNNotificationCategory(
            identifier: Self.goalCategoryID,
            actions: [
                UNNotificationAction(
                    identifier: Self.goalLogAction,
                    title: String(localized: "Log it", comment: "Goal nudge action — adds one step of work to the goal. Keep it very short."),
                    options: [.authenticationRequired],
                    icon: UNNotificationActionIcon(systemImageName: "plus")
                ),
            ],
            intentIdentifiers: []
        )
        center.setNotificationCategories(
            DailyReminderScheduler.categories.union(habitCategories).union(BedtimeReminderScheduler.categories).union([
                category,
                FastingStore.reminderCategory,
                FridgeReminderScheduler.category,
                lifeCategory,
                goalCategory,
                WeeklySummaryNotificationScheduler.category,
            ])
        )
    }

    /// Replaces the tracked daily-reminder IDs with the set
    /// `DailyReminderScheduler` just scheduled, so the dose scheduler's
    /// slot budget counts them.
    func trackDailyReminders(_ ids: Set<String>) {
        currentIDs = currentIDs.filter { !$0.hasPrefix(Self.dailyIDPrefix) }.union(ids)
    }

    /// Keeps the slot budget in step with a single-request scheduler
    /// (the meal-prep box reminder) that adds or removes its request
    /// outside this service.
    func trackExternalReminder(_ id: String, isPending: Bool) {
        if isPending {
            currentIDs.insert(id)
        } else {
            currentIDs.remove(id)
        }
    }

    /// Returns the snooze duration (in seconds) for a notification
    /// action identifier, or nil when the identifier isn't a
    /// snooze. Lets `NotificationDelegate` share one
    /// reschedule code path across the three durations.
    ///
    /// `nonisolated` because this is a pure switch over the
    /// identifier string — no actor state is touched. The default
    /// MainActor isolation from the enclosing class would make
    /// `NotificationDelegate`'s synchronous call site illegal
    /// under Swift 6.
    nonisolated static func snoozeDuration(forActionIdentifier identifier: String) -> TimeInterval? {
        switch identifier {
        case "SNOOZE", "SNOOZE_15":  return 15 * 60
        case "SNOOZE_30":            return 30 * 60
        case "SNOOZE_60":            return 60 * 60
        default:                     return nil
        }
    }

    /// Removes pending requests and the ones already sitting in
    /// Notification Center, so no dose reminder outlives an erase.
    func cancelAll() {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        currentIDs.removeAll()
        doseReminderSlots = []
        scheduledCount = 0
        requestedCount = 0
        lastReport = .empty
    }

    /// True for a pending request that the dose scheduler doesn't own:
    /// snoozes, habit / daily / ad-hoc reminders, the trial reminder, the
    /// Sunday recap, the meal-prep box reminder, the fridge's use-by
    /// reminder, the bedtime reminder, its put-off and the evening close, the next blood test reminder, and recipe cooking timers. Shared by the dose set-diff, its slot reservation and
    /// `cancelProtocolReminders` so the three can never disagree.
    static func isOwnedByAnotherScheduler(_ identifier: String) -> Bool {
        let prefixes = [
            Self.snoozeIDPrefix, Self.habitIDPrefix, Self.dailyIDPrefix, Self.adHocIDPrefix,
            Self.lifeIDPrefix, Self.goalIDPrefix, CookingTimers.identifierPrefix,
        ]
        return prefixes.contains { identifier.hasPrefix($0) }
            || identifier == Self.trialReminderID
            || identifier == WeeklySummaryNotificationScheduler.identifier
            || identifier == PrepBoxReminderScheduler.identifier
            || identifier == FridgeReminderScheduler.identifier
            || identifier == BedtimeReminderScheduler.identifier
            || identifier == BedtimeReminderScheduler.laterIdentifier
            || identifier == BedtimeReminderScheduler.closeIdentifier
            || identifier == LabRetestReminderScheduler.identifier
            || identifier == EnergyDipReminderScheduler.identifier
    }

    /// Which budget source a pending request counts against (see
    /// `ReminderBudgetEngine.Source`).
    static func budgetSource(of identifier: String) -> ReminderBudgetEngine.Source {
        if identifier.hasPrefix(habitIDPrefix) { return .habit }
        if identifier.hasPrefix(dailyIDPrefix + "supplement-") { return .supplement }
        if identifier.hasPrefix(dailyIDPrefix) { return .daily }
        return isOwnedByAnotherScheduler(identifier) ? .external : .dose
    }

    static func budgetCounts(_ identifiers: [String]) -> [ReminderBudgetEngine.Source: Int] {
        Dictionary(identifiers.map { (budgetSource(of: $0), 1) }, uniquingKeysWith: +)
    }

    /// `ReminderBudgetEngine.room`, logged when it is under the source's
    /// share: those reminders were cut short to make room for doses.
    static func budgetRoom(for source: ReminderBudgetEngine.Source, pending: [ReminderBudgetEngine.Source: Int]) -> Int {
        let room = ReminderBudgetEngine.room(for: source, pending: pending)
        if room < ReminderBudgetEngine.share(of: source) {
            AppLog.notifications.info("Pending budget: \(String(describing: source), privacy: .public) reminders limited to \(room, privacy: .public)")
        }
        return room
    }

    /// Removes the lowest-ranked pending requests among `identifiers`
    /// past `ReminderBudgetEngine.plannedLimit`, so a pass that grew can't
    /// push iOS past its 64 and have it discard requests of its choosing,
    /// a dose among them. Never doses or one-off requests. The evicted
    /// source plans again into the room left at its next pass, which runs
    /// on every foreground and background.
    @discardableResult
    func evictOverBudget(_ pending: [ReminderBudgetEngine.Source: Int], among identifiers: [String]) -> Set<String> {
        let evictions = ReminderBudgetEngine.evictions(pending: pending)
        guard !evictions.isEmpty else { return [] }
        let evicted = evictions.flatMap { source, count in
            identifiers.filter { Self.budgetSource(of: $0) == source }.sorted(by: >).prefix(count)
        }
        guard !evicted.isEmpty else { return [] }
        center.removePendingNotificationRequests(withIdentifiers: evicted)
        currentIDs.subtract(evicted)
        AppLog.notifications.warning("Pending budget full: removed \(evicted.count, privacy: .public) lower-priority reminders to keep doses")
        return Set(evicted)
    }

    /// Wipes only the protocol-dose reminders, leaving every other
    /// scheduler's requests (see `isOwnedByAnotherScheduler`) intact. Used
    /// when the user disables dose reminders — flipping that switch shouldn't silently break their habit reminders.
    func cancelProtocolReminders() {
        let toKeep = currentIDs.filter { Self.isOwnedByAnotherScheduler($0) }
        let toRemove = currentIDs.subtracting(toKeep)
        if !toRemove.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: Array(toRemove))
        }
        currentIDs = toKeep
        // Habit reminders stop stepping around doses that no longer fire
        // on their next re-plan.
        doseReminderSlots = []
        scheduledCount = 0
        requestedCount = 0
        lastReport = .empty
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    private static func parseTime(_ timeString: String) -> (Int, Int)? {
        guard let date = timeFormatter.date(from: timeString) else { return nil }
        let calendar = Calendar.current
        return (calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }

    /// How many future occurrences to pre-schedule for an every-N-days
    /// protocol. iOS caps total pending requests at 64; this leaves
    /// breathing room for multiple interval protocols + weekly ones.
    /// `PeptideApp` re-plans doses on every activation, so the queue gets
    /// topped up as occurrences fire.
    private static let intervalLookahead: Int = 12

    /// Days of dated reminders pre-scheduled for a weekly protocol near a
    /// cycle boundary. Same top-up-on-activation model as `intervalLookahead`.
    private static let cycleBoundedLookaheadDays: Int = 14

    private func makeContent(
        proto: PeptideProtocol,
        peptides: [Peptide],
        hour: Int,
        minute: Int
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        if let peptide = peptides.first, peptides.count == 1 {
            content.title = String(
                localized: "Time for \(peptide.abbreviation)",
                comment: "Dose reminder title — value is the compound's abbreviation."
            )
            let dose = proto.dose(for: peptide.id)
            content.body = dose.isEmpty ? peptide.name : "\(peptide.name) \u{2022} \(dose)"
        } else {
            let names = peptides.map(\.abbreviation).joined(separator: ", ")
            content.title = proto.name
            content.body = names
        }
        content.sound = .default
        NotificationUrgency.dose.apply(to: content)
        content.categoryIdentifier = "DOSE_REMINDER"
        // Group all reminders for a single protocol into one thread
        // so iOS stacks them in Notification Center instead of
        // showing N flat entries. Cuts visual fatigue for users on
        // a multi-dose-per-day schedule.
        content.threadIdentifier = proto.id.uuidString
        // A plain tap lands on Today, where the dose is logged.
        content.userInfo = [
            "protocolId": proto.id.uuidString,
            "hour": hour,
            "minute": minute,
            "deeplink": "peptidex://today",
        ]
        return content
    }

    /// The extra rings of `DoseFollowUpEngine` for every protocol that
    /// opts in, soonest first. Each carries its dose's content and slot,
    /// so "Mark as taken" logs that dose and logging it withdraws the
    /// delivered ring (see `clearReminders`).
    private func followUpRequests(
        for protocols: [PeptideProtocol],
        loggedSlots: Set<String>,
        now: Date,
        calendar: Calendar
    ) -> [PendingRequest] {
        protocols
            .filter { $0.status == .active && DoseFollowUpEngine.isEnabled(for: $0.id) }
            .flatMap { proto -> [PendingRequest] in
                let slots = Self.doseSlots(for: proto, now: now, calendar: calendar)
                let fireDates = DoseFollowUpEngine.fireDates(doseTimes: Array(slots.keys), now: now) {
                    loggedSlots.contains(Self.doseSlotKey(protocolID: proto.id, date: $0, calendar: calendar))
                }
                return fireDates.compactMap { fireDate -> PendingRequest? in
                    let doseTime = fireDate.addingTimeInterval(-TimeInterval(DoseFollowUpEngine.delayMinutes * 60))
                    // "Mark as taken" finds the dose by its time on the
                    // day it is tapped, so a ring past midnight would log
                    // the next day's dose.
                    guard let peptides = slots[doseTime], calendar.isDate(fireDate, inSameDayAs: doseTime) else { return nil }
                    return followUpRequest(proto: proto, peptides: peptides, doseTime: doseTime, fireDate: fireDate, calendar: calendar)
                }
            }
            .sorted { $0.nextFireDate < $1.nextFireDate }
    }

    private func followUpRequest(
        proto: PeptideProtocol,
        peptides: [Peptide],
        doseTime: Date,
        fireDate: Date,
        calendar: Calendar
    ) -> PendingRequest {
        let content = makeContent(
            proto: proto,
            peptides: peptides,
            hour: calendar.component(.hour, from: doseTime),
            minute: calendar.component(.minute, from: doseTime)
        )
        content.subtitle = String(localized: "Not logged yet", comment: "Subtitle of the second dose reminder, 30 minutes after a dose that isn't logged")
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
            repeats: false
        )
        // By the dose's minute: a protocol dosing twice a day gets two.
        let id = Self.followUpID(protocolID: proto.id, doseTime: doseTime, calendar: calendar)
        return PendingRequest(
            request: UNNotificationRequest(identifier: id, content: content, trigger: trigger),
            protocolID: proto.id,
            nextFireDate: fireDate
        )
    }

    /// Every dose time of `proto` in the coming week (today plus seven
    /// days, so a weekly dose is always in view) with the peptides due
    /// then, as the reminders above plan them: weekly days and
    /// every-N-days dates, on-cycle days only.
    static func doseSlots(for proto: PeptideProtocol, now: Date, calendar: Calendar) -> [Date: [Peptide]] {
        let today = calendar.startOfDay(for: now)
        var slots: [Date: [Peptide]] = [:]
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  CyclePhaseEngine.isOnCycle(day, protocol: proto, calendar: calendar) else { continue }
            for peptide in proto.peptides {
                let schedule = proto.schedule(for: peptide.id)
                guard isDoseDay(day, schedule: schedule, protocolStart: proto.startDate, calendar: calendar) else { continue }
                for time in schedule.preferredTimes {
                    guard let (hour, minute) = parseTime(time),
                          let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                          slots[date]?.contains(where: { $0.id == peptide.id }) != true
                    else { continue }
                    slots[date, default: []].append(peptide)
                }
            }
        }
        return slots
    }

    private static func isDoseDay(_ day: Date, schedule: ProtocolSchedule, protocolStart: Date, calendar: Calendar) -> Bool {
        if schedule.isInterval {
            return firstIntervalDay(schedule, protocolStart: protocolStart, onOrAfter: day, calendar: calendar)
                .map { calendar.isDate($0, inSameDayAs: day) } ?? false
        }
        let weekday = calendar.component(.weekday, from: day)
        return schedule.daysOfWeek.contains(weekday == 1 ? 7 : weekday - 1)
    }

    /// First dose day of an every-N-days schedule on or after `today`.
    /// A schedule with no stored anchor counts from the protocol's start,
    /// the same rule `ProtocolSchedule.isActive(on:protocolStart:)` gives
    /// Today and the dose calendar.
    nonisolated static func firstIntervalDay(
        _ schedule: ProtocolSchedule,
        protocolStart: Date,
        onOrAfter today: Date,
        calendar: Calendar
    ) -> Date? {
        guard let n = schedule.intervalDays, n >= 1 else { return nil }
        let anchor = calendar.startOfDay(for: schedule.intervalAnchor ?? protocolStart)
        let day = calendar.startOfDay(for: today)
        let diff = calendar.dateComponents([.day], from: anchor, to: day).day ?? 0
        let offset = diff <= 0 ? -diff : (n - diff % n) % n
        return calendar.date(byAdding: .day, value: offset, to: day)
    }

    /// Generates one-shot notification requests for the next several
    /// occurrences of an interval-cadence peptide. Each occurrence produces
    /// one request per preferred time, identified by absolute date so the
    /// set-diff in the main scheduler can clean them up cleanly on the next
    /// reschedule. Coalesces every interval-cadence peptide in `proto` so
    /// that two peptides scheduled for the same date+time fire as a single
    /// notification — the same approach the weekly path takes via
    /// `TimeslotKey`. Without this, an "every 3 days × 5 peptides × 3 doses"
    /// stack would burn 180 of the 64 available iOS slots.
    private func appendIntervalRequestsForProtocol(
        _ proto: PeptideProtocol,
        loggedSlots: Set<String>,
        invalidTimes: inout Set<String>,
        into requests: inout [PendingRequest]
    ) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        // (fireDate → peptides firing at that exact moment) for this protocol.
        var slots: [Date: [Peptide]] = [:]

        for peptide in proto.peptides {
            let schedule = proto.schedule(for: peptide.id)
            guard schedule.isInterval, let n = schedule.intervalDays, n >= 1,
                  let firstActive = Self.firstIntervalDay(
                      schedule,
                      protocolStart: proto.startDate,
                      onOrAfter: today,
                      calendar: calendar
                  ) else { continue }

            for occurrence in 0..<Self.intervalLookahead {
                guard let day = calendar.date(byAdding: .day, value: occurrence * n, to: firstActive),
                      CyclePhaseEngine.isOnCycle(day, protocol: proto, calendar: calendar) else { continue }
                for timeString in schedule.preferredTimes {
                    guard let (hour, minute) = Self.parseTime(timeString) else {
                        if invalidTimes.insert(timeString).inserted {
                            AppLog.notifications.error("Skipping invalid time \"\(timeString, privacy: .public)\" for protocol \(proto.id.uuidString, privacy: .public)")
                        }
                        continue
                    }
                    var components = calendar.dateComponents([.year, .month, .day], from: day)
                    components.hour = hour
                    components.minute = minute
                    guard let fireDate = calendar.date(from: components), fireDate > Date(),
                          !loggedSlots.contains(Self.doseSlotKey(protocolID: proto.id, date: fireDate, calendar: calendar))
                    else { continue }
                    slots[fireDate, default: []].append(peptide)
                }
            }
        }

        for (fireDate, peptides) in slots {
            // Same peptide may end up here twice if its preferredTimes contain
            // duplicates — dedup by id while preserving first-occurrence order.
            var seen = Set<UUID>()
            let unique = peptides.filter { seen.insert($0.id).inserted }
            let hour = calendar.component(.hour, from: fireDate)
            let minute = calendar.component(.minute, from: fireDate)
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            let content = makeContent(proto: proto, peptides: unique, hour: hour, minute: minute)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let isoDay = Self.isoDayFormatter.string(from: fireDate)
            let id = "\(proto.id)-int-\(isoDay)"
            let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
            requests.append(PendingRequest(
                request: request,
                protocolID: proto.id,
                nextFireDate: fireDate
            ))
        }
    }

    /// True when a repeating weekly trigger would fire on a day Today shows
    /// no dose: any protocol with a wash-out, or a single cycle that starts
    /// or ends inside the look-ahead window. Those slots become dated
    /// one-shots filtered by `CyclePhaseEngine.isOnCycle`.
    static func needsDatedWeeklyReminders(_ proto: PeptideProtocol, now: Date, calendar: Calendar) -> Bool {
        guard proto.washoutWeeks == 0 else { return true }
        let today = calendar.startOfDay(for: now)
        return (0..<cycleBoundedLookaheadDays).contains { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return false }
            return !CyclePhaseEngine.isOnCycle(day, protocol: proto, calendar: calendar)
        }
    }

    /// Weekly slots for a protocol whose cycle boundaries fall in the
    /// look-ahead window (see `needsDatedWeeklyReminders`). A repeating
    /// weekly trigger would keep firing through the off days, so these
    /// become dated one-shots on the on-cycle days inside the window.
    private func appendCycleBoundedWeeklyRequests(
        _ proto: PeptideProtocol,
        grouped: [TimeslotKey: [Peptide]],
        loggedSlots: Set<String>,
        invalidTimes: inout Set<String>,
        into requests: inout [PendingRequest]
    ) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        for offset in 0..<Self.cycleBoundedLookaheadDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  CyclePhaseEngine.isOnCycle(day, protocol: proto, calendar: calendar) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            let isoWeekday = weekday == 1 ? 7 : weekday - 1

            for (slot, peptides) in grouped where slot.day == isoWeekday {
                guard let (hour, minute) = Self.parseTime(slot.time) else {
                    if invalidTimes.insert(slot.time).inserted {
                        AppLog.notifications.error("Skipping invalid time \"\(slot.time, privacy: .public)\" for protocol \(proto.id.uuidString, privacy: .public)")
                    }
                    continue
                }
                var components = calendar.dateComponents([.year, .month, .day], from: day)
                components.hour = hour
                components.minute = minute
                guard let fireDate = calendar.date(from: components), fireDate > Date(),
                      !loggedSlots.contains(Self.doseSlotKey(protocolID: proto.id, date: fireDate, calendar: calendar))
                else { continue }

                let content = makeContent(proto: proto, peptides: peptides, hour: hour, minute: minute)
                let trigger = UNCalendarNotificationTrigger(
                    dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
                    repeats: false
                )
                let id = "\(proto.id)-cyc-\(Self.isoDayFormatter.string(from: fireDate))"
                requests.append(PendingRequest(
                    request: UNNotificationRequest(identifier: id, content: content, trigger: trigger),
                    protocolID: proto.id,
                    nextFireDate: fireDate
                ))
            }
        }
    }

    /// Hoisted out of the hot path — `ISO8601DateFormatter()` is heavy to
    /// allocate. Used only for stable identifier generation.
    /// Anchored to UTC so notification-request IDs stay stable across
    /// DST flips and travel — letting the device timezone leak into the
    /// ID string used to fall out of sync with the set-diff on
    /// `pendingRequests`, leaving stale notifications scheduled.
    nonisolated(unsafe) private static let isoDayFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withTimeZone]
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()
}
