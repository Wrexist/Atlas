import XCTest
@testable import Peptide

final class SupplementAdviceEngineTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private func date(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12)) ?? Date()
    }

    private func advice(
        _ signals: SupplementAdviceEngine.Signals,
        facts: HealthFacts? = nil,
        list: [Supplement] = [],
        dismissed: [String: Date] = [:]
    ) -> [String] {
        SupplementAdviceEngine.advice(
            signals, facts: facts, supplements: list, dismissed: dismissed, now: date(12, 6), calendar: calendar
        )
        .map(\.catalogID)
    }

    private func meal(_ name: String, protein: Int = 30) -> MealEntry {
        MealEntry(date: date(12, 1), category: .lunch, name: name, calories: 500, proteinG: protein, carbsG: 50, fatG: 15, source: .custom)
    }

    // MARK: - Advice

    func test_regularStrengthTraining_suggestsCreatineFirst() {
        var signals = SupplementAdviceEngine.Signals(month: 12)
        signals.strengthSessionsLast28Days = 10
        XCTAssertEqual(advice(signals).first, "creatine")
    }

    func test_fewStrengthSessions_doesNotSuggestCreatine() {
        var signals = SupplementAdviceEngine.Signals(month: 6)
        signals.strengthSessionsLast28Days = 3
        XCTAssertFalse(advice(signals).contains("creatine"))
    }

    func test_darkSeason_suggestsVitaminD_summerDoesNot() {
        XCTAssertTrue(advice(SupplementAdviceEngine.Signals(month: 1)).contains("vitaminD"))
        XCTAssertFalse(advice(SupplementAdviceEngine.Signals(month: 7)).contains("vitaminD"))
    }

    func test_alreadyOnTheListByName_isNotSuggested() {
        let list = [Supplement(name: "D-vitamin")]
        XCTAssertFalse(advice(SupplementAdviceEngine.Signals(month: 12), list: list).contains("vitaminD"))
    }

    func test_recentDismissal_hidesIt_oldDismissalDoesNot() {
        let signals = SupplementAdviceEngine.Signals(month: 12)
        XCTAssertFalse(advice(signals, dismissed: ["vitaminD": date(11, 1)]).contains("vitaminD"))
        XCTAssertTrue(advice(signals, dismissed: ["vitaminD": date(1, 2)]).contains("vitaminD"))
    }

    func test_lowProteinAgainstTarget_suggestsProteinPowder() {
        var signals = SupplementAdviceEngine.Signals(month: 6)
        signals.loggedDays = 10
        signals.averageProteinG = 90
        signals.proteinTargetG = 160
        XCTAssertTrue(advice(signals).contains("whey"))
    }

    func test_atMostThreeSuggestions() {
        var signals = SupplementAdviceEngine.Signals(month: 12)
        signals.strengthSessionsLast28Days = 12
        signals.loggedDays = 10
        signals.averageProteinG = 60
        signals.proteinTargetG = 150
        signals.fishMealsPerWeek = 0
        signals.averageFiberG = 10
        signals.averageSleepHours = 5.5
        XCTAssertEqual(advice(signals), ["creatine", "vitaminD", "whey"])
    }

    func test_withoutBloodTest_neverSuggestsAdaptogensOrIron() {
        var signals = SupplementAdviceEngine.Signals(month: 12)
        signals.averageSleepHours = 4
        signals.strengthSessionsLast28Days = 20
        let ids = SupplementAdviceEngine.candidates(signals).map(\.catalogID)
        XCTAssertFalse(ids.contains("ashwagandha"))
        XCTAssertFalse(ids.contains("iron"))
    }

    // MARK: - Diet signals

    func test_dietSignals_countFishMealsPerWeek() {
        var signals = SupplementAdviceEngine.Signals(month: 12)
        let days: [[MealEntry]] = (0..<14).map { index in
            index == 0 ? [meal("Ugnsbakad lax med potatis")] : [meal("Kycklinggryta")]
        }
        SupplementAdviceEngine.dietSignals(days, into: &signals)
        XCTAssertEqual(signals.loggedDays, 14)
        XCTAssertEqual(signals.fishMealsPerWeek ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(signals.averageProteinG ?? 0, 30, accuracy: 0.001)
    }

    func test_dietSignals_underAWeekOfLogs_leavesFishUnknown() {
        var signals = SupplementAdviceEngine.Signals(month: 12)
        SupplementAdviceEngine.dietSignals([[meal("Pasta")], [meal("Pasta")], [], []], into: &signals)
        XCTAssertNil(signals.fishMealsPerWeek)
    }

    func test_isFish_matchesSwedishAndEnglish() {
        XCTAssertTrue(SupplementAdviceEngine.isFish("Räksmörgås"))
        XCTAssertTrue(SupplementAdviceEngine.isFish("Salmon bowl"))
        XCTAssertFalse(SupplementAdviceEngine.isFish("Kycklingsallad"))
    }

    // MARK: - Adherence

    func test_slipping_rarelyTakenOldSupplement_isFlagged() {
        let taken = [date(12, 1), date(12, 3)].map { SupplementEngine.dayKey(for: $0, calendar: calendar) }
        let zinc = Supplement(name: "Zinc", takenDays: taken, createdAt: date(10, 1))
        let slipping = SupplementAdviceEngine.slipping([zinc], now: date(12, 6), calendar: calendar)
        XCTAssertEqual(slipping.first?.takenDays, 2)
    }

    func test_slipping_pausedDaysDoNotCountAsMissed() {
        // Taken 4 of the 14 days before 6 Dec, with 6 untaken days paused:
        // 4 of 8 judged days is not slipping, 4 of 14 would be.
        let taken = [date(11, 22), date(11, 23), date(11, 24), date(11, 25)]
            .map { SupplementEngine.dayKey(for: $0, calendar: calendar) }
        let zinc = Supplement(name: "Zinc", takenDays: taken, createdAt: date(10, 1))
        let paused = Set((29...30).map { date(11, $0) } + (1...4).map { date(12, $0) })
            .map { DayKey.compact($0, calendar: calendar) }
        XCTAssertFalse(SupplementAdviceEngine.slipping([zinc], now: date(12, 6), calendar: calendar).isEmpty)
        XCTAssertTrue(SupplementAdviceEngine.slipping(
            [zinc], now: date(12, 6), calendar: calendar, pausedDayKeys: Set(paused)
        ).isEmpty)
    }

    func test_slipping_newSupplement_isNotJudgedYet() {
        let zinc = Supplement(name: "Zinc", createdAt: date(12, 1))
        XCTAssertTrue(SupplementAdviceEngine.slipping([zinc], now: date(12, 6), calendar: calendar).isEmpty)
    }

    // MARK: - Health facts

    func test_vegan_suggestsB12First_andNoWhey() {
        var signals = SupplementAdviceEngine.Signals(month: 6)
        signals.loggedDays = 10
        signals.averageProteinG = 60
        signals.proteinTargetG = 140
        let ids = advice(signals, facts: HealthFacts(diet: .vegan, updatedAt: date(12, 1)))
        XCTAssertEqual(ids.first, "vitaminB12")
        XCTAssertFalse(ids.contains("whey"))
    }

    func test_metforminOnMixedDiet_suggestsB12() {
        let facts = HealthFacts(diet: .omnivore, flags: [.diabetesMedicine], updatedAt: date(12, 1))
        XCTAssertTrue(advice(SupplementAdviceEngine.Signals(month: 6), facts: facts).contains("vitaminB12"))
    }

    func test_tryingToConceive_suggestsFolate() {
        let facts = HealthFacts(pregnancy: .planning, updatedAt: date(12, 1))
        XCTAssertTrue(advice(SupplementAdviceEngine.Signals(month: 6), facts: facts).contains("folate"))
    }

    func test_kidneyDisease_dropsCreatine() {
        var signals = SupplementAdviceEngine.Signals(month: 6)
        signals.strengthSessionsLast28Days = 12
        let facts = HealthFacts(flags: [.kidneyDisease], updatedAt: date(12, 1))
        XCTAssertFalse(advice(signals, facts: facts).contains("creatine"))
        XCTAssertTrue(advice(signals).contains("creatine"))
    }

    // MARK: - Blood tests

    func test_lowVitaminDTest_suggestsItFirstEvenInSummer() {
        var signals = SupplementAdviceEngine.Signals(month: 7)
        signals.strengthSessionsLast28Days = 12
        signals.latestVitaminD = .init(value: 15, date: date(6, 1))
        XCTAssertEqual(advice(signals).first, "vitaminD")
    }

    func test_adequateVitaminDTest_dropsTheDarkSeasonSuggestion() {
        var signals = SupplementAdviceEngine.Signals(month: 12)
        signals.latestVitaminD = .init(value: 42, date: date(11, 1))
        XCTAssertFalse(advice(signals).contains("vitaminD"))
    }

    func test_borderlineVitaminDTest_suggestsItOnlyInTheDarkSeason() {
        var winter = SupplementAdviceEngine.Signals(month: 12)
        winter.latestVitaminD = .init(value: 25, date: date(11, 1))
        XCTAssertTrue(advice(winter).contains("vitaminD"))
        var summer = SupplementAdviceEngine.Signals(month: 7)
        summer.latestVitaminD = .init(value: 25, date: date(6, 1))
        XCTAssertFalse(advice(summer).contains("vitaminD"))
    }

    func test_labText_keepsTheDecimalBelowACutoff() {
        XCTAssertEqual(SupplementAdviceEngine.labText(19.6), 19.6.formatted(.number.precision(.fractionLength(0...1))))
        XCTAssertEqual(SupplementAdviceEngine.labText(42), 42.formatted(.number.precision(.fractionLength(0...1))))
    }

    func test_lowFerritin_suggestsIron_unlessIronOverload() {
        var signals = SupplementAdviceEngine.Signals(month: 6)
        signals.latestFerritin = .init(value: 18, date: date(5, 1))
        XCTAssertTrue(advice(signals).contains("iron"))
        let overload = HealthFacts(flags: [.ironOverload], updatedAt: date(5, 1))
        XCTAssertFalse(advice(signals, facts: overload).contains("iron"))
    }

    func test_latest_ignoresResultsOlderThanAYear() {
        let labs = [
            LabValue(date: date(1, 1).addingTimeInterval(-400 * 86_400), panel: .ferritin, value: 10),
            LabValue(date: date(3, 1), panel: .ferritin, value: 80),
            LabValue(date: date(2, 1), panel: .ferritin, value: 20),
        ]
        let reading = SupplementAdviceEngine.latest(.ferritin, in: labs, now: date(12, 6), calendar: calendar)
        XCTAssertEqual(reading?.value, 80)
        let stale = [labs[0]]
        XCTAssertNil(SupplementAdviceEngine.latest(.ferritin, in: stale, now: date(12, 6), calendar: calendar))
    }
}
