import XCTest
@testable import Peptide

final class GroupClassEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Sunday 2026-12-20 00:00 UTC.
    private let sunday = Date(timeIntervalSince1970: 1_797_724_800)
    private func hours(_ h: Double, after date: Date) -> Date { date.addingTimeInterval(h * 3600) }

    /// BodyPump Heavy, Sundays 18:30 for an hour, from 2026-12-20.
    private func bodyPump(skipped: [Date] = [], startDay: Date? = nil) -> GroupClass {
        GroupClass(name: "BodyPump Heavy", kind: .barbell, weekday: .sunday, startMinute: 18 * 60 + 30,
                   durationMinutes: 60, startDay: startDay ?? sunday, skippedDays: skipped)
    }

    func test_weeklyClass_occursEverySundayFromItsStartDay() {
        let found = GroupClassEngine.occurrences(of: bodyPump(), from: sunday, through: hours(24 * 14, after: sunday), calendar: calendar)
        XCTAssertEqual(found.map(\.start), [hours(18.5, after: sunday), hours(18.5 + 24 * 7, after: sunday), hours(18.5 + 24 * 14, after: sunday)])
        XCTAssertEqual(found.first?.end, hours(19.5, after: sunday))
    }

    func test_classNeverCountsBeforeItsStartDay() {
        let later = hours(24 * 7, after: sunday)
        let found = GroupClassEngine.occurrences(of: bodyPump(startDay: later), from: sunday, through: later, calendar: calendar)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.start, hours(18.5 + 24 * 7, after: sunday))
    }

    func test_skippedDay_leftOutUnlessAsked() {
        let skipped = bodyPump(skipped: [sunday])
        let through = hours(24, after: sunday)
        XCTAssertTrue(GroupClassEngine.occurrences(of: skipped, from: sunday, through: through, calendar: calendar).isEmpty)
        let all = GroupClassEngine.occurrences(of: skipped, from: sunday, through: through, includeSkipped: true, calendar: calendar)
        XCTAssertEqual(all.map(\.isSkipped), [true])
    }

    func test_next_isTonightBeforeTheClassAndNextWeekAfter() {
        XCTAssertEqual(GroupClassEngine.next([bodyPump()], now: hours(14, after: sunday), calendar: calendar)?.start, hours(18.5, after: sunday))
        XCTAssertEqual(GroupClassEngine.next([bodyPump()], now: hours(20, after: sunday), calendar: calendar)?.start, hours(18.5 + 24 * 7, after: sunday))
    }

    func test_next_keepsASkippedClassSoTheSkipCanBeUndone() {
        let next = GroupClassEngine.next([bodyPump(skipped: [sunday])], now: hours(14, after: sunday), calendar: calendar)
        XCTAssertEqual(next?.isSkipped, true)
    }

    func test_fatigue_tonightsClassCountsInFullFromTheMorning() {
        let fatigue = GroupClassEngine.fatigue([bodyPump()], now: hours(9, after: sunday), calendar: calendar)
        XCTAssertEqual(fatigue[.quadRectus] ?? 0, 3, accuracy: 0.001)
        XCTAssertEqual(fatigue[.biceps] ?? 0, 2, accuracy: 0.001)
    }

    func test_fatigue_fadesOverEachMusclesRecoveryWindow() {
        // 24 h after the class ended: a third of the legs' 72 h is gone,
        // and 24 of the arms' 42 h.
        let fatigue = GroupClassEngine.fatigue([bodyPump()], now: hours(19.5 + 24, after: sunday), calendar: calendar)
        XCTAssertEqual(fatigue[.quadRectus] ?? 0, 3 * (1 - 24.0 / 72), accuracy: 0.001)
        XCTAssertEqual(fatigue[.biceps] ?? 0, 2 * (1 - 24.0 / 42), accuracy: 0.001)
    }

    func test_fatigue_skippedClassTiresNothing() {
        XCTAssertTrue(GroupClassEngine.fatigue([bodyPump(skipped: [sunday])], now: hours(20, after: sunday), calendar: calendar).isEmpty)
    }

    func test_fatigue_gone_whenTheClassIsOutsideEveryWindow() {
        XCTAssertTrue(GroupClassEngine.fatigue([bodyPump()], now: hours(19.5 + 24 * 5, after: sunday), calendar: calendar).isEmpty)
    }

    func test_otherClass_tiresNothing() {
        let other = GroupClass(name: "Stretch", kind: .other, weekday: .sunday, startMinute: 600, startDay: sunday)
        XCTAssertTrue(GroupClassEngine.fatigue([other], now: hours(11, after: sunday), calendar: calendar).isEmpty)
    }

    func test_attendance_countsScheduledAndSkippedClasses() {
        let skipped = hours(24 * 7, after: sunday)
        let now = hours(24 * 21 + 15, after: sunday)
        let result = GroupClassEngine.attendance(of: bodyPump(skipped: [skipped]), now: now, calendar: calendar)
        XCTAssertEqual(result.scheduled, 3)
        XCTAssertEqual(result.went, 2)
    }

    func test_togglingSkip_marksTheDayAndUnmarksIt() {
        let once = GroupClassEngine.togglingSkip(bodyPump(), on: hours(18.5, after: sunday), calendar: calendar)
        XCTAssertEqual(once.skippedDays, [sunday])
        XCTAssertTrue(GroupClassEngine.togglingSkip(once, on: hours(18.5, after: sunday), calendar: calendar).skippedDays.isEmpty)
    }

    func test_fuel_isCarbsBeforeProteinAfterAndQuietOtherwise() throws {
        let occurrence = try XCTUnwrap(GroupClassEngine.next([bodyPump()], now: hours(14, after: sunday), calendar: calendar))
        XCTAssertEqual(GroupClassEngine.fuel(for: occurrence, now: hours(14, after: sunday)), .eatBefore)
        XCTAssertNil(GroupClassEngine.fuel(for: occurrence, now: hours(8, after: sunday)))
        XCTAssertEqual(GroupClassEngine.fuel(for: occurrence, now: hours(20, after: sunday)), .proteinAfter)
        XCTAssertNil(GroupClassEngine.fuel(for: occurrence, now: hours(24, after: sunday)))
    }

    func test_calendarDays_markEachClassDay() {
        let days = GroupClassEngine.days(of: [bodyPump()], from: sunday, through: hours(24 * 14, after: sunday), calendar: calendar)
        XCTAssertEqual(days, [sunday, hours(24 * 7, after: sunday), hours(24 * 14, after: sunday)])
    }

    func test_calendarDays_keepASkippedDay() {
        let days = GroupClassEngine.days(of: [bodyPump(skipped: [sunday])], from: sunday, through: sunday, calendar: calendar)
        XCTAssertEqual(days, [sunday])
    }

    func test_fingerprint_changesWhenAClassIsSkipped() {
        XCTAssertNotEqual(GroupClassEngine.fingerprint([bodyPump()]), GroupClassEngine.fingerprint([bodyPump(skipped: [sunday])]))
        XCTAssertEqual(GroupClassEngine.fingerprint([]), "-")
    }

    func test_oldProfilesWithoutClasses_decodeUnchanged() throws {
        let data = try JSONEncoder().encode(TrainingPreferences())
        XCTAssertNil(try JSONDecoder().decode(TrainingPreferences.self, from: data).groupClasses)
    }

    func test_groupClass_roundTripsThroughTheProfile() throws {
        var prefs = TrainingPreferences()
        prefs.groupClasses = [bodyPump()]
        let decoded = try JSONDecoder().decode(TrainingPreferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertEqual(decoded.groupClasses, prefs.groupClasses)
    }

    // MARK: - Learning and targets

    private func workout(_ activity: CardioActivity, startingAt start: Date, minutes: Double, kcal: Double? = nil) -> ImportedCardioWorkout {
        ImportedCardioWorkout(
            id: UUID(), activity: activity, start: start, end: start.addingTimeInterval(minutes * 60),
            duration: minutes * 60, distanceMeters: nil, activeKilocalories: kcal, averageHeartRate: nil, sourceName: "Apple Watch"
        )
    }

    private var twoWeeksIn: Date { hours(24 * 15 + 12, after: sunday) } // Monday Jan 4 noon

    func test_learn_matchesWorkoutsNearTheClassAndTakesTheMedian() {
        let first = workout(.strength, startingAt: hours(18.6, after: sunday), minutes: 57, kcal: 500)
        let second = workout(.strength, startingAt: hours(18.4 + 24 * 7, after: sunday), minutes: 61, kcal: 460)
        let third = workout(.strength, startingAt: hours(18.5 + 24 * 14, after: sunday), minutes: 59, kcal: 480)
        let groupClass = bodyPump()
        let real = GroupClassEngine.learn([groupClass], workouts: [first, second, third], now: twoWeeksIn, calendar: calendar)
        XCTAssertEqual(real.learned[groupClass.id], GroupClassEngine.Learned(sessions: 3, minutes: 60, activeKcal: 480))
        XCTAssertEqual(real.matched, [first.id, second.id, third.id])
    }

    func test_learn_ignoresWalksFarAwayWorkoutsAndShortOnes() {
        let groupClass = bodyPump()
        let walk = workout(.walking, startingAt: hours(18.5, after: sunday), minutes: 60)
        let morning = workout(.strength, startingAt: hours(9, after: sunday), minutes: 60)
        let short = workout(.strength, startingAt: hours(18.5, after: sunday), minutes: 10)
        let result = GroupClassEngine.learn([groupClass], workouts: [walk, morning, short], now: twoWeeksIn, calendar: calendar)
        XCTAssertTrue(result.learned.isEmpty)
        XCTAssertTrue(result.matched.isEmpty)
    }

    func test_learn_oneSessionFindsTheClassButNotAUsualLength() {
        let groupClass = bodyPump()
        let result = GroupClassEngine.learn([groupClass], workouts: [workout(.hiit, startingAt: hours(18.5, after: sunday), minutes: 55, kcal: 500)], now: twoWeeksIn, calendar: calendar)
        XCTAssertEqual(result.learned[groupClass.id], GroupClassEngine.Learned(sessions: 1, minutes: nil, activeKcal: nil))
    }

    func test_learn_aSpinningClassRecordedAsARideIsMatched() {
        let groupClass = GroupClass(name: "Spin", kind: .cycling, weekday: .sunday, startMinute: 18 * 60 + 30, startDay: sunday)
        let ride = workout(.cycling, startingAt: hours(18.5, after: sunday), minutes: 45)
        XCTAssertEqual(GroupClassEngine.learn([groupClass], workouts: [ride], now: twoWeeksIn, calendar: calendar).matched, [ride.id])
    }

    func test_learn_aRideNearABarbellClassStaysLegWork() {
        let groupClass = bodyPump()
        let ride = workout(.cycling, startingAt: hours(18, after: sunday), minutes: 45)
        XCTAssertTrue(GroupClassEngine.learn([groupClass], workouts: [ride], now: twoWeeksIn, calendar: calendar).matched.isEmpty)
    }

    func test_learn_takesTheNearestWorkout() {
        let groupClass = bodyPump()
        let early = workout(.strength, startingAt: hours(17.5, after: sunday), minutes: 40)
        let onTime = workout(.strength, startingAt: hours(18.5, after: sunday), minutes: 60)
        XCTAssertEqual(GroupClassEngine.learn([groupClass], workouts: [early, onTime], now: twoWeeksIn, calendar: calendar).matched, [onTime.id])
    }

    func test_boost_forAnHourOfBarbellClassAt80Kg() {
        // (5 - 1) MET x 80 kg x 1 h = 320 kcal, 60 % of it = 192 -> 190.
        let boost = GroupClassEngine.targetBoost([bodyPump()], learned: [:], on: hours(10, after: sunday), weightKg: 80, calendar: calendar)
        XCTAssertEqual(boost, GroupClassEngine.Boost(kcal: 190, carbsG: 35))
    }

    func test_boost_prefersWhatHealthMeasured() {
        let groupClass = bodyPump()
        let learned = [groupClass.id: GroupClassEngine.Learned(sessions: 3, minutes: 60, activeKcal: 500)]
        let boost = GroupClassEngine.targetBoost([groupClass], learned: learned, on: sunday, weightKg: 80, calendar: calendar)
        XCTAssertEqual(boost?.kcal, 300)
    }

    func test_boost_noneOnOtherDaysOrSkippedClasses() {
        let monday = hours(24, after: sunday)
        XCTAssertNil(GroupClassEngine.targetBoost([bodyPump()], learned: [:], on: monday, weightKg: 80, calendar: calendar))
        XCTAssertNil(GroupClassEngine.targetBoost([bodyPump(skipped: [sunday])], learned: [:], on: sunday, weightKg: 80, calendar: calendar))
    }

    func test_boost_isCapped() {
        let groupClass = bodyPump()
        let learned = [groupClass.id: GroupClassEngine.Learned(sessions: 3, minutes: nil, activeKcal: 1500)]
        XCTAssertEqual(GroupClassEngine.targetBoost([groupClass], learned: learned, on: sunday, weightKg: 80, calendar: calendar)?.kcal, GroupClassEngine.maxBoostKcal)
    }
}
