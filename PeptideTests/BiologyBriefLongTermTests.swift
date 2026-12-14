import XCTest
@testable import Peptide

/// Ask Atlas's long-run lines: labs against their reference range, waist,
/// the training period's day and the diet phase, each only with data.
final class BiologyBriefLongTermTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(month: Int, day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
    }

    func test_labLines_valueAboveRange_flagsHighWithPreviousDraw() {
        let labs = [
            LabValue(date: date(month: 5, day: 1), panel: .ferritin, value: 380),
            LabValue(date: date(month: 11, day: 2), panel: .ferritin, value: 450),
        ]

        let lines = BiologyBriefEngine.labLines(labs, sex: .male, calendar: calendar)

        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("Lab results, latest per marker"))
        XCTAssertEqual(
            lines[1],
            "- \(LabPanel.ferritin.displayName): 450 ng/mL on 2026-11-02 (reference 30–400 ng/mL), HIGH, above range; previous 380 ng/mL on 2026-05-01"
        )
    }

    func test_labLines_valueBelowRange_flagsLow() {
        let labs = [LabValue(date: date(month: 11, day: 2), panel: .vitaminD, value: 21.5)]

        let lines = BiologyBriefEngine.labLines(labs, sex: .female, calendar: calendar)

        XCTAssertTrue(lines[1].contains("21.5 ng/mL"))
        XCTAssertTrue(lines[1].hasSuffix("LOW, below range"))
        XCTAssertFalse(lines[1].contains("previous"), "a single draw has nothing to compare")
    }

    func test_labLines_sexSpecificPanelWithUnknownSex_claimsNoRange() {
        let labs = [LabValue(date: date(month: 11, day: 2), panel: .ferritin, value: 120)]

        let lines = BiologyBriefEngine.labLines(labs, sex: .unspecified, calendar: calendar)

        XCTAssertTrue(lines[1].hasSuffix("(no general reference range)"))
        XCTAssertFalse(lines[1].contains("within range"))
    }

    func test_labLines_noLabsOrOnlyUnnamedPanel_isEmpty() {
        XCTAssertTrue(BiologyBriefEngine.labLines([], sex: .male, calendar: calendar).isEmpty)
        let other = [LabValue(date: date(month: 11, day: 2), panel: .other, value: 3)]
        XCTAssertTrue(BiologyBriefEngine.labLines(other, sex: .male, calendar: calendar).isEmpty)
    }

    func test_labFlag_valueOnTheBound_isWithinRange() {
        XCTAssertEqual(BiologyBriefEngine.labFlag(400, range: 30...400), "within range")
        XCTAssertEqual(BiologyBriefEngine.labFlag(29.9, range: 30...400), "LOW, below range")
    }

    func test_longTermLines_waistInImperial_isInInches() {
        let longTerm = BiologyBriefEngine.LongTerm(
            waist: BodyCurveEngine.Reading(date: date(month: 12, day: 10), value: 90)
        )

        let lines = BiologyBriefEngine.longTermLines(longTerm, unit: .imperial, now: date(month: 12, day: 14), calendar: calendar)

        XCTAssertEqual(lines, ["Waist: 35.4 in on 2026-12-10."])
    }

    func test_programLine_runningPeriod_saysDayOfLength() {
        let plan = ProgramPlan(start: date(month: 12, day: 1), lengthDays: 84, updatedAt: date(month: 11, day: 20), calendar: calendar)

        let line = BiologyBriefEngine.programLine(plan, now: date(month: 12, day: 14), calendar: calendar)

        XCTAssertEqual(line, "Training period: day 14 of 84.")
    }

    func test_programLine_beforeDayOne_isNil() {
        let plan = ProgramPlan(start: date(month: 12, day: 20), lengthDays: 84, updatedAt: date(month: 11, day: 20), calendar: calendar)

        XCTAssertNil(BiologyBriefEngine.programLine(plan, now: date(month: 12, day: 14), calendar: calendar))
    }

    func test_dietPhaseLine_losing_carriesWeeklyRate() {
        let phase = DietPhase(direction: .lose, weeklyBasisPoints: 50, updatedAt: date(month: 12, day: 1))

        XCTAssertEqual(BiologyBriefEngine.dietPhaseLine(phase), "Diet phase: losing weight, planned 0.5% of body weight a week.")
    }

    func test_longTermLines_nothingKept_isEmpty() {
        XCTAssertTrue(BiologyBriefEngine.longTermLines(.init(), unit: .metric, now: date(month: 12, day: 14), calendar: calendar).isEmpty)
    }

    @MainActor
    func test_brief_withLabs_carriesThemAfterTheReadings() {
        let resolved = BioAgeStateResolver.Resolved(state: .locked, chronologicalAge: 40, inputs: nil)
        let longTerm = BiologyBriefEngine.LongTerm(
            labs: [LabValue(date: date(month: 11, day: 2), panel: .hba1c, value: 5.2)],
            sex: .male,
            dietPhase: DietPhase(direction: .maintain, updatedAt: date(month: 12, day: 1))
        )

        let brief = BiologyBriefEngine.brief(
            resolved, unit: .metric, readings: .init(longTerm: longTerm), now: date(month: 12, day: 14), calendar: calendar
        )

        XCTAssertTrue(brief.contains("5.2 % on 2026-11-02 (reference 4–5.6 %), within range"))
        XCTAssertTrue(brief.hasSuffix("Diet phase: maintaining weight."))
    }
}
