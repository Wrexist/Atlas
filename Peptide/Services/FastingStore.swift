import Foundation
import UserNotifications

/// The user's fasting history, held in memory so the Meals card and the
/// fasting sheet read one array and re-render together. Writes go
/// straight through to `SwiftDataRepository`; at most one fast is open
/// at a time.
@MainActor @Observable
final class FastingStore {
    static let shared = FastingStore()

    /// Newest start first.
    private(set) var sessions: [FastSession] = []

    /// A meal with calories logged while a fast ran. Today and Meals offer
    /// to end the fast at the meal's time; the fast is never ended without
    /// the user's tap.
    struct MealOffer: Equatable {
        let fastID: UUID
        let fastStartedAt: Date
        let mealAt: Date
    }

    private var mealOffer: MealOffer?
    /// Bumped per offer, so a second meal re-shows a toast still on screen.
    private(set) var mealOfferID = 0

    private var repository: SwiftDataRepository { .shared }

    private init() {}

    var active: FastSession? { sessions.first { $0.isActive } }

    var ended: [FastSession] { sessions.filter { !$0.isActive } }

    /// The offer to end the open fast at a meal, while that fast still runs.
    var activeMealOffer: MealOffer? {
        guard let mealOffer, active?.id == mealOffer.fastID else { return nil }
        return mealOffer
    }

    /// Offers to end the open fast when one of `meals` was eaten during it.
    /// Several meals keep the earliest, when the fast really ended.
    func noteMealsLogged(_ meals: [MealEntry], now: Date = Date()) {
        guard let fast = active,
              let eatenAt = FastingEngine.firstMealBreaking(fast, meals: meals, now: now)
        else { return }
        let earlier = activeMealOffer.map { min($0.mealAt, eatenAt) } ?? eatenAt
        mealOffer = MealOffer(fastID: fast.id, fastStartedAt: fast.startedAt, mealAt: earlier)
        mealOfferID &+= 1
    }

    /// Ends the open fast at the offered meal's time.
    func acceptMealOffer() {
        guard let offer = activeMealOffer else { return }
        mealOffer = nil
        end(at: offer.mealAt)
    }

    func dismissMealOffer() {
        mealOffer = nil
    }

    /// The plan and length the user last fasted with — what "Start"
    /// offers by default.
    var lastPlan: (plan: FastingProtocol, hours: Double) {
        guard let last = sessions.first else {
            return (.sixteen, FastingProtocol.sixteen.defaultFastingHours)
        }
        return (last.plan, last.targetHours)
    }

    /// Pulls history out of SwiftData and re-arms the end-of-fast
    /// reminder, Live Activity and widget, which a reinstall or another
    /// device may not have.
    func load() {
        sessions = repository.loadFasts()
        let superseded = FastingEngine.supersededOpenFasts(in: sessions)
        if !superseded.isEmpty {
            for fast in superseded { repository.upsertFast(fast) }
            sessions = repository.loadFasts()
        }
        syncReminder()
        syncGlanceables()
    }

    @discardableResult
    func start(
        plan: FastingProtocol,
        targetHours: Double,
        remindsAtEnd: Bool,
        at now: Date = Date()
    ) -> FastSession {
        if let active { return active }
        let fast = FastSession(
            startedAt: now,
            targetHours: FastingEngine.clampedTargetHours(targetHours),
            plan: plan,
            remindsAtEnd: remindsAtEnd
        )
        save(fast)
        return fast
    }

    /// Ends the open fast at `date` — now, or the earlier time the user
    /// actually ate.
    func end(at date: Date = Date(), now: Date = Date()) {
        guard var fast = active else { return }
        fast.endedAt = FastingEngine.clamp(date, to: FastingEngine.endRange(of: fast, in: sessions, now: max(now, date)))
        save(fast)
    }

    /// Takes back an End: the newest fast runs again from its own start.
    /// A no-op while another fast is running or when a later one exists.
    /// Returns whether it reopened.
    @discardableResult
    func resume(id: UUID) -> Bool {
        guard active == nil, var fast = sessions.first, fast.id == id, fast.endedAt != nil else { return false }
        fast.endedAt = nil
        save(fast)
        return true
    }

    /// Corrects a finished fast's times — for one ended late, hours after
    /// the user ate. Clamped so history never overlaps or runs into the
    /// future.
    func updateEnded(id: UUID, startedAt: Date, endedAt: Date, now: Date = Date()) {
        guard var fast = sessions.first(where: { $0.id == id }), !fast.isActive else { return }
        // Bound the start by the new end, so both can move later together.
        var moved = fast
        moved.endedAt = min(endedAt, FastingEngine.endRange(of: fast, in: sessions, now: now).upperBound)
        fast.startedAt = FastingEngine.clamp(startedAt, to: FastingEngine.startRange(of: moved, in: sessions, now: now))
        fast.endedAt = FastingEngine.clamp(endedAt, to: FastingEngine.endRange(of: fast, in: sessions, now: now))
        save(fast)
    }

    /// Moves the open fast's start — for "I actually stopped eating at
    /// 19:30". Never into the future, and never before `earliestStart`.
    func updateStart(_ date: Date, now: Date = Date()) {
        guard var fast = active else { return }
        fast.startedAt = min(max(date, earliestStart(now: now)), now)
        save(fast)
    }

    /// The earliest the open fast may start: not before the previous fast
    /// ended, so history never overlaps, and not so far back that the Live
    /// Activity's count-up clock, which stops at `elapsedCeiling`, falls
    /// behind the app.
    func earliestStart(now: Date = Date()) -> Date {
        let previousEnd = ended.compactMap(\.endedAt).max() ?? .distantPast
        return max(previousEnd, now.addingTimeInterval(-FastingWindow.elapsedCeiling))
    }

    func setReminder(_ enabled: Bool) {
        guard var fast = active else { return }
        fast.remindsAtEnd = enabled
        save(fast)
    }

    func delete(id: UUID) {
        repository.deleteFast(id: id)
        sessions.removeAll { $0.id == id }
        syncReminder()
        syncGlanceables()
        syncDailyReminders()
    }

    /// Which delivered alerts still tell the truth: the open fast is past
    /// the moment each rang. Opening Atlas mid-fast must not clear the
    /// "Fast complete" the user keeps on the lock screen to end the fast
    /// from when they eat; an ended fast or a goal moved later does.
    nonisolated static func deliveredAlertsStillTrue(for fast: FastSession?, now: Date) -> (complete: Bool, overrun: Bool) {
        guard let fast, fast.isActive, fast.remindsAtEnd else { return (false, false) }
        return (
            complete: fast.targetEnd <= now,
            overrun: fast.targetEnd.addingTimeInterval(overrunNudgeDelay) <= now
        )
    }

    private static func withdraw(_ id: String, keepingDelivered: Bool) {
        if keepingDelivered {
            NotificationService.cancelPendingOneShot(id: id)
        } else {
            NotificationService.cancelOneShot(id: id)
        }
    }

    // MARK: - Internals

    static let reminderID = "atlas.fasting.end"
    static let overrunReminderID = "atlas.fasting.overrun"

    /// "Fast complete" carries End fast, which ends the fast from the lock
    /// screen at the tap, as the Live Activity's button does. "Still
    /// fasting?" has none: it asks for the time the user ate, not now.
    nonisolated static let reminderCategoryID = "FAST_END_REMINDER"
    nonisolated static let endFastAction = "END_FAST"
    nonisolated static let fastIDKey = "fastId"

    static var reminderCategory: UNNotificationCategory {
        let endFast = UNNotificationAction(
            identifier: endFastAction,
            title: String(localized: "End fast"),
            options: [.authenticationRequired],
            icon: UNNotificationActionIcon(systemImageName: "stop.fill")
        )
        return UNNotificationCategory(identifier: reminderCategoryID, actions: [endFast], intentIdentifiers: [])
    }

    /// How long past the goal a still-running fast gets its "did you eat?"
    /// nudge, so one left running by mistake can be ended at the real time.
    nonisolated static let overrunNudgeDelay: TimeInterval = 4 * 3600

    private func save(_ fast: FastSession) {
        repository.upsertFast(fast)
        sessions = repository.loadFasts()
        syncReminder()
        syncGlanceables()
        syncDailyReminders()
    }

    /// Meal-tied supplement reminders skip a running fast, so starting,
    /// ending or editing one re-plans them right away instead of at the
    /// next foreground.
    private func syncDailyReminders() {
        guard let dataStore = DataStore.current else { return }
        Task { await DailyReminderScheduler.reconcile(dataStore: dataStore) }
    }

    /// The lock screen, Dynamic Island and widgets follow the open fast
    /// through every start, end, cancel and edited start time. The Now
    /// widget and day plan are republished here too, not only by the
    /// scene's `NowWidgetRefreshModifier`: Siri and the Live Activity's
    /// End button save a fast with no scene on screen.
    private func syncGlanceables() {
        FastingLiveActivityService.shared.reconcile(active: active, sessions: sessions)
        FastingWidgetPublisher.shared.publish(active: active)
        DataStore.current?.refreshDayPlanSurfaces()
    }

    /// One reminder slot, rescheduled from scratch on every change so an
    /// edited start time or a cancelled fast never leaves a stale buzz.
    func syncReminder(now: Date = Date()) {
        let kept = Self.deliveredAlertsStillTrue(for: active, now: now)
        Self.withdraw(Self.reminderID, keepingDelivered: kept.complete)
        Self.withdraw(Self.overrunReminderID, keepingDelivered: kept.overrun)
        guard let fast = active, fast.remindsAtEnd else { return }
        let remaining = FastingEngine.remaining(fast, at: now)
        if remaining > 0 {
            NotificationService.scheduleOneShot(
                id: Self.reminderID,
                title: String(localized: "Fast complete"),
                body: String(localized: "You reached your \(Int(fast.targetHours))-hour fasting goal. End the fast in Winday when you eat."),
                after: remaining,
                // Meals holds the fasting card and its End button.
                deeplink: "peptidex://meals",
                categoryIdentifier: Self.reminderCategoryID,
                userInfo: [Self.fastIDKey: fast.id.uuidString]
            )
        }
        let untilOverrun = fast.targetEnd.addingTimeInterval(Self.overrunNudgeDelay).timeIntervalSince(now)
        guard untilOverrun > 0 else { return }
        NotificationService.scheduleOneShot(
            id: Self.overrunReminderID,
            title: String(localized: "Still fasting?"),
            body: String(localized: "If you've eaten, end the fast at the time you ate."),
            after: untilOverrun,
            deeplink: "peptidex://meals",
            urgency: .canWait
        )
    }
}
