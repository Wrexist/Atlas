import AppIntents
import Foundation

// Atlas's App Intents surface. Each intent owns its own
// presentation logic; the entity types (`PeptideEntity`,
// `FoodEntity`) and the data-access helper (`IntentDataStore`)
// live in sibling files so multiple intents can share them.
//
// Naming convention:
//   • `Show...Intent` = read-only, returns a Siri dialog (+ value
//     for the Shortcuts pipeline when useful)
//   • `Log...Intent`  = side-effecting, hops to MainActor through
//     `IntentDataStore` and force-flushes the save before
//     returning so the change is durable.

// MARK: - Next Dose

struct NextDoseIntent: AppIntent {
    static let title: LocalizedStringResource = "Show next dose"
    static let description = IntentDescription(
        "Tells you the next scheduled peptide dose for today.",
        categoryName: "Doses"
    )
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let snapshot: NextDoseReadout = await MainActor.run {
            let store = IntentDataStore.resolveWithTodaysDoses()
            // No entries at all is an off-day of a weekly or interval
            // schedule, not a day of completed doses.
            guard let next = store.nextDose else { return store.todayEntries.isEmpty ? .noneScheduled : .allDone }
            return .upcoming(name: next.peptide.name, dose: next.dose, date: next.date)
        }

        switch snapshot {
        case .noneScheduled:
            return .result(dialog: IntentDialog(
                LocalizedStringResource(
                    "No doses are scheduled today.",
                    comment: "Siri response on a protocol's off-day."
                )
            ))
        case .allDone:
            return .result(dialog: IntentDialog(
                LocalizedStringResource(
                    "You've logged everything for today. Nice work.",
                    comment: "Siri response when no doses remain today."
                )
            ))
        case .upcoming(let name, let dose, let date):
            let time = date.formatted(date: .omitted, time: .shortened)
            let interval = date.timeIntervalSinceNow
            if interval <= -60 {
                if dose.isEmpty {
                    return .result(dialog: IntentDialog(
                        LocalizedStringResource(
                            "\(name) was due at \(time) and isn't logged yet.",
                            comment: "Siri readout when the next dose is overdue and has no set amount."
                        )
                    ))
                }
                return .result(dialog: IntentDialog(
                    LocalizedStringResource(
                        "\(name) \(dose) was due at \(time) and isn't logged yet.",
                        comment: "Siri readout when the next dose is overdue."
                    )
                ))
            }
            let relative = interval < 60
                ? String(localized: "now")
                : Self.relativeFormatter.localizedString(for: date, relativeTo: Date())
            if dose.isEmpty {
                return .result(dialog: IntentDialog(
                    LocalizedStringResource(
                        "Next up: \(name) at \(time), \(relative).",
                        comment: "Siri readout of the next scheduled dose when it has no set amount."
                    )
                ))
            }
            return .result(dialog: IntentDialog(
                LocalizedStringResource(
                    "Next up: \(name), \(dose), at \(time), \(relative).",
                    comment: "Siri readout of the next scheduled dose."
                )
            ))
        }
    }

    nonisolated(unsafe) private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        formatter.formattingContext = .middleOfSentence
        return formatter
    }()

    private enum NextDoseReadout {
        case noneScheduled
        case allDone
        case upcoming(name: String, dose: String, date: Date)
    }
}

// MARK: - Adherence

struct ComplianceIntent: AppIntent {
    static let title: LocalizedStringResource = "Show adherence"
    static let description = IntentDescription(
        "Reads back your 7-day protocol adherence.",
        categoryName: "Doses"
    )
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> {
        let percent: Int? = await MainActor.run {
            let store = IntentDataStore.resolve()
            return EntryAnalytics.weeklyComplianceFraction(in: store.entries, protocols: store.protocols)
                .map { Int(($0 * 100).rounded()) }
        }

        guard let percent else {
            return .result(value: 0, dialog: IntentDialog(
                LocalizedStringResource(
                    "No recent data. Start logging doses in Winday.",
                    comment: "Siri response when no doses were scheduled in the last 7 days."
                )
            ))
        }
        guard percent >= 50 else {
            return .result(value: percent, dialog: IntentDialog(
                LocalizedStringResource(
                    "Your 7-day adherence is \(percent) percent.",
                    comment: "Siri readout — weekly adherence percentage, below half."
                )
            ))
        }
        return .result(value: percent, dialog: IntentDialog(
            LocalizedStringResource(
                "Your 7-day adherence is \(percent) percent. Keep it up.",
                comment: "Siri readout — weekly adherence percentage."
            )
        ))
    }
}

// MARK: - Log Dose

/// "Log my [peptide] dose" — primary voice / Action Button surface.
///
/// Marks today's first incomplete dose of the chosen peptide as
/// complete, mirroring the in-app tap on a `DoseRowView` checkmark.
/// Earliest-incomplete picking lets a user with morning + evening
/// doses say "log my BPC-157" twice and hit both without
/// disambiguation.
struct LogDoseIntent: AppIntent {
    static let title: LocalizedStringResource = "Log peptide dose"
    static let description = IntentDescription(
        "Marks the next scheduled dose of a peptide as completed.",
        categoryName: "Doses"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Peptide",
        description: "Which peptide to log a dose for.",
        requestValueDialog: IntentDialog("Which peptide?")
    )
    var peptide: PeptideEntity

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let chosenID = peptide.id
        let chosenName = peptide.displayName

        let resolution: ToggleResolution = await MainActor.run {
            Self.logEarliestDose(of: chosenID, in: IntentDataStore.resolveWithTodaysDoses())
        }

        switch resolution {
        case .nothingToLog:
            return .result(dialog: IntentDialog(
                LocalizedStringResource(
                    "No more \(chosenName) doses scheduled for today.",
                    comment: "Siri response when no doses remain."
                )
            ))
        case .logged(let date, let dose):
            let time = date.formatted(date: .omitted, time: .shortened)
            if dose.isEmpty {
                return .result(dialog: IntentDialog(
                    LocalizedStringResource(
                        "Logged \(chosenName) at \(time).",
                        comment: "Siri confirmation after marking a dose with no set amount complete."
                    )
                ))
            }
            return .result(dialog: IntentDialog(
                LocalizedStringResource(
                    "Logged \(chosenName) \(dose) at \(time).",
                    comment: "Siri confirmation after marking a dose complete."
                )
            ))
        }
    }

    /// Completes today's earliest incomplete dose of the peptide, stamped
    /// with when it was taken like every other logging path, and flushes
    /// the save, so the write survives the app being killed right after a
    /// cold-launched intent returns.
    @MainActor
    static func logEarliestDose(of peptideID: String, in store: DataStore, at takenAt: Date = Date()) -> ToggleResolution {
        let candidate = store.todayEntries
            .sorted { $0.date < $1.date }
            .first { !$0.completed && $0.peptide.id.uuidString == peptideID }
        guard let entry = candidate else { return .nothingToLog }
        store.markEntryComplete(entry.id, at: takenAt)
        store.flushPendingSave()
        return .logged(at: takenAt, dose: entry.dose)
    }

    enum ToggleResolution: Equatable {
        case logged(at: Date, dose: String)
        case nothingToLog
    }
}

// MARK: - Today Macros

struct TodayMacrosIntent: AppIntent {
    static let title: LocalizedStringResource = "Show today's nutrition"
    static let description = IntentDescription(
        "Reads back today's calories, protein, carbs, and fat against your targets.",
        categoryName: "Nutrition"
    )
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> {
        let snapshot: MacrosReadout = await MainActor.run {
            let store = IntentDataStore.resolve()
            let consumed = store.consumption()
            let targets = store.profile.nutritionTargets
            return MacrosReadout(
                calories: consumed.caloriesKcal,
                calorieTarget: targets?.calories ?? 0,
                protein: consumed.proteinG,
                carbs: consumed.carbsG,
                fat: consumed.fatG
            )
        }

        return .result(value: snapshot.calories, dialog: IntentDialog(Self.readout(snapshot)))
    }

    /// Judged with `CalorieBudget`, like the widgets and Today, so a day
    /// within 5% of the target is on target here too rather than a few
    /// calories over or left.
    static func readout(_ s: MacrosReadout) -> LocalizedStringResource {
        switch CalorieBudget.of(total: s.calories, target: s.calorieTarget) {
        case .over(let over):
            LocalizedStringResource(
                "\(s.calories) of \(s.calorieTarget) calories. \(over) over your target. \(s.protein) grams protein, \(s.carbs) grams carbs, \(s.fat) grams fat.",
                comment: "Siri readout — calorie totals past the target plus macro line."
            )
        case .left(let remaining):
            LocalizedStringResource(
                "\(s.calories) of \(s.calorieTarget) calories. \(remaining) remaining. \(s.protein) grams protein, \(s.carbs) grams carbs, \(s.fat) grams fat.",
                comment: "Siri readout — calorie totals against target plus macro line."
            )
        case .reached:
            LocalizedStringResource(
                "\(s.calories) of \(s.calorieTarget) calories. On target. \(s.protein) grams protein, \(s.carbs) grams carbs, \(s.fat) grams fat.",
                comment: "Siri readout — calorie totals within 5% of the target plus macro line."
            )
        case nil:
            LocalizedStringResource(
                "\(s.calories) calories so far. \(s.protein) grams protein, \(s.carbs) grams carbs, \(s.fat) grams fat.",
                comment: "Siri readout when no calorie target is set."
            )
        }
    }

    struct MacrosReadout {
        let calories: Int
        let calorieTarget: Int
        let protein: Int
        let carbs: Int
        let fat: Int
    }
}

// MARK: - App Shortcuts Provider

/// Registers every intent with the system. Apple permits a single
/// `AppShortcutsProvider` per app target; collapsing the
/// dose-shortcuts + nutrition-shortcuts surfaces here keeps that
/// constraint satisfied while letting both sets share the same
/// pleasant invocation phrases.
///
/// iOS caps an app at 10 App Shortcuts and this list is at that cap.
/// `StartFastIntent` and `EndFastIntent` stay out of it: they're still
/// in the Shortcuts app, Spotlight and the Action button, just without
/// a built-in Siri phrase, and so does `ComplianceIntent`, which gave
/// its place to "Log my usual". Adding another entry means dropping one.
struct PeptideShortcuts: AppShortcutsProvider {

    static let shortcutTileColor: ShortcutTileColor = .lightBlue

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogWaterIntent(),
            phrases: [
                "Log water in \(.applicationName)",
                "Add water in \(.applicationName)",
                "Log a glass of water in \(.applicationName)",
            ],
            shortTitle: "Log Water",
            systemImageName: "drop.fill"
        )
        AppShortcut(
            intent: StartWorkoutIntent(),
            phrases: [
                "Start a workout in \(.applicationName)",
                "Start my workout in \(.applicationName)",
                "Start training in \(.applicationName)",
            ],
            shortTitle: "Start Workout",
            systemImageName: "figure.strengthtraining.traditional"
        )
        AppShortcut(
            intent: LogWeightIntent(),
            phrases: [
                "Log my weight in \(.applicationName)",
                "Log weight in \(.applicationName)",
                "Add a weigh-in in \(.applicationName)",
            ],
            shortTitle: "Log Weight",
            systemImageName: "scalemass.fill"
        )
        AppShortcut(
            intent: TodayMacrosIntent(),
            phrases: [
                "Show my calories in \(.applicationName)",
                "How many calories in \(.applicationName)",
                "Today's nutrition in \(.applicationName)",
            ],
            shortTitle: "Today's Nutrition",
            systemImageName: "fork.knife"
        )
        AppShortcut(
            intent: LogMealIntent(),
            phrases: [
                "Log a meal in \(.applicationName)",
                "Log my food in \(.applicationName)",
            ],
            shortTitle: "Log Meal",
            systemImageName: "fork.knife.circle.fill"
        )
        AppShortcut(
            intent: LogUsualMealIntent(),
            phrases: [
                "Log my usual in \(.applicationName)",
                "Log my usual meal in \(.applicationName)",
            ],
            shortTitle: "Log My Usual",
            systemImageName: "arrow.clockwise.circle.fill"
        )
        AppShortcut(
            intent: LogRecipeIntent(),
            phrases: [
                "Log a recipe in \(.applicationName)",
                "Log my recipe in \(.applicationName)",
            ],
            shortTitle: "Log Recipe",
            systemImageName: "list.bullet.rectangle.fill"
        )
        AppShortcut(
            intent: ShowStreakIntent(),
            phrases: [
                "Show my \(.applicationName) streak",
                "What's my streak in \(.applicationName)",
            ],
            shortTitle: "Streaks",
            systemImageName: "flame.fill"
        )
        // Dose shortcuts are secondary, so they come last.
        AppShortcut(
            intent: LogDoseIntent(),
            phrases: [
                "Log a dose in \(.applicationName)",
                "Log my dose in \(.applicationName)",
                "Mark my peptide complete in \(.applicationName)",
            ],
            shortTitle: "Log Dose",
            systemImageName: "syringe.fill"
        )
        AppShortcut(
            intent: NextDoseIntent(),
            phrases: [
                "What's my next \(.applicationName) dose",
                "Next dose in \(.applicationName)",
                "When is my next peptide in \(.applicationName)",
            ],
            shortTitle: "Next Dose",
            systemImageName: "clock.badge.fill"
        )
    }
}
