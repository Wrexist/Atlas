import XCTest
@testable import Peptide

/// "Day X of 84" and the day-1 comparisons behind Today's program row.
@MainActor
final class ProgramDayEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private var plan: ProgramPlan {
        ProgramPlan(start: date(2027, 1, 1, hour: 0), lengthDays: 84, updatedAt: date(2026, 12, 1), calendar: calendar)
    }

    // MARK: - Status

    func test_status_beforeStart_countsDaysLeft() {
        XCTAssertEqual(ProgramDayEngine.status(of: plan, on: date(2026, 12, 29), calendar: calendar), .upcoming(daysUntil: 3))
    }

    func test_status_onStartDay_isDayOne() {
        XCTAssertEqual(ProgramDayEngine.status(of: plan, on: date(2027, 1, 1, hour: 23), calendar: calendar), .running(day: 1, length: 84))
    }

    func test_status_onLastDay_isDayEightyFour() {
        XCTAssertEqual(ProgramDayEngine.status(of: plan, on: date(2027, 3, 25), calendar: calendar), .running(day: 84, length: 84))
    }

    func test_status_afterLastDay_isFinished() {
        XCTAssertEqual(ProgramDayEngine.status(of: plan, on: date(2027, 3, 26), calendar: calendar), .finished(length: 84))
    }

    func test_status_acrossSpringForward_staysOneDayPerDate() {
        // Stockholm moves its clocks on 28 March 2027; the day count must not skip.
        let spring = ProgramPlan(start: date(2027, 3, 20, hour: 0), lengthDays: 84, updatedAt: date(2027, 3, 1), calendar: calendar)
        XCTAssertEqual(ProgramDayEngine.status(of: spring, on: date(2027, 3, 29, hour: 1), calendar: calendar), .running(day: 10, length: 84))
    }

    func test_lastDay_isStartPlusLengthMinusOne() {
        XCTAssertTrue(calendar.isDate(ProgramDayEngine.lastDay(of: plan, calendar: calendar), inSameDayAs: date(2027, 3, 25)))
    }

    // MARK: - Day one

    func test_beforeEveningWeighIn_morningOfTheDayBefore_isTrue() {
        XCTAssertTrue(ProgramDayEngine.isBeforeEveningWeighIn(plan, on: date(2026, 12, 31, hour: 9), calendar: calendar))
    }

    func test_beforeEveningWeighIn_eveningBeforeOrDayOne_isFalse() {
        XCTAssertFalse(ProgramDayEngine.isBeforeEveningWeighIn(plan, on: date(2026, 12, 31, hour: 17), calendar: calendar))
        XCTAssertFalse(ProgramDayEngine.isBeforeEveningWeighIn(plan, on: date(2027, 1, 1, hour: 9), calendar: calendar))
    }

    func test_dayOneWindow_includesEveBeforeAndDayAfter() {
        XCTAssertTrue(ProgramDayEngine.isDayOneWindow(plan, on: date(2026, 12, 31, hour: 21), calendar: calendar))
        XCTAssertTrue(ProgramDayEngine.isDayOneWindow(plan, on: date(2027, 1, 2), calendar: calendar))
        XCTAssertFalse(ProgramDayEngine.isDayOneWindow(plan, on: date(2026, 12, 30), calendar: calendar))
        XCTAssertFalse(ProgramDayEngine.isDayOneWindow(plan, on: date(2027, 1, 3), calendar: calendar))
    }

    func test_dayOne_weighInAndPhotoInWindow_areTicked() {
        let photo = "progress-\(Int(date(2026, 12, 31, hour: 20).timeIntervalSince1970))-ABCDEF.jpg"
        let checks = ProgramDayEngine.dayOne(
            plan,
            weights: [WeightEntry(date: date(2027, 1, 1, hour: 7), kg: 84)],
            photoFilenames: [photo],
            calendar: calendar
        )
        XCTAssertEqual(checks, ProgramDayEngine.DayOne(weighed: true, photographed: true, waist: false))
        XCTAssertFalse(checks.isComplete)
    }

    func test_dayOneWindow_morningOfTheDayBefore_isClosed() {
        XCTAssertFalse(ProgramDayEngine.isDayOneWindow(plan, on: date(2026, 12, 31, hour: 8), calendar: calendar))
        XCTAssertTrue(ProgramDayEngine.isDayOneWindow(plan, on: date(2026, 12, 31, hour: 17), calendar: calendar))
    }

    func test_dayOne_photoOnTheMorningBefore_isNotTicked() {
        let photo = "progress-\(Int(date(2026, 12, 31, hour: 8).timeIntervalSince1970))-ABCDEF.jpg"
        let checks = ProgramDayEngine.dayOne(plan, weights: [], photoFilenames: [photo], calendar: calendar)
        XCTAssertFalse(checks.photographed)
    }

    func test_dayOne_weighInAWeekEarlier_doesNotCount() {
        let checks = ProgramDayEngine.dayOne(
            plan,
            weights: [WeightEntry(date: date(2026, 12, 24), kg: 85)],
            photoFilenames: [],
            calendar: calendar
        )
        XCTAssertFalse(checks.weighed)
    }

    func test_baseline_morningOfTheDayBefore_doesNotCountButEveningDoes() {
        let morning = WeightEntry(date: date(2026, 12, 31, hour: 7), kg: 85)
        let evening = WeightEntry(date: date(2026, 12, 31, hour: 20), kg: 84.5)
        XCTAssertNil(ProgramDayEngine.baselineWeight([morning], plan: plan, calendar: calendar))
        XCTAssertEqual(ProgramDayEngine.baselineWeight([morning, evening], plan: plan, calendar: calendar), evening)
    }

    // MARK: - Weight since day 1

    func test_weightChange_comparesLatestToDayOne() throws {
        let history = [
            WeightEntry(date: date(2027, 1, 1, hour: 7), kg: 84.0),
            WeightEntry(date: date(2027, 1, 20, hour: 7), kg: 82.6),
        ]
        let change = try XCTUnwrap(ProgramDayEngine.weightChange(history, plan: plan, on: date(2027, 1, 20, hour: 12), calendar: calendar))
        XCTAssertEqual(change, -1.4, accuracy: 0.001)
    }

    func test_weightChange_redoOnMorning_replacesEveBefore() throws {
        let history = [
            WeightEntry(date: date(2026, 12, 31, hour: 21), kg: 85.0),
            WeightEntry(date: date(2027, 1, 1, hour: 7), kg: 84.0),
            WeightEntry(date: date(2027, 1, 10, hour: 7), kg: 83.5),
        ]
        let change = try XCTUnwrap(ProgramDayEngine.weightChange(history, plan: plan, on: date(2027, 1, 10, hour: 12), calendar: calendar))
        XCTAssertEqual(change, -0.5, accuracy: 0.001)
    }

    func test_weightChange_weighInOnDayTwo_keepsDayOneAsBaseline() throws {
        let history = [
            WeightEntry(date: date(2027, 1, 1, hour: 7), kg: 84.0),
            WeightEntry(date: date(2027, 1, 2, hour: 7), kg: 83.6),
        ]
        let change = try XCTUnwrap(ProgramDayEngine.weightChange(history, plan: plan, on: date(2027, 1, 2, hour: 12), calendar: calendar))
        XCTAssertEqual(change, -0.4, accuracy: 0.001)
    }

    func test_start_inAnotherTimeZone_staysTheSameCalendarDay() {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let morning = newYork.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 8))!
        XCTAssertEqual(ProgramDayEngine.status(of: plan, on: morning, calendar: newYork), .running(day: 1, length: 84))
    }

    func test_waist_movedStartDay_isAskedAgain() {
        var moved = plan
        moved.waistLoggedDay = moved.startDay
        XCTAssertTrue(moved.waistLogged)
        moved.startDay = "2027-01-04"
        XCTAssertFalse(moved.waistLogged)
    }

    func test_mergeProgram_newerPlanKeepsOlderWaistTickForSameDay() {
        var ticked = plan
        ticked.waistLoggedDay = plan.startDay
        var newer = plan
        newer.lengthDays = 56
        newer.updatedAt = date(2026, 12, 20)

        let merged = ProfileMergeEngine.mergeProgram(ticked, newer)

        XCTAssertEqual(merged?.lengthDays, 56)
        XCTAssertEqual(merged?.waistLogged, true)
    }

    func test_weightChange_onlyDayOneWeighIn_isNil() {
        let history = [WeightEntry(date: date(2027, 1, 1, hour: 7), kg: 84.0)]
        XCTAssertNil(ProgramDayEngine.weightChange(history, plan: plan, on: date(2027, 1, 1, hour: 12), calendar: calendar))
    }

    func test_weightChange_noDayOneWeighIn_isNil() {
        let history = [WeightEntry(date: date(2027, 1, 20), kg: 82.0)]
        XCTAssertNil(ProgramDayEngine.weightChange(history, plan: plan, on: date(2027, 1, 20, hour: 12), calendar: calendar))
    }

    // MARK: - Default start

    func test_defaultStart_inDecember_isNextNewYear() {
        XCTAssertTrue(calendar.isDate(ProgramDayEngine.defaultStart(now: date(2026, 12, 14), calendar: calendar), inSameDayAs: date(2027, 1, 1)))
    }

    func test_defaultStart_otherMonths_isToday() {
        XCTAssertTrue(calendar.isDate(ProgramDayEngine.defaultStart(now: date(2027, 5, 3), calendar: calendar), inSameDayAs: date(2027, 5, 3)))
    }

    // MARK: - Start photo and chart marker

    private func photo(_ date: Date) -> String {
        "progress-\(Int(date.timeIntervalSince1970))-ABCDEF.jpg"
    }

    func test_startPhoto_photoOnStartDay_isChosen() {
        let before = photo(date(2026, 11, 1))
        let dayOne = photo(date(2027, 1, 1, hour: 8))
        let later = photo(date(2027, 2, 1))

        XCTAssertEqual(ProgramDayEngine.startPhoto([before, dayOne, later], plan: plan, calendar: calendar), dayOne)
    }

    func test_startPhoto_eveningBeforeStart_counts() {
        let evening = photo(date(2026, 12, 31, hour: 20))

        XCTAssertEqual(ProgramDayEngine.startPhoto([evening], plan: plan, calendar: calendar), evening)
    }

    func test_startPhoto_noneAroundStart_isNil() {
        let names = [photo(date(2026, 11, 1)), photo(date(2027, 2, 1)), "legacy.jpg"]

        XCTAssertNil(ProgramDayEngine.startPhoto(names, plan: plan, calendar: calendar))
    }

    func test_comparePhoto_withStartPhoto_comparesAgainstIt() {
        let names = ["a", "start", "c", "d", "latest"]

        XCTAssertEqual(ProgramDayEngine.comparePhoto(for: "latest", in: names, startPhoto: "start"), "start")
    }

    func test_comparePhoto_withoutStartPhoto_picksFurtherEnd() {
        let names = ["a", "b", "c", "d"]

        XCTAssertEqual(ProgramDayEngine.comparePhoto(for: "d", in: names, startPhoto: nil), "a")
        XCTAssertEqual(ProgramDayEngine.comparePhoto(for: "a", in: names, startPhoto: nil), "d")
    }

    func test_comparePhoto_primaryIsStartPhoto_fallsBackToFurtherEnd() {
        let names = ["start", "b", "c"]

        XCTAssertEqual(ProgramDayEngine.comparePhoto(for: "start", in: names, startPhoto: "start"), "c")
    }

    func test_chartMarker_startInsideRange_marksStart() {
        let domain = date(2026, 12, 20, hour: 0)...date(2027, 1, 10, hour: 0)

        XCTAssertEqual(ProgramDayEngine.chartMarker(for: plan, in: domain, calendar: calendar), date(2027, 1, 1, hour: 0))
    }

    func test_chartMarker_startOutsideRange_isNil() {
        let before = date(2027, 1, 10, hour: 0)...date(2027, 2, 10, hour: 0)
        // The range ends at the midnight that begins day 1, so day 1 isn't charted.
        let endingAtStart = date(2026, 12, 1, hour: 0)...date(2027, 1, 1, hour: 0)

        XCTAssertNil(ProgramDayEngine.chartMarker(for: plan, in: before, calendar: calendar))
        XCTAssertNil(ProgramDayEngine.chartMarker(for: plan, in: endingAtStart, calendar: calendar))
    }

    func test_chartMarker_noPlan_isNil() {
        let domain = date(2026, 12, 20, hour: 0)...date(2027, 1, 10, hour: 0)

        XCTAssertNil(ProgramDayEngine.chartMarker(for: nil, in: domain, calendar: calendar))
    }

    // MARK: - Sync

    func test_storedProfile_roundTrip_keepsProgram() throws {
        var profile = UserProfile.fresh
        profile.program = plan

        XCTAssertEqual(try StoredProfile.make(from: profile).toUserProfile().program, plan)
    }

    func test_storedProfile_blobWithoutProgram_decodesNil() throws {
        let stored = try StoredProfile.make(from: .fresh)
        stored.extensionData = Data(#"{"supplements":[]}"#.utf8)

        XCTAssertNil(try stored.toUserProfile().program)
    }

    func test_reconcile_keepsNewerProgram() {
        var primary = UserProfile.fresh
        primary.program = plan
        var other = UserProfile.fresh
        var newer = plan
        newer.lengthDays = 56
        newer.updatedAt = date(2026, 12, 20)
        other.program = newer

        XCTAssertEqual(ProfileMergeEngine.reconcile(primary, with: other).program, newer)
    }
}
