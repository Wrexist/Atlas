import AppIntents

/// "Mark supplements taken" in Shortcuts: what the Control Center
/// control does, with a spoken reply. Runs without opening Atlas, so an
/// NFC tag on the pill shelf or the Action button can log the moment.
struct MarkSupplementsTakenIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark supplements taken"

    static let description = IntentDescription(
        "Checks off the supplements due now in your day plan. Earlier ones left open and ones already taken stay as they are.",
        categoryName: "Supplements"
    )

    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        switch await RoutineQuickLog.markSupplementsTaken(in: IntentDataStore.resolve(), at: Date()) {
        case .taken(let names):
            let list = names.formatted(.list(type: .and))
            return .result(dialog: IntentDialog(LocalizedStringResource(
                "Checked off \(list).",
                comment: "Siri reply after marking supplements taken. The value lists the supplements."
            )))
        case .alreadyTaken:
            return .result(dialog: IntentDialog(LocalizedStringResource(
                "Your supplements for now are already checked off.",
                comment: "Shown when the Supplements taken control found the current moment's supplements already taken"
            )))
        case .nothingDue:
            return .result(dialog: IntentDialog(LocalizedStringResource(
                "No supplements are due right now.",
                comment: "Shown when the Supplements taken control found nothing due"
            )))
        }
    }
}

/// "Mark habit done" in Shortcuts: one tap on the habit, as its
/// reminder's Done gives.
struct MarkHabitDoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark habit done"

    static let description = IntentDescription(
        "Marks a habit done for today, or adds one to a counted habit. A habit already done stays done.",
        categoryName: "Habits"
    )

    static let openAppWhenRun: Bool = false

    @Parameter(title: "Habit")
    var habit: HabitEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result: RoutineQuickLog.HabitResult
        if let id = UUID(uuidString: habit.id) {
            result = await RoutineQuickLog.markHabitDone(id, in: IntentDataStore.resolve(), at: Date())
        } else {
            result = .missing
        }
        return .result(dialog: IntentDialog(NotificationDelegate.habitDoneMessage(result)))
    }
}
