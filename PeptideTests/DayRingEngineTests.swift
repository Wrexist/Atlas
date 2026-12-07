import XCTest
@testable import Peptide

final class DayRingEngineTests: XCTestCase {

    private typealias Shift = WorkSchedule.Shift
    private typealias Engine = DayRingEngine

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private func minutes(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

    private func shift(_ start: Int, _ end: Int, breakAt: Int? = nil) -> Shift {
        Shift(start: minutes(start), end: minutes(end), breakStart: breakAt.map { minutes($0) }, breakMinutes: 30)
    }

    private func day(
        _ today: Shift?,
        yesterday: Shift? = nil,
        commute: Int = 0,
        bedtime: Int = 23 * 60,
        sleep: Int = 8 * 60,
        morning: Int = 60
    ) -> Engine.Day {
        Engine.day(today: today, yesterday: yesterday, commute: commute, bedtime: bedtime, sleep: sleep, morning: morning)
    }

    func test_dayOff_sleepsFromUsualBedtimeForAFullNight() {
        let off = day(nil)

        XCTAssertEqual(off.arcs, [Engine.Arc(kind: .sleep, start: minutes(23), length: 480)])
        XCTAssertEqual(off.wake, minutes(7))
        XCTAssertEqual(off.sleepMinutes, 480)
    }

    func test_dayShift_splitsAroundBreakAndAddsBothTrips() {
        let work = day(shift(8, 17, breakAt: 12), commute: 30)

        XCTAssertEqual(work.arc(.commuteIn), Engine.Arc(kind: .commuteIn, start: minutes(7, 30), length: 30))
        XCTAssertEqual(work.arc(.work), Engine.Arc(kind: .work, start: minutes(8), length: 240))
        XCTAssertEqual(work.arc(.pause), Engine.Arc(kind: .pause, start: minutes(12), length: 30))
        XCTAssertEqual(work.arc(.workAfterBreak), Engine.Arc(kind: .workAfterBreak, start: minutes(12, 30), length: 270))
        XCTAssertEqual(work.arc(.commuteOut), Engine.Arc(kind: .commuteOut, start: minutes(17), length: 30))
    }

    func test_dayShift_noCommute_hasNoTripArcs() {
        let work = day(shift(8, 17))

        XCTAssertNil(work.arc(.commuteIn))
        XCTAssertNil(work.arc(.commuteOut))
        XCTAssertNil(work.arc(.pause))
        XCTAssertEqual(work.arc(.work)?.length, 540)
    }

    func test_earlyShift_movesBedtimeEarlierAndWakesForTheAlarm() {
        // 06:00 start, 30 min trip, 60 min morning: alarm 04:30, so a full
        // eight hours means bed by 20:30.
        let early = day(shift(6, 14), commute: 30)

        XCTAssertEqual(early.bedtime, minutes(20, 30))
        XCTAssertEqual(early.wake, minutes(4, 30))
        XCTAssertEqual(early.sleepMinutes, 480)
    }

    func test_lateShift_keepsUsualBedtime() {
        let late = day(shift(14, 22))

        XCTAssertEqual(late.bedtime, minutes(23))
        XCTAssertEqual(late.wake, minutes(7))
    }

    func test_afterNightShift_sleepsFromComingHome() {
        let night = shift(22, 6)
        let after = day(nil, yesterday: night, commute: 30)

        XCTAssertEqual(after.arc(.nightShift), Engine.Arc(kind: .nightShift, start: 0, length: minutes(6)))
        XCTAssertEqual(after.arc(.nightCommute), Engine.Arc(kind: .nightCommute, start: minutes(6), length: 30))
        XCTAssertEqual(after.bedtime, minutes(6, 30))
        XCTAssertEqual(after.wake, minutes(14, 30))
    }

    func test_nightShift_isDrawnToMidnightWithoutTheTripHome() {
        let night = day(shift(22, 6), commute: 30)

        XCTAssertEqual(night.arc(.work), Engine.Arc(kind: .work, start: minutes(22), length: 120))
        XCTAssertNil(night.arc(.commuteOut))
        XCTAssertEqual(night.arc(.commuteIn)?.start, minutes(21, 30))
    }

    func test_bedtimeAfterMidnight_wrapsOntoTheClock() {
        let off = day(nil, bedtime: 24 * 60 + 30)

        XCTAssertEqual(off.bedtime, 30)
        XCTAssertEqual(off.arc(.sleep)?.start, 30)
        XCTAssertEqual(off.wake, minutes(8, 30))
    }

    func test_schedule_userBedtimeBeatsLearnedOne() {
        var schedule = WorkSchedule.starter()
        schedule.isEnabled = true
        schedule.learned = WorkSchedule.Learned(
            sleepMinutes: nil, morningMinutes: nil, workdayTimes: [:],
            workBedtime: minutes(22), offBedtime: minutes(23, 30), nights: 10, learnedAt: Date()
        )
        XCTAssertEqual(schedule.bedtime(beforeWorkday: false), minutes(23, 30))

        schedule.bedtimeMinutes = minutes(22, 30)
        XCTAssertEqual(schedule.bedtime(beforeWorkday: false), minutes(22, 30))
    }

    func test_schedule_dayUsesSingleDayChanges() throws {
        var schedule = WorkSchedule.starter()
        schedule.isEnabled = true
        // 2026-12-07 is a Monday.
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7)))
        schedule.daysOff.insert(DayKey.dashed(monday, calendar: calendar))

        let ring = Engine.day(on: monday, schedule: schedule, calendar: calendar)

        XCTAssertNil(ring.shift)
        XCTAssertEqual(ring.arcs.map(\.kind), [.sleep])
    }

    func test_oldSchedule_decodesWithoutBedtime() throws {
        let data = try JSONEncoder().encode(WorkSchedule.starter())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["bedtimeMinutes"] = nil
        let decoded = try JSONDecoder().decode(WorkSchedule.self, from: JSONSerialization.data(withJSONObject: json))

        XCTAssertNil(decoded.bedtimeMinutes)
    }
}
