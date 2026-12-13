import Foundation
import Observation

/// The rolling log behind `IgnoredReminderEngine`, on this device only
/// like the reminders it watches, and the one suggestion Today shows.
/// Follows the "Learn from you" switch in Work & sleep.
@MainActor @Observable
final class IgnoredReminderStore {
    static let shared = IgnoredReminderStore()

    private static let storageKey = "atlas.ignoredReminders.v1"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var log: IgnoredReminderEngine.Log

    private(set) var suggestion: IgnoredReminderEngine.Suggestion?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        log = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(IgnoredReminderEngine.Log.self, from: $0) }
            ?? IgnoredReminderEngine.Log()
    }

    /// The plan `DailyReminderScheduler` just handed to iOS; empty when it
    /// planned nothing. `isAuthorised` false means nothing could ring.
    func replanned(
        _ planned: [DailyReminderEngine.Planned],
        settings: DailyReminderSettings,
        dataStore: DataStore,
        isAuthorised: Bool,
        now: Date = Date()
    ) {
        let calendar = Calendar.current
        let plan = planned.map { reminder -> IgnoredReminderEngine.Planned in
            let slot = settings.slot(reminder.kind)
            return IgnoredReminderEngine.Planned(
                kind: reminder.kind,
                date: reminder.fireDate,
                step: reminder.trigger.repeats ? (reminder.trigger.key == "everyday" ? 1 : 7) : 0,
                planned: slot.hour * 60 + slot.minute
            )
        }
        let work = dataStore.workSchedule
        log = isAuthorised && work.isEnabled && work.learns
            ? IgnoredReminderEngine.replanned(log, plan: plan, now: now, calendar: calendar)
            : IgnoredReminderEngine.replannedUnheard(log, plan: plan, now: now, calendar: calendar)
        persist()
        refresh(settings: settings, dataStore: dataStore, now: now)
    }

    /// A notification the user opened or answered.
    func opened(requestID: String, deliveredAt: Date) {
        log = IgnoredReminderEngine.opened(log, requestID: requestID, deliveredAt: deliveredAt, now: Date(), calendar: .current)
        persist()
    }

    // MARK: - Answers

    func move(_ suggestion: IgnoredReminderEngine.Suggestion, to minute: Int, dataStore: DataStore) {
        let settings = DailyReminderSettings.load(training: dataStore.profile.trainingPreferences)
        apply(IgnoredReminderEngine.moving(settings, kind: suggestion.kind, to: minute), dataStore: dataStore)
    }

    func turnOff(_ suggestion: IgnoredReminderEngine.Suggestion, dataStore: DataStore) {
        let settings = DailyReminderSettings.load(training: dataStore.profile.trainingPreferences)
        apply(IgnoredReminderEngine.turningOff(settings, kind: suggestion.kind), dataStore: dataStore)
    }

    /// Keeps the reminder as it is and asks again in a month at the
    /// earliest.
    func keep(_ suggestion: IgnoredReminderEngine.Suggestion) {
        log = IgnoredReminderEngine.kept(log, kind: suggestion.kind, now: Date(), calendar: .current)
        persist()
        self.suggestion = nil
    }

    func deleteAll() {
        log = IgnoredReminderEngine.Log()
        suggestion = nil
        defaults.removeObject(forKey: Self.storageKey)
    }

    // MARK: - Private

    private func apply(_ settings: DailyReminderSettings, dataStore: DataStore) {
        suggestion = nil
        settings.save()
        Task {
            await DailyReminderScheduler.reconcile(dataStore: dataStore)
            // Habits near a meal or weigh-in reminder ring with it.
            await dataStore.rescheduleHabitReminders()
        }
    }

    private func refresh(settings: DailyReminderSettings, dataStore: DataStore, now: Date) {
        let work = dataStore.workSchedule
        guard work.isEnabled, work.learns else {
            suggestion = nil
            return
        }
        suggestion = IgnoredReminderEngine.suggestion(
            settings: settings,
            log: log,
            logs: logs(dataStore: dataStore, now: now),
            pausedDayKeys: dataStore.pausedDayKeys,
            now: now,
            calendar: .current
        )
    }

    /// When each kind's thing was logged within the window.
    private func logs(dataStore: DataStore, now: Date) -> [DailyReminderKind: [Date]] {
        let since = now.addingTimeInterval(-Double(IgnoredReminderEngine.windowDays + 1) * 86_400)
        let meals = dataStore.profile.mealHistory.filter { $0.date >= since }
        var logs: [DailyReminderKind: [Date]] = [
            .weighIn: dataStore.profile.weightHistory.map(\.date).filter { $0 >= since },
            .workout: dataStore.finishedWorkoutHistory().map(\.startedAt).filter { $0 >= since },
        ]
        for kind in DailyReminderKind.allCases {
            guard let category = kind.mealCategory else { continue }
            logs[kind] = meals.filter { $0.category == category }.map(\.date)
        }
        return logs
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(log) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
