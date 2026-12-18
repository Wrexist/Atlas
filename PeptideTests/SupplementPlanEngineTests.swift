import XCTest
@testable import Peptide

final class SupplementPlanEngineTests: XCTestCase {

    private let times = SupplementPlanEngine.Times(breakfast: 8 * 60, lunch: 12 * 60 + 30, dinner: 19 * 60, workout: 17 * 60)

    private func supplement(_ catalogID: String, moment: SupplementMoment? = nil, order: Int = 0) -> Supplement {
        Supplement(
            name: SupplementCatalog.entry(id: catalogID)?.name.en ?? catalogID,
            minuteOfDay: moment.map(times.minute(of:)),
            createdAt: Date(timeIntervalSince1970: TimeInterval(order)),
            catalogID: catalogID,
            moment: moment
        )
    }

    // MARK: - Tonight's bedtime

    func test_bedtimeTonight_eveningClosePickWins() {
        let now = Date(timeIntervalSince1970: 1_765_800_000)
        let close = EveningClose(closedOn: now, routineID: nil, isRestDay: true, boxBatchID: nil, bedtimeMinute: 22 * 60 + 15)
        XCTAssertEqual(SupplementPlanEngine.bedtime(work: nil, tonight: now, calendar: .current, closed: close), 22 * 60 + 15)
    }

    func test_bedtimeTonight_withoutCloseOrSchedule_isUnknown() {
        XCTAssertNil(SupplementPlanEngine.bedtime(work: nil, tonight: Date(timeIntervalSince1970: 1_765_800_000), calendar: .current))
    }

    // MARK: - Times

    func test_minute_fastedIsHalfAnHourBeforeBreakfast() {
        XCTAssertEqual(times.minute(of: .fasted), 7 * 60 + 30)
    }

    func test_minute_preWorkoutIs45MinutesBeforeTheWorkout() {
        XCTAssertEqual(times.minute(of: .preWorkout), 16 * 60 + 15)
    }

    func test_minute_bedtimeIsCappedAtHalfPastTen() {
        let late = SupplementPlanEngine.Times(breakfast: 9 * 60, lunch: 13 * 60, dinner: 21 * 60, workout: 18 * 60)
        XCTAssertEqual(late.minute(of: .bedtime), 22 * 60 + 30)
    }

    // MARK: - Suggestion

    func test_suggestion_vitaminD_goesWithLunch() {
        let vitaminD = supplement("vitaminD")
        XCTAssertEqual(SupplementPlanEngine.suggestion(for: [vitaminD], times: times)[vitaminD.id], .lunch)
    }

    func test_suggestion_magnesium_goesWithDinner() {
        let magnesium = supplement("magnesium")
        XCTAssertEqual(SupplementPlanEngine.suggestion(for: [magnesium], times: times)[magnesium.id], .dinner)
    }

    func test_suggestion_ironAndCalcium_endUpAtLeastTwoHoursApart() {
        let iron = supplement("iron", order: 0)
        let calcium = supplement("calcium", order: 1)
        let plan = SupplementPlanEngine.suggestion(for: [calcium, iron], times: times)
        let ironMinute = plan[iron.id].map(times.minute(of:)) ?? 0
        let calciumMinute = plan[calcium.id].map(times.minute(of:)) ?? 0
        XCTAssertGreaterThanOrEqual(abs(ironMinute - calciumMinute), 120)
    }

    func test_suggestion_vitaminC_joinsIronForAbsorption() {
        let iron = supplement("iron", order: 0)
        let vitaminC = supplement("vitaminC", order: 1)
        let plan = SupplementPlanEngine.suggestion(for: [vitaminC, iron], times: times)
        XCTAssertEqual(plan[iron.id], .fasted)
        XCTAssertEqual(plan[vitaminC.id], .fasted)
    }

    func test_suggestion_zincAndIron_areSeparated() {
        let iron = supplement("iron", order: 0)
        let zinc = supplement("zinc", order: 1)
        let plan = SupplementPlanEngine.suggestion(for: [iron, zinc], times: times)
        let gap = abs((plan[iron.id].map(times.minute(of:)) ?? 0) - (plan[zinc.id].map(times.minute(of:)) ?? 0))
        XCTAssertGreaterThanOrEqual(gap, 120)
    }

    func test_suggestion_unknownSupplement_keepsItsMoment() {
        let custom = Supplement(name: "Grandma's tonic", moment: .dinner)
        XCTAssertEqual(SupplementPlanEngine.suggestion(for: [custom], times: times)[custom.id], .dinner)
    }

    func test_applying_setsMomentAndTimeAndKeepsReminder() {
        var creatine = supplement("creatine")
        creatine.reminderEnabled = true
        let applied = SupplementPlanEngine.applying([creatine.id: .lunch], to: [creatine], times: times)
        XCTAssertEqual(applied.first?.moment, .lunch)
        XCTAssertEqual(applied.first?.minuteOfDay, 12 * 60 + 30)
        XCTAssertEqual(applied.first?.reminderEnabled, true)
    }

    func test_differs_isFalseOnceTheSuggestionIsApplied() {
        let list = [supplement("vitaminD"), supplement("magnesium", order: 1), supplement("creatine", order: 2)]
        let plan = SupplementPlanEngine.suggestion(for: list, times: times)
        let applied = SupplementPlanEngine.applying(plan, to: list, times: times)
        XCTAssertFalse(SupplementPlanEngine.differs(SupplementPlanEngine.suggestion(for: applied, times: times), from: applied))
    }

    // MARK: - Clashes and matches

    func test_clashes_ironAndCalciumAtBreakfast_isOneClash() {
        let clashes = SupplementPlanEngine.clashes(
            [supplement("iron", moment: .breakfast), supplement("calcium", moment: .breakfast)], times: times
        )
        XCTAssertEqual(clashes.count, 1)
        XCTAssertEqual(clashes.first?.hours, 2)
    }

    func test_clashes_countAcrossMidnight() {
        let nightShift = SupplementPlanEngine.Times(breakfast: 30, lunch: 12 * 60, dinner: 23 * 60 + 30, workout: 17 * 60)
        let clashes = SupplementPlanEngine.clashes(
            [supplement("iron", moment: .fasted), supplement("calcium", moment: .dinner)], times: nightShift
        )
        XCTAssertEqual(clashes.count, 1)
    }

    func test_clashes_ironFastedAndCalciumWithDinner_isNone() {
        let clashes = SupplementPlanEngine.clashes(
            [supplement("iron", moment: .fasted), supplement("calcium", moment: .dinner)], times: times
        )
        XCTAssertTrue(clashes.isEmpty)
    }

    func test_clashes_untimedSupplements_neverClash() {
        XCTAssertTrue(SupplementPlanEngine.clashes([supplement("iron"), supplement("calcium")], times: times).isEmpty)
    }

    func test_matches_vitaminDAndOmega3InTheSameMoment_isAMatch() {
        let matches = SupplementPlanEngine.matches(
            [supplement("vitaminD", moment: .lunch), supplement("omega3", moment: .lunch)]
        )
        XCTAssertEqual(matches.count, 1)
    }

    func test_slots_areInClockOrderAndSkipEmptyMoments() {
        let slots = SupplementPlanEngine.slots(
            [supplement("magnesium", moment: .dinner), supplement("iron", moment: .fasted)], times: times
        )
        XCTAssertEqual(slots.map(\.moment), [.fasted, .dinner])
    }

    func test_resolvingTimes_followsAMovedLunch() {
        let vitaminD = supplement("vitaminD", moment: .lunch)
        let later = SupplementPlanEngine.Times(breakfast: 8 * 60, lunch: 13 * 60 + 15, dinner: 19 * 60, workout: 17 * 60)
        XCTAssertEqual(SupplementPlanEngine.resolvingTimes([vitaminD], times: later).first?.minuteOfDay, 13 * 60 + 15)
    }

    // MARK: - Bedtime

    func test_bedtimeMoment_userBedtimeKnown_isHalfAnHourBefore() {
        let late = SupplementPlanEngine.Times(breakfast: 8 * 60, lunch: 12 * 60, dinner: 19 * 60, workout: 17 * 60, bedtime: 23 * 60 + 30)
        XCTAssertEqual(late.minute(of: .bedtime), 23 * 60)
    }

    func test_bedtimeMoment_bedtimeAfterMidnight_wrapsToTheClock() {
        let late = SupplementPlanEngine.Times(breakfast: 8 * 60, lunch: 12 * 60, dinner: 19 * 60, workout: 17 * 60, bedtime: 24 * 60 + 15)
        XCTAssertEqual(late.minute(of: .bedtime), 23 * 60 + 45)
    }

    func test_bedtimeMoment_bedtimeUnknown_followsDinner() {
        XCTAssertEqual(times.minute(of: .bedtime), 22 * 60)
    }

    func test_bedtime_scheduleOff_isUnknown() {
        var schedule = WorkSchedule.starter()
        schedule.bedtimeMinutes = 23 * 60
        XCTAssertNil(SupplementPlanEngine.bedtime(work: schedule, beforeWorkday: true))
        schedule.isEnabled = true
        XCTAssertEqual(SupplementPlanEngine.bedtime(work: schedule, beforeWorkday: true), 23 * 60)
    }

    // MARK: - Caffeine cut-off

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2025-12-15 00:00 UTC.
    private let day = Date(timeIntervalSince1970: 1_765_756_800)

    private func caffeine(at minute: Int) -> Supplement {
        Supplement(name: "Caffeine", dose: "200 mg", minuteOfDay: minute, catalogID: "caffeine")
    }

    func test_caffeineCutoff_preWorkoutAfterCutoff_givesCutoff() {
        // Bed at 23:00: a usual cup after 14:30 still leaves enough at bedtime.
        let cutoff = SupplementPlanEngine.caffeineCutoff(for: caffeine(at: 17 * 60 + 15), bedtime: 23 * 60, on: day, calendar: utc)
        XCTAssertEqual(cutoff, day.addingTimeInterval((14 * 60 + 30) * 60))
    }

    func test_caffeineCutoff_morningDose_isInTime() {
        XCTAssertNil(SupplementPlanEngine.caffeineCutoff(for: caffeine(at: 9 * 60), bedtime: 23 * 60, on: day, calendar: utc))
    }

    func test_caffeineCutoff_bedtimeAfterMidnight_movesCutoffLater() {
        let cutoff = SupplementPlanEngine.caffeineCutoff(for: caffeine(at: 17 * 60), bedtime: 24 * 60 + 30, on: day, calendar: utc)
        XCTAssertEqual(cutoff, day.addingTimeInterval(16 * 3600))
    }

    func test_caffeineCutoff_withoutCaffeine_staysQuiet() {
        let creatine = Supplement(name: "Creatine", dose: "5 g", minuteOfDay: 17 * 60 + 15, catalogID: "creatine")
        XCTAssertNil(SupplementPlanEngine.caffeineCutoff(for: creatine, bedtime: 23 * 60, on: day, calendar: utc))
    }

    func test_markingLateCaffeine_takenRow_isLeftAlone() {
        let rows = [
            SupplementEngine.Row(supplement: caffeine(at: 17 * 60 + 15), isTaken: true),
            SupplementEngine.Row(supplement: caffeine(at: 18 * 60), isTaken: false),
        ]
        let marked = SupplementPlanEngine.markingLateCaffeine(rows, work: nil, closed: nil, on: day, calendar: utc)
        XCTAssertNil(marked[0].caffeineCutoff)
        XCTAssertEqual(marked[1].caffeineCutoff, day.addingTimeInterval((14 * 60 + 30) * 60))
    }
}
