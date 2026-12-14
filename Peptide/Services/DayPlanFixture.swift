#if DEBUG
import Foundation

/// Screenshot runs only. Today's plan only shows on a training day with
/// no routine to start and a training history to plan from, which a
/// simulator's leftover routines, history and weekday rarely give. This
/// makes today that day, with chest rested and under its weekly sets.
/// `--why-fixture` leaves only a lighter day's workout on the Now card,
/// for its "Why?". Both pin the card's clock to noon.
/// `--illness-fixture` does the same after a night of higher resting
/// heart rate and wrist temperature, and `--illness-rest-fixture` after
/// two such nights, for the rest or walk row. `--dive-fixture` leaves
/// only the rest or walk row a dive today gives.
/// `--welcome-back-fixture` adds the welcome line to any "Why?", as
/// after 18 days off. `--missed-days-fixture` puts the Now card's
/// welcome-back line on top, as after the three days before today
/// went unlogged.
/// `--close-day-fixture` leaves only "Close the day" at 21:00, and its
/// sheet asks whether everything was logged.
/// `--day-done-fixture` leaves nothing today, so the done row names
/// tomorrow's routine.
/// `--calisthenics-day-fixture` leaves only a calisthenics-only user's
/// plan row, for its step line and "Why?".
/// `--builder-note-fixture` gives the first exercise a builder shows a
/// saved machine setting.
enum DayPlanFixture {
    static var isRequested: Bool {
        isScreenshotRun(with: "--day-plan-fixture")
    }

    static var isWhyRequested: Bool {
        isScreenshotRun(with: "--why-fixture")
    }

    static var isIllnessRequested: Bool {
        isScreenshotRun(with: "--illness-fixture")
    }

    static var isIllnessRestRequested: Bool {
        isScreenshotRun(with: "--illness-rest-fixture")
    }

    static var isDiveRequested: Bool {
        isScreenshotRun(with: "--dive-fixture")
    }

    /// The welcome line's days off in a `--welcome-back-fixture` run.
    static var welcomeBackDays: Int? {
        isScreenshotRun(with: "--welcome-back-fixture") ? 18 : nil
    }

    /// Three missed days before `now` in a `--missed-days-fixture` run.
    static func missedDays(before now: Date) -> [Date]? {
        guard isScreenshotRun(with: "--missed-days-fixture") else { return nil }
        let today = Calendar.current.startOfDay(for: now)
        return (1...3).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }
    }

    static var isCloseDayRequested: Bool {
        isScreenshotRun(with: "--close-day-fixture")
    }

    static var isDayDoneRequested: Bool {
        isScreenshotRun(with: "--day-done-fixture")
    }

    static var isCalisthenicsRequested: Bool {
        isScreenshotRun(with: "--calisthenics-day-fixture")
    }

    static var isBuilderNoteRequested: Bool {
        isScreenshotRun(with: "--builder-note-fixture")
    }

    static let machineNote = "Seat 4, backrest 2"

    static let tomorrow: TrainingWhyEngine.Tomorrow = .routine("Legs")

    /// The Now card's minute in a `--day-plan-fixture`, `--why-fixture`
    /// or either illness or the dive fixture run. The training row leaves at 22:00,
    /// so a run in the evening, in any time zone, would otherwise find no
    /// row to tap. A `--close-day-fixture` run sits at 21:00, when the
    /// close row is due.
    static var pinnedMinute: Int? {
        if isCloseDayRequested { return NowActionEngine.closeDayMinute }
        let noon = isRequested || isWhyRequested || isIllnessRequested || isIllnessRestRequested
            || isDiveRequested || isCalisthenicsRequested
        return noon ? 12 * 60 : nil
    }

    static func applied(to input: NowActionEngine.Input) -> NowActionEngine.Input {
        var input = input
        input.isTrainingDay = true
        input.trainedToday = false
        input.nextRoutine = nil
        input.lighterDay = nil
        input.dayPlan = .lift(.chest, setsLeft: 6)
        return input
    }

    /// Nothing to do today: checked in, weighed in, no meals counted, a
    /// rest day.
    static var dayDone: NowActionEngine.Input {
        var input = NowActionEngine.Input()
        input.checkedIn = true
        input.weighedIn = true
        input.countedMeals = []
        input.waterDone = true
        return input
    }

    /// Only the day still to close, at 21:00.
    static var closeDay: NowActionEngine.Input {
        var input = dayDone
        input.needsClose = true
        return input
    }

    /// Only a lighter day's workout, after a short night.
    static var lighterDay: NowActionEngine.Input {
        var input = dayDone
        input.isTrainingDay = true
        input.lighterDay = .shortSleep
        return input
    }

    /// Only a lighter day's workout, after resting heart rate and wrist
    /// temperature rose together overnight.
    static var illnessDay: NowActionEngine.Input {
        var input = lighterDay
        input.lighterDay = .illness([.restingHeartRate, .wristTemperature])
        return input
    }

    /// Only the rest or walk row, after the same rise two nights in a row.
    static var illnessRestDay: NowActionEngine.Input {
        var input = lighterDay
        input.lighterDay = .illnessRest([.restingHeartRate, .wristTemperature])
        return input
    }

    /// Only a calisthenics-only user's plan row, opening on the tuck
    /// front lever.
    static var calisthenicsDay: NowActionEngine.Input {
        var input = dayDone
        input.isTrainingDay = true
        input.dayPlan = .calisthenics(DayPlanEngine.Skill(
            ladder: .frontLever,
            stepName: "Tuck Front Lever",
            prescription: SkillLadderEngine.Prescription(sets: 3, perSet: 15, metric: .seconds)
        ))
        return input
    }

    /// Only the rest or walk row, after a dive today.
    static var diveDay: NowActionEngine.Input {
        var input = dayDone
        input.isTrainingDay = true
        input.dayPlan = .afterDive
        return input
    }

    private static func isScreenshotRun(with argument: String) -> Bool {
        ProcessInfo.processInfo.arguments.contains(argument)
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }
}
#endif
