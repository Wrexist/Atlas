import XCTest
@testable import Peptide

final class DailyScheduleEngineTests: XCTestCase {

    // MARK: - Helpers

    private func peptide(_ abbrev: String) -> Peptide {
        if let match = PeptideDatabase.shared.first(where: { $0.abbreviation == abbrev }) {
            return match
        }
        return Peptide(
            name: abbrev,
            abbreviation: abbrev,
            category: .other,
            description: "",
            benefits: [],
            dosageRange: "",
            frequency: "",
            halfLife: "",
            adminRoute: "",
            researchLinks: [],
            imageSystemName: "flask.fill"
        )
    }

    private func entry(
        _ abbrev: String,
        hour: Int,
        minute: Int = 0,
        completed: Bool = false
    ) -> ProtocolEntry {
        let date = Calendar.current.date(
            bySettingHour: hour,
            minute: minute,
            second: 0,
            of: Date()
        ) ?? Date()
        return ProtocolEntry(
            id: UUID(),
            protocolId: UUID(),
            peptide: peptide(abbrev),
            date: date,
            dose: "100 mcg",
            notes: "",
            completed: completed
        )
    }

    /// Today at `hour`, on the same clock `entry` uses.
    private func at(_ hour: Int, minute: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }

    // MARK: - Empty state

    func test_plan_emptyEntries_returnsEmptyPlan() {
        let plan = DailyScheduleEngine.plan(for: [])
        XCTAssertEqual(plan.totalDoses, 0)
        XCTAssertTrue(plan.slots.isEmpty)
        XCTAssertFalse(plan.hasAny)
    }

    // MARK: - Slot classification

    func test_plan_groupsBpc157IntoMorningFastedSlot() {
        let plan = DailyScheduleEngine.plan(for: [entry("BPC-157", hour: 7)])
        XCTAssertEqual(plan.slots.count, 1)
        XCTAssertEqual(plan.slots.first?.slot, .morningFasted)
        XCTAssertEqual(plan.slots.first?.doses.count, 1)
    }

    func test_plan_routesEpitalonToPreBed() {
        let plan = DailyScheduleEngine.plan(for: [entry("Epitalon", hour: 22)])
        XCTAssertEqual(plan.slots.first?.slot, .preBed)
    }

    func test_plan_classifiesUnknownPeptideByClockHour() {
        let plan = DailyScheduleEngine.plan(for: [entry("UnknownXYZ", hour: 13)])
        XCTAssertEqual(plan.slots.first?.slot, .midday)
    }

    // MARK: - Ordering

    func test_plan_putsFastedPeptideFirstWithinSlot() {
        // BPC-157 is fasted/morning. AOD-9604 is also fasted (must be fasted).
        // Use a non-fasted morning peptide alongside one to verify ordering.
        let entries = [
            entry("Semax", hour: 7, minute: 30),  // morningFasted, but its note doesn't say "fasted"
            entry("AOD-9604", hour: 7, minute: 0) // explicitly fasted
        ]
        let plan = DailyScheduleEngine.plan(for: entries)
        guard let firstSlot = plan.slots.first else {
            return XCTFail("Expected at least one slot")
        }
        XCTAssertEqual(firstSlot.doses.first?.entry.peptide.abbreviation, "AOD-9604",
                       "Fasted-required peptide should be first within the slot")
        XCTAssertTrue(firstSlot.doses.first?.mustBeFasted == true)
    }

    func test_plan_ordersGhrhBeforeGhrpInSameSlot() {
        let entries = [
            entry("Ipamorelin", hour: 22),
            entry("CJC-1295 DAC", hour: 22)
        ]
        let plan = DailyScheduleEngine.plan(for: entries)
        let preBed = plan.slots.first { $0.slot == .preBed }
        XCTAssertNotNil(preBed)
        XCTAssertEqual(preBed?.doses.first?.entry.peptide.abbreviation, "CJC-1295 DAC",
                       "GHRH analog should land before its GHRP partner")
    }

    func test_plan_ordersAcrossSlots_morningBeforePreBed() {
        let entries = [
            entry("Epitalon", hour: 22),    // pre-bed
            entry("BPC-157", hour: 7)       // morning fasted
        ]
        let plan = DailyScheduleEngine.plan(for: entries)
        XCTAssertEqual(plan.slots.first?.slot, .morningFasted)
        XCTAssertEqual(plan.slots.last?.slot, .preBed)
    }

    func test_plan_assignsSequentialOrderWithinSlot() {
        let entries = [
            entry("CJC-1295 DAC", hour: 22),
            entry("Ipamorelin", hour: 22),
            entry("Epitalon", hour: 22)
        ]
        let plan = DailyScheduleEngine.plan(for: entries)
        let preBed = plan.slots.first { $0.slot == .preBed }
        XCTAssertEqual(preBed?.doses.map(\.order), [1, 2, 3])
    }

    // MARK: - Combinations

    func test_plan_detectsValidatedStack_cjcIpamorelin() {
        let entries = [
            entry("CJC-1295 DAC", hour: 22),
            entry("Ipamorelin", hour: 22)
        ]
        let plan = DailyScheduleEngine.plan(for: entries)
        let preBed = plan.slots.first { $0.slot == .preBed }
        let cjc = preBed?.doses.first { $0.entry.peptide.abbreviation == "CJC-1295 DAC" }
        XCTAssertNotNil(cjc)
        XCTAssertTrue(
            cjc?.combinations.contains(where: { $0.withAbbreviation == "Ipamorelin" }) == true,
            "CJC-1295 DAC should propose co-injection with Ipamorelin"
        )
    }

    func test_plan_detectsBpc157TB500Synergy() {
        let entries = [
            entry("BPC-157", hour: 7),
            entry("TB-500", hour: 7)
        ]
        let plan = DailyScheduleEngine.plan(for: entries)
        let dose = plan.slots
            .flatMap(\.doses)
            .first { $0.entry.peptide.abbreviation == "BPC-157" }
        XCTAssertTrue(
            dose?.combinations.contains(where: { $0.withAbbreviation == "TB-500" }) == true,
            "Wolverine stack synergy should be surfaced"
        )
    }

    // MARK: - Conflicts

    func test_plan_flagsIntranasalSpacing_semaxSelank() {
        let entries = [
            entry("Semax", hour: 7),
            entry("Selank", hour: 7)
        ]
        let plan = DailyScheduleEngine.plan(for: entries)
        let semax = plan.slots
            .flatMap(\.doses)
            .first { $0.entry.peptide.abbreviation == "Semax" }
        XCTAssertNotNil(semax)
        XCTAssertTrue(
            semax?.conflicts.contains(where: { $0.title.contains("Selank") }) == true,
            "Semax should warn about spacing from Selank"
        )
    }

    func test_plan_flagsSamePathway_ghsR_ipamorelinHexarelin() {
        let entries = [
            entry("Ipamorelin", hour: 22),
            entry("Hexarelin", hour: 22)
        ]
        let plan = DailyScheduleEngine.plan(for: entries)
        let dose = plan.slots
            .flatMap(\.doses)
            .first { $0.entry.peptide.abbreviation == "Ipamorelin" }
        XCTAssertNotNil(dose)
        XCTAssertFalse(
            dose?.conflicts.isEmpty == true,
            "Ipamorelin + Hexarelin must surface a same-pathway conflict"
        )
    }

    func test_plan_flagsGlp1Stacking() {
        let entries = [
            entry("Semaglutide", hour: 9),
            entry("Tirzepatide", hour: 9)
        ]
        let plan = DailyScheduleEngine.plan(for: entries)
        let conflictsExist = plan.slots
            .flatMap(\.doses)
            .contains { dose in
                !dose.conflicts.isEmpty && dose.entry.peptide.abbreviation == "Semaglutide"
            }
        XCTAssertTrue(conflictsExist, "Stacking two GLP-1s should produce a conflict")
    }

    // MARK: - Plan summary

    func test_dailyPlan_summary_includesCounts() {
        let entries = [
            entry("CJC-1295 DAC", hour: 22),
            entry("Ipamorelin", hour: 22)
        ]
        let plan = DailyScheduleEngine.plan(for: entries)
        XCTAssertGreaterThanOrEqual(plan.combinationCount, 1)
        XCTAssertTrue(plan.summary.contains("2 doses"))
    }

    func test_dailyPlan_summary_singleDose_readsSingular() {
        let plan = DailyScheduleEngine.plan(for: [entry("BPC-157", hour: 7)])
        XCTAssertTrue(plan.summary.hasPrefix("1 dose across 1 window"), plan.summary)
    }

    func test_dailyPlan_headline_promptsFastedPeptideFirst() {
        let plan = DailyScheduleEngine.plan(for: [entry("AOD-9604", hour: 7)])
        let headline = plan.headline(now: at(6))
        XCTAssertTrue(headline.contains("AOD-9604"))
        XCTAssertTrue(headline.lowercased().contains("fasted"))
    }

    // MARK: - Clock-derived slots don't claim fasting

    func test_plan_unknownPeptideAtEight_landsInMorningWithoutFastedHeadline() {
        let plan = DailyScheduleEngine.plan(for: [entry("UnknownXYZ", hour: 8)])
        XCTAssertEqual(plan.slots.first?.slot, .morning)
        let headline = plan.headline(now: at(7))
        XCTAssertFalse(headline.lowercased().contains("fasted"), headline)
    }

    func test_plan_morningPreferredPeptideAtTwoPM_staysInMiddayInClockOrder() {
        let plan = DailyScheduleEngine.plan(for: [entry("AOD-9604", hour: 14), entry("UnknownXYZ", hour: 9)])
        XCTAssertEqual(plan.slots.map(\.slot), [.morning, .midday])
        let late = plan.slots.last?.doses.first
        XCTAssertEqual(late?.entry.peptide.abbreviation, "AOD-9604")
        XCTAssertFalse(late?.timingNote.contains("Usually taken") == true, late?.timingNote ?? "")
    }

    func test_plan_preBedPeptideInMorning_noteKeepsGuidanceWithoutContradictingSlot() {
        let plan = DailyScheduleEngine.plan(for: [entry("Epitalon", hour: 8)])
        let dose = plan.slots.first?.doses.first
        XCTAssertEqual(plan.slots.first?.slot, .morning)
        XCTAssertFalse(dose?.timingNote.contains("Usually taken") == true, dose?.timingNote ?? "")
        XCTAssertTrue(dose?.timingNote.contains("melatonin") == true, dose?.timingNote ?? "")
    }

    // MARK: - Headline follows what's left to take

    func test_dailyPlan_headline_skipsCompletedDoses() {
        let plan = DailyScheduleEngine.plan(for: [
            entry("AOD-9604", hour: 7, completed: true),
            entry("Epitalon", hour: 22)
        ])
        let headline = plan.headline(now: at(8))
        XCTAssertTrue(headline.contains("Epitalon"), headline)
    }

    func test_dailyPlan_headline_allCompleted_saysAllLogged() {
        let plan = DailyScheduleEngine.plan(for: [entry("AOD-9604", hour: 7, completed: true)])
        XCTAssertEqual(plan.headline(now: at(8)), "All doses logged today")
    }

    func test_headline_morningDoseSkippedAndEveningAhead_leadsWithTheEveningDose() {
        let plan = DailyScheduleEngine.plan(for: [entry("AOD-9604", hour: 7), entry("UnknownXYZ", hour: 18)])
        let headline = plan.headline(now: at(15))
        XCTAssertTrue(headline.contains("UnknownXYZ"), headline)
        XCTAssertFalse(headline.lowercased().contains("waking"), headline)
    }

    func test_headline_onlyOverdueDosesLeft_saysNotLoggedYet() {
        let plan = DailyScheduleEngine.plan(for: [entry("AOD-9604", hour: 7)])
        let headline = plan.headline(now: at(21))
        XCTAssertTrue(headline.contains("AOD-9604"), headline)
        XCTAssertTrue(headline.contains("isn't logged yet"), headline)
    }

    func test_headline_doseWithinTheGraceHour_isStillNext() {
        let plan = DailyScheduleEngine.plan(for: [entry("UnknownXYZ", hour: 14)])
        XCTAssertTrue(plan.headline(now: at(14, minute: 45)).hasPrefix("Begin with UnknownXYZ"))
    }

    func test_headline_someDosesTaken_saysNextInsteadOfBegin() {
        let plan = DailyScheduleEngine.plan(for: [
            entry("UnknownXYZ", hour: 8, completed: true),
            entry("UnknownQRS", hour: 14)
        ])
        let headline = plan.headline(now: at(13))
        XCTAssertTrue(headline.hasPrefix("Next: UnknownQRS"), headline)
    }

    // MARK: - Past-day record headline

    func test_recordHeadline_noDoses_saysNothingWasScheduled() {
        XCTAssertEqual(DailyScheduleEngine.plan(for: []).recordHeadline, "Nothing was scheduled")
    }

    func test_recordHeadline_allTaken_saysAllTaken() {
        let plan = DailyScheduleEngine.plan(for: [entry("AOD-9604", hour: 7, completed: true)])
        XCTAssertEqual(plan.recordHeadline, "All doses taken")
    }

    func test_recordHeadline_someTaken_countsTakenWithoutInstructing() {
        let plan = DailyScheduleEngine.plan(for: [
            entry("AOD-9604", hour: 7, completed: true),
            entry("Epitalon", hour: 22)
        ])
        XCTAssertEqual(plan.recordHeadline, "1 of 2 doses taken")
        XCTAssertFalse(plan.recordHeadline.contains("Epitalon"), plan.recordHeadline)
    }

    // MARK: - Fasted notes

    func test_plan_twoFastedPeptidesInOneSlot_oneStayFastedNoteAndNoConflictCount() {
        let plan = DailyScheduleEngine.plan(for: [entry("AOD-9604", hour: 7), entry("Ipamorelin", hour: 7)])
        let notes = plan.slots.flatMap(\.doses).flatMap(\.conflicts).filter { $0.severity == .info }
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(plan.conflictCount, 0)
    }

    func test_caption_midday_isNilBecauseTitleSaysIt() {
        XCTAssertNil(DailyScheduleEngine.DaySlot.midday.caption)
        XCTAssertNotNil(DailyScheduleEngine.DaySlot.preBed.caption)
    }
}
