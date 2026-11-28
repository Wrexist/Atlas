import XCTest
@testable import Peptide

/// Today's check-in and Biology's journal ask the same question, so the
/// check-in holds the one daily mood and the journal reads it.
///
/// `OutcomeEntry` normalises its date in `Calendar.current`, so these
/// tests use that calendar explicitly and noon dates, which land on the
/// same day in every time zone the suite runs in.
@MainActor
final class DailyMoodTests: XCTestCase {

    private let calendar = Calendar.current

    private func noon(daysFromToday offset: Int) -> Date {
        let base = calendar.date(from: DateComponents(year: 2025, month: 10, day: 9, hour: 12))!
        return calendar.date(byAdding: .day, value: offset, to: base)!
    }

    private func checkIn(_ offset: Int, mood: Int, energy: Int = 2, note: String? = nil) -> OutcomeEntry {
        OutcomeEntry(date: noon(daysFromToday: offset), energy: energy, sleepQuality: 4,
                     recovery: 5, mood: mood, focus: 1, note: note)
    }

    // MARK: - Setting the mood

    func test_settingMood_existingCheckIn_keepsItsOtherRatings() {
        var profile = UserProfile.fresh
        profile.outcomeHistory = [checkIn(0, mood: 2, energy: 5, note: "Long day")]

        let entry = LifestyleDataLogic.outcome(settingMood: 4, on: noon(daysFromToday: 0), in: profile, calendar: calendar)

        XCTAssertEqual(entry.id, profile.outcomeHistory[0].id)
        XCTAssertEqual(entry.mood, 4)
        XCTAssertEqual(entry.energy, 5)
        XCTAssertEqual(entry.note, "Long day")
    }

    func test_settingMood_firstOfDay_startsFromLatestEarlierCheckIn() {
        var profile = UserProfile.fresh
        profile.outcomeHistory = [checkIn(-5, mood: 1, energy: 1), checkIn(-2, mood: 3, energy: 4, note: "Old note")]

        let entry = LifestyleDataLogic.outcome(settingMood: 5, on: noon(daysFromToday: 0), in: profile, calendar: calendar)

        XCTAssertEqual(entry.mood, 5)
        XCTAssertEqual(entry.energy, 4)
        XCTAssertEqual(entry.sleepQuality, 4)
        XCTAssertNil(entry.note, "Yesterday's note must not carry over")
        XCTAssertTrue(calendar.isDate(entry.date, inSameDayAs: noon(daysFromToday: 0)))
    }

    func test_settingMood_noHistory_usesNeutralRatings() {
        let entry = LifestyleDataLogic.outcome(settingMood: 2, on: noon(daysFromToday: 0), in: .fresh, calendar: calendar)

        XCTAssertEqual(entry.mood, 2)
        XCTAssertEqual([entry.energy, entry.sleepQuality, entry.recovery, entry.focus],
                       Array(repeating: LifestyleDataLogic.neutralRating, count: 4))
    }

    // MARK: - Reading the journal

    func test_withCheckInMoods_checkInMood_replacesJournalMood() {
        let journal = [HealthJournalEntry(day: noon(daysFromToday: -1), mood: .awful, note: "Headache", calendar: calendar)]

        let merged = HealthJournalEntry.withCheckInMoods(
            journal, outcomes: [checkIn(-1, mood: 4)], addingCheckInDays: false, calendar: calendar
        )

        XCTAssertEqual(merged.map(\.mood), [.good])
        XCTAssertEqual(merged.first?.note, "Headache")
        XCTAssertEqual(merged.first?.id, journal[0].id, "Deleting from history must still find the stored entry")
    }

    func test_withCheckInMoods_dayWithoutCheckIn_keepsJournalMood() {
        let journal = [HealthJournalEntry(day: noon(daysFromToday: -1), mood: .low, calendar: calendar)]

        let merged = HealthJournalEntry.withCheckInMoods(
            journal, outcomes: [checkIn(-3, mood: 5)], addingCheckInDays: false, calendar: calendar
        )

        XCTAssertEqual(merged.map(\.mood), [.low])
    }

    func test_withCheckInMoods_addingCheckInDays_addsThemNewestFirst() {
        let journal = [HealthJournalEntry(day: noon(daysFromToday: -2), mood: .okay, note: "Rest day", calendar: calendar)]

        let merged = HealthJournalEntry.withCheckInMoods(
            journal, outcomes: [checkIn(-1, mood: 5), checkIn(-2, mood: 2)], addingCheckInDays: true, calendar: calendar
        )

        XCTAssertEqual(merged.map(\.mood), [.great, .low])
        XCTAssertEqual(merged.map(\.note), ["", "Rest day"])
    }

    func test_checkInScore_outOfRange_isClamped() {
        XCTAssertEqual(HealthJournalEntry.Mood(checkInScore: 0), .awful)
        XCTAssertEqual(HealthJournalEntry.Mood(checkInScore: 9), .great)
    }

    // MARK: - Ask Atlas brief

    func test_brief_checkInWithoutJournal_carriesThatDaysMood() {
        let brief = BiologyBriefEngine.brief(
            .init(state: .locked, chronologicalAge: 35),
            unit: .metric,
            outcomes: [checkIn(-1, mood: 4)],
            now: noon(daysFromToday: 0),
            calendar: calendar
        )

        XCTAssertTrue(brief.contains("Health journal"))
        XCTAssertTrue(brief.contains(": mood 4/5"))
    }
}
