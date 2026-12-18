import XCTest
@testable import Peptide

final class EnergyBalanceEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return cal
    }()

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: now))!
    }

    private func intake(_ offsets: some Sequence<Int>, kcal: Int) -> [DailyConsumption] {
        offsets.map {
            DailyConsumption(date: day($0), caloriesKcal: kcal, proteinG: 0, carbsG: 0, fatG: 0, waterOz: 0)
        }
    }

    private let adaptive = AdaptiveTDEEEngine.Estimate(
        kcal: 2500, source: .adaptive, intakeDays: 20, weightChangeKgPerWeek: -0.3
    )

    private func week(
        _ intake: [DailyConsumption],
        planned: Double? = nil,
        uncounted: Set<String> = [],
        estimate: AdaptiveTDEEEngine.Estimate? = nil
    ) -> EnergyBalanceEngine.Balance? {
        EnergyBalanceEngine.week(
            intake: intake,
            expenditure: estimate ?? adaptive,
            plannedOffset: planned,
            uncountedDays: uncounted,
            now: now,
            calendar: calendar
        )
    }

    func test_weekBelowExpenditure_givesRoundedDeficit() {
        let balance = week(intake(1...7, kcal: 2080))
        XCTAssertEqual(balance?.days, 7)
        XCTAssertEqual(balance?.perDay, -400)
        XCTAssertEqual(balance?.verdict, .noPlan)
        XCTAssertEqual(balance?.isMeasured, true)
    }

    func test_todayIsLeftOut_becauseItIsStillPartial() {
        let balance = week(intake(1...4, kcal: 2500) + intake([0], kcal: 300))
        XCTAssertEqual(balance?.days, 4)
        XCTAssertEqual(balance?.perDay, 0)
    }

    func test_daysOlderThanAWeek_areLeftOut() {
        XCTAssertNil(week(intake(1...3, kcal: 2500) + intake(8...12, kcal: 2500)))
    }

    func test_fewerThanFourDays_givesNothing() {
        XCTAssertNil(week(intake(1...3, kcal: 2000)))
    }

    func test_halfLoggedAndUncountedDays_areSkipped() {
        let pausedKey = DayKey.compact(day(2), calendar: calendar)
        let logs = intake([1, 2, 3, 4], kcal: 2000) + intake([5], kcal: 500)
        XCTAssertNil(week(logs, uncounted: [pausedKey]))
    }

    func test_noExpenditure_givesNothing() {
        let balance = EnergyBalanceEngine.week(
            intake: intake(1...7, kcal: 2000), expenditure: nil, plannedOffset: nil,
            uncountedDays: [], now: now, calendar: calendar
        )
        XCTAssertNil(balance)
    }

    func test_withinOneFiftyOfPlan_isOnPlan() {
        XCTAssertEqual(week(intake(1...7, kcal: 2000), planned: -400)?.verdict, .onPlan)
    }

    func test_eatingMoreThanPlanned_isAbove() {
        XCTAssertEqual(week(intake(1...7, kcal: 2300), planned: -500)?.verdict, .above)
    }

    func test_eatingLessThanPlanned_isBelow() {
        XCTAssertEqual(week(intake(1...7, kcal: 2700), planned: 500)?.verdict, .below)
    }

    /// A 1.5 % weekly cut for a 60 kg woman asks for −990 kcal; the
    /// target is held at her BMR. Eating that target every day is on plan.
    func test_eatingAFlooredTarget_isOnPlan() throws {
        let metrics = BodyMetrics(
            weightKg: 60, heightCm: 165, age: 30,
            sex: .female, activityLevel: .sedentary, unit: .metric
        )
        let phase = DietPhase(direction: .lose, weeklyBasisPoints: 150, updatedAt: now)
        let expenditure = AdaptiveTDEEEngine.Estimate(kcal: 2000, source: .adaptive, intakeDays: 20, weightChangeKgPerWeek: -0.5)
        let planned = NutritionMath.plannedCalorieOffset(for: metrics, maintenanceKcal: 2000, phase: phase)
        let target = try XCTUnwrap(NutritionMath.recommendedTargets(for: metrics, goalRaw: nil, maintenanceKcal: 2000, phase: phase))

        let balance = week(intake(1...7, kcal: target.calories), planned: planned, estimate: expenditure)

        XCTAssertEqual(balance?.verdict, .onPlan)
    }

    func test_formulaExpenditure_isNotMeasured() {
        let formula = AdaptiveTDEEEngine.Estimate(kcal: 2500, source: .formula, intakeDays: 0, weightChangeKgPerWeek: nil)
        XCTAssertEqual(week(intake(1...5, kcal: 2500), estimate: formula)?.isMeasured, false)
    }

    func test_signed_usesTrueMinus() {
        XCTAssertEqual(EnergyBalanceRow.signed(-250), "−250")
        XCTAssertEqual(EnergyBalanceRow.signed(150), "+150")
        XCTAssertEqual(EnergyBalanceRow.signed(0), "0")
    }
}
