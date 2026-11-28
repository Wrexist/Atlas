import AppIntents

/// "How's my streak?" — reads the habit, dose-logging and meal-logging
/// streaks back to the user. Separate counts because they answer
/// different questions, but a single intent because users ask the
/// question once and want them all.
struct ShowStreakIntent: AppIntent {
    static let title: LocalizedStringResource = "Show streaks"

    static let description = IntentDescription(
        "Reads back your current habit, dose-logging and meal-logging streaks.",
        categoryName: "Progress"
    )

    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let snapshot: Snapshot = await MainActor.run {
            let store = IntentDataStore.resolve()
            // Weekly habits count weeks, so the spoken day count leaves them out.
            let habitStreak = store.activeHabits
                .filter { !$0.schedule.countsStreakInWeeks }
                .map {
                    HabitsService.summary(
                        for: $0,
                        entries: store.profile.habitEntries,
                        frozenDayKeys: store.profile.streakFreezeDays
                    ).currentStreak
                }
                .max() ?? 0
            return Snapshot(
                habitStreak: habitStreak,
                habitBest: store.bestHabitStreak,
                tracksDoses: !store.protocols.isEmpty,
                doseStreak: store.currentStreak,
                doseBest: store.bestStreak,
                mealStreak: store.mealLoggingStreak,
                mealBest: store.bestMealLoggingStreak
            )
        }

        return .result(dialog: IntentDialog(Self.readout(snapshot)))
    }

    /// Composes the habit, dose and meal lines independently so a user
    /// who has never logged a meal hears a sensible response instead of
    /// "0 day meal streak", and one who has never set up a protocol, which
    /// is optional, hears nothing about doses.
    static func readout(_ s: Snapshot) -> LocalizedStringResource {
        let lines = [habitLine(s), doseLine(s), mealLine(s)].compactMap { $0 }
        switch lines.count {
        case 0:
            return LocalizedStringResource(
                "No active streaks yet.",
                comment: "Siri readout when there is no habit, dose or meal streak to report."
            )
        case 1:
            return lines[0]
        default:
            let spoken = lines.map { String(localized: $0) }.joined(separator: " ")
            return LocalizedStringResource(
                "\(spoken)",
                comment: "Concatenated habit, dose and meal streak readout for Siri."
            )
        }
    }

    private static func habitLine(_ s: Snapshot) -> LocalizedStringResource? {
        if s.habitStreak > 0 {
            return LocalizedStringResource(
                "\(s.habitStreak) day habit streak.",
                comment: "Siri readout when a habit streak is active."
            )
        }
        guard s.habitBest > 0 else { return nil }
        return LocalizedStringResource(
            "Habit streak paused, best was \(s.habitBest) days.",
            comment: "Siri readout when every habit streak has lapsed but a best exists."
        )
    }

    private static func doseLine(_ s: Snapshot) -> LocalizedStringResource? {
        guard s.tracksDoses else { return nil }
        if s.doseStreak > 0 {
            return LocalizedStringResource(
                "\(s.doseStreak) day dose streak.",
                comment: "Siri readout when the dose streak is active."
            )
        }
        if s.doseBest > 0 {
            return LocalizedStringResource(
                "Dose streak paused, best was \(s.doseBest) days.",
                comment: "Siri readout when the dose streak has lapsed but a best exists."
            )
        }
        return LocalizedStringResource(
            "No active dose streak.",
            comment: "Siri readout when the dose streak has lapsed."
        )
    }

    private static func mealLine(_ s: Snapshot) -> LocalizedStringResource? {
        if s.mealStreak > 0 {
            return LocalizedStringResource(
                "\(s.mealStreak) day meal streak.",
                comment: "Siri readout when the meal streak is active."
            )
        }
        guard s.mealBest > 0 else { return nil }
        return LocalizedStringResource(
            "Meal streak paused, best was \(s.mealBest) days.",
            comment: "Siri readout when the meal streak has lapsed but a best exists."
        )
    }

    struct Snapshot {
        /// The longest running day-counted habit streak.
        let habitStreak: Int
        let habitBest: Int
        /// False for a user with no protocols, current or past.
        let tracksDoses: Bool
        let doseStreak: Int
        let doseBest: Int
        let mealStreak: Int
        let mealBest: Int
    }
}
