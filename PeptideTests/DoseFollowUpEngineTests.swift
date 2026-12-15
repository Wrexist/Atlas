import XCTest
@testable import Peptide

@MainActor
final class DoseFollowUpEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private func dec15(_ hour: Int, _ minute: Int = 0, day: Int = 15) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    private func defaults(_ name: String) throws -> UserDefaults {
        let suite = "DoseFollowUpEngineTests.\(name)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    // MARK: - Snooze

    func test_followUpIDOfDoseReminder_snoozedAtDelivery_matchesThePlannedSecondRing() {
        let protocolID = UUID()
        let info: [AnyHashable: Any] = ["protocolId": protocolID.uuidString, "hour": 8, "minute": 0]

        let id = NotificationService.followUpID(ofDoseReminder: info, deliveredAt: dec15(8), calendar: calendar)

        XCTAssertEqual(id, NotificationService.followUpID(protocolID: protocolID, doseTime: dec15(8), calendar: calendar))
    }

    func test_followUpIDOfDoseReminder_notADoseReminder_isNil() {
        let info: [AnyHashable: Any] = ["habitId": UUID().uuidString]
        XCTAssertNil(NotificationService.followUpID(ofDoseReminder: info, deliveredAt: dec15(8), calendar: calendar))
    }

    // MARK: - Fire dates

    func test_doseNotLogged_ringsThirtyMinutesAfter() {
        let fires = DoseFollowUpEngine.fireDates(doseTimes: [dec15(8)], now: dec15(7)) { _ in false }
        XCTAssertEqual(fires, [dec15(8, 30)])
    }

    func test_doseLogged_getsNoFollowUp() {
        let dose = dec15(8)
        let fires = DoseFollowUpEngine.fireDates(doseTimes: [dose], now: dec15(7)) { $0 == dose }
        XCTAssertTrue(fires.isEmpty)
    }

    func test_doseTimePassedButFollowUpAhead_stillRings() {
        let fires = DoseFollowUpEngine.fireDates(doseTimes: [dec15(8)], now: dec15(8, 10)) { _ in false }
        XCTAssertEqual(fires, [dec15(8, 30)])
    }

    func test_followUpTimePassed_isDropped() {
        let fires = DoseFollowUpEngine.fireDates(doseTimes: [dec15(8)], now: dec15(8, 31)) { _ in false }
        XCTAssertTrue(fires.isEmpty)
    }

    func test_manyDoses_plansOnlyTheNextTwoSoonestFirst() {
        let times = [dec15(20), dec15(8, day: 16), dec15(8), dec15(14)]
        let fires = DoseFollowUpEngine.fireDates(doseTimes: times, now: dec15(7)) { _ in false }
        XCTAssertEqual(fires, [dec15(8, 30), dec15(14, 30)])
    }

    func test_duplicateDoseTimes_ringOnce() {
        let fires = DoseFollowUpEngine.fireDates(doseTimes: [dec15(8), dec15(8)], now: dec15(7)) { _ in false }
        XCTAssertEqual(fires, [dec15(8, 30)])
    }

    // MARK: - Setting

    func test_settingUnset_isOff() throws {
        XCTAssertFalse(DoseFollowUpEngine.isEnabled(for: UUID(), defaults: try defaults("unset")))
    }

    func test_settingOnForOneProtocol_leavesOthersOff() throws {
        let store = try defaults("perProtocol")
        let on = UUID()
        DoseFollowUpEngine.setEnabled(true, for: on, defaults: store)
        XCTAssertTrue(DoseFollowUpEngine.isEnabled(for: on, defaults: store))
        XCTAssertFalse(DoseFollowUpEngine.isEnabled(for: UUID(), defaults: store))
        DoseFollowUpEngine.setEnabled(false, for: on, defaults: store)
        XCTAssertFalse(DoseFollowUpEngine.isEnabled(for: on, defaults: store))
    }

    // MARK: - Dose slots

    func test_doseSlots_dailyProtocol_coversTheComingWeek() {
        let proto = makeProtocol(days: [1, 2, 3, 4, 5, 6, 7], start: dec15(0, day: 1))
        let slots = NotificationService.doseSlots(for: proto, now: dec15(7), calendar: calendar)
        XCTAssertEqual(slots.count, 8)
        XCTAssertEqual(slots.keys.min(), dec15(8))
        XCTAssertEqual(slots.keys.max(), dec15(8, day: 22))
    }

    func test_doseSlots_weeklyDoseSixDaysAway_isInView() {
        // 17 Dec 2026 is a Thursday; only Wednesdays dose, next 23 Dec.
        let proto = makeProtocol(days: [3], start: dec15(0, day: 1))
        let slots = NotificationService.doseSlots(for: proto, now: dec15(7, day: 17), calendar: calendar)
        XCTAssertEqual(Array(slots.keys), [dec15(8, day: 23)])
    }

    private func makeProtocol(days: [Int], start: Date) -> PeptideProtocol {
        PeptideProtocol(
            id: UUID(),
            name: "Morning",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: days, timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 8,
            startDate: start,
            status: .active,
            notes: ""
        )
    }
}
