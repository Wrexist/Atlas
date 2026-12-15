import XCTest
@testable import Peptide

/// The template library: every template is whole, makes the habit or
/// reminder it promises, and is recognised once the user has it.
final class HabitTemplateCatalogTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        c.firstWeekday = 2
        return c
    }()

    /// Wednesday 2026-10-21 at noon.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 21, hour: 12)) ?? Date()
    }

    private func template(_ id: String) throws -> HabitCatalogTemplate {
        try XCTUnwrap(HabitTemplateCatalog.all.first { $0.id == id }, "No template \(id)")
    }

    private func date(month: Int, day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour)) ?? Date()
    }

    // MARK: - Integrity

    func test_catalog_ids_areUnique() {
        let ids = HabitTemplateCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func test_catalog_titles_areUnique() {
        let keys = HabitTemplateCatalog.all.map { $0.title.key.lowercased() }
        XCTAssertEqual(Set(keys).count, keys.count, "Two templates with one name would mark each other added")
    }

    func test_catalog_icons_areInTheEditorsCatalogWithASpokenName() {
        let fallback = HabitIconCatalog.accessibilityName(for: "not-a-symbol")
        for template in HabitTemplateCatalog.all {
            XCTAssertTrue(HabitIconCatalog.all.contains(template.iconSymbol), "\(template.id): \(template.iconSymbol)")
            XCTAssertNotEqual(HabitIconCatalog.accessibilityName(for: template.iconSymbol), fallback, template.id)
        }
    }

    func test_catalog_tints_areSwatches() {
        for template in HabitTemplateCatalog.all {
            XCTAssertTrue(HabitTintCatalog.all.contains(template.tintHex), template.id)
        }
    }

    func test_catalog_everyGroup_hasTemplates() {
        for group in HabitCatalogTemplate.Group.allCases {
            XCTAssertFalse(HabitTemplateCatalog.templates(in: group).isEmpty, group.id)
        }
    }

    func test_featured_isSixHabits() {
        let featured = HabitTemplateCatalog.featured
        XCTAssertEqual(featured.count, HabitTemplateCatalog.featuredIDs.count)
        XCTAssertEqual(featured.count, 6)
        XCTAssertTrue(featured.allSatisfy { $0.makeHabit() != nil })
    }

    /// The titles are data the localization lint can't follow into the
    /// catalog; a new one would ship English-only in Swedish.
    func test_catalog_everyTitle_hasSwedishEntry() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "sv", ofType: "lproj"))
        let swedish = try XCTUnwrap(Bundle(path: path))
        let marker = "\u{1}missing"
        let keys = HabitTemplateCatalog.all.map(\.title.key) + HabitCatalogTemplate.Group.allCases.map(\.title.key)
        let missing = keys.filter { swedish.localizedString(forKey: $0, value: marker, table: nil) == marker }
        XCTAssertTrue(missing.isEmpty, "No Swedish entry for: \(missing.sorted())")
    }

    // MARK: - Habits

    func test_habitWithoutReminder_isAddedInOneTap() throws {
        let makeBed = try template("make-bed")
        XCTAssertFalse(makeBed.opensEditor)
        let habit = try XCTUnwrap(makeBed.makeHabit())
        XCTAssertEqual(habit.name, makeBed.name)
        XCTAssertEqual(habit.iconSymbol, "bed.double.fill")
        XCTAssertEqual(habit.schedule, .daily)
        XCTAssertNil(habit.reminderTime)
        XCTAssertNil(habit.reminderAnchor)
        XCTAssertNil(makeBed.makeReminder(now: now, calendar: calendar))
    }

    func test_anchoredHabit_opensEditorBeforeBedWithAnEveningFallback() throws {
        let floss = try template("floss")
        XCTAssertTrue(floss.opensEditor)
        let habit = try XCTUnwrap(floss.makeHabit())
        XCTAssertEqual(habit.reminderAnchor, .beforeBed(minutes: 30))
        XCTAssertEqual(habit.reminderClock()?.hour, 20)
        XCTAssertEqual(habit.reminderClock()?.minute, 0)
    }

    func test_afterWakingHabit_fallsBackToTheMorning() throws {
        let habit = try XCTUnwrap(try template("daylight").makeHabit())
        XCTAssertEqual(habit.reminderAnchor, .afterWake(minutes: 30))
        XCTAssertEqual(habit.reminderClock()?.hour, 8)
    }

    func test_clockHabit_keepsItsTimeAndNoAnchor() throws {
        let vitamins = try template("vitamins")
        XCTAssertTrue(vitamins.opensEditor)
        let habit = try XCTUnwrap(vitamins.makeHabit())
        XCTAssertNil(habit.reminderAnchor)
        XCTAssertEqual(habit.reminderClock()?.hour, 8)
    }

    // MARK: - Reminders

    func test_weeklyChore_isFirstDueOnItsWeekdayAtItsTime() throws {
        let vacuum = try template("vacuum")
        XCTAssertTrue(vacuum.opensEditor)
        XCTAssertNil(vacuum.makeHabit())
        let reminder = try XCTUnwrap(vacuum.makeReminder(now: now, calendar: calendar))
        XCTAssertEqual(reminder.title, vacuum.name)
        XCTAssertEqual(reminder.repeatRule, .weekly(.saturday))
        XCTAssertEqual(reminder.dueAt, date(month: 10, day: 24, hour: 11))
        XCTAssertEqual(reminder.timeOfDay, 11 * 60)
        XCTAssertNil(reminder.completedAt)
    }

    func test_intervalChore_whoseTimeHasPassed_isFirstDueTomorrow() throws {
        let reminder = try XCTUnwrap(try template("bed-sheets").makeReminder(now: now, calendar: calendar))
        XCTAssertEqual(reminder.repeatRule, .everyDays(14))
        XCTAssertEqual(reminder.dueAt, date(month: 10, day: 22, hour: 10))
    }

    func test_intervalChore_whoseTimeIsAhead_isFirstDueToday() throws {
        let reminder = try XCTUnwrap(try template("water-plants").makeReminder(now: now, calendar: calendar))
        XCTAssertEqual(reminder.dueAt, date(month: 10, day: 21, hour: 18))
    }

    func test_monthlyChore_isFirstDueOnItsDay() throws {
        let reminder = try XCTUnwrap(try template("bills").makeReminder(now: now, calendar: calendar))
        XCTAssertEqual(reminder.repeatRule, .monthly(day: 25))
        XCTAssertEqual(reminder.dueAt, date(month: 10, day: 25, hour: 18))
    }

    // MARK: - Already added

    func test_template_matchingAHabitByName_ignoringCaseAndSpaces_isAdded() throws {
        let floss = try template("floss")
        let habit = Habit(name: "  \(floss.name.uppercased()) ", iconSymbol: "sparkles", tintHex: 0xE89BC4)
        let taken = HabitCatalogTemplate.takenNames(habits: [habit], reminders: [])
        XCTAssertTrue(floss.isAdded(among: taken))
        XCTAssertFalse(try template("walk").isAdded(among: taken))
    }

    func test_template_matchingAnOpenReminder_isAdded() throws {
        let bills = try template("bills")
        let reminder = LifeReminder(title: bills.name, dueAt: now, repeatRule: .monthly(day: 25))
        let taken = HabitCatalogTemplate.takenNames(habits: [], reminders: [reminder])
        XCTAssertTrue(bills.isAdded(among: taken))
    }

    /// Added in English, the template still shows as added after the
    /// language changes.
    func test_template_matchingItsEnglishName_isAdded() throws {
        let floss = try template("floss")
        let habit = Habit(name: floss.title.key, iconSymbol: "sparkles", tintHex: 0xE89BC4)
        XCTAssertTrue(floss.isAdded(among: HabitCatalogTemplate.takenNames(habits: [habit], reminders: [])))
    }

    func test_longerName_isNotTheTemplate() throws {
        let floss = try template("floss")
        let habit = Habit(name: "\(floss.name) before bed", iconSymbol: "sparkles", tintHex: 0xE89BC4)
        XCTAssertFalse(floss.isAdded(among: HabitCatalogTemplate.takenNames(habits: [habit], reminders: [])))
    }
}
