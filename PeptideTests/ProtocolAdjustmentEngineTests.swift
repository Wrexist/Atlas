import XCTest
@testable import Peptide

final class ProtocolAdjustmentEngineTests: XCTestCase {

    // MARK: - Test peptide factory

    private func peptide(
        id: UUID = UUID(),
        abbr: String,
        sideEffects: [String] = []
    ) -> Peptide {
        Peptide(
            id: id,
            name: abbr,
            abbreviation: abbr,
            category: .recovery,
            description: "test",
            benefits: [],
            dosageRange: "100mcg",
            frequency: "daily",
            halfLife: "1h",
            adminRoute: "Subcutaneous",
            researchLinks: [],
            imageSystemName: "circle",
            sideEffects: sideEffects
        )
    }

    private func makeProtocol(
        id: UUID = UUID(),
        name: String,
        peptides: [Peptide],
        status: ProtocolStatus = .active
    ) -> PeptideProtocol {
        PeptideProtocol(
            id: id,
            name: name,
            peptides: peptides,
            schedule: ProtocolSchedule(daysOfWeek: [1, 2, 3, 4, 5], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 8,
            startDate: Date(),
            status: status,
            notes: ""
        )
    }

    // MARK: - candidateProtocols ordering

    func test_candidateProtocols_orderedByOverlapCountDescending() {
        let bpc = peptide(abbr: "BPC-157")
        let tb = peptide(abbr: "TB-500")
        let cjc = peptide(abbr: "CJC-1295")

        let oneHit = makeProtocol(name: "One", peptides: [bpc])
        let twoHits = makeProtocol(name: "Two", peptides: [bpc, tb])
        let zeroHits = makeProtocol(name: "Other", peptides: [cjc])

        let ordered = ProtocolAdjustmentEngine.candidateProtocols(
            affectedAbbreviations: ["BPC-157", "TB-500"],
            in: [oneHit, twoHits, zeroHits]
        )

        XCTAssertEqual(ordered.map(\.name), ["Two", "One"])
    }

    func test_candidateProtocols_filtersOutZeroOverlapProtocols() {
        let bpc = peptide(abbr: "BPC-157")
        let cjc = peptide(abbr: "CJC-1295")

        let unrelated = makeProtocol(name: "Unrelated", peptides: [cjc])

        let ordered = ProtocolAdjustmentEngine.candidateProtocols(
            affectedAbbreviations: [bpc.abbreviation],
            in: [unrelated]
        )

        XCTAssertTrue(ordered.isEmpty)
    }

    // MARK: - diff

    func test_diff_emptyChange_returnsAllUnchanged() {
        let bpc = peptide(abbr: "BPC-157")
        let tb = peptide(abbr: "TB-500")
        let diff = ProtocolAdjustmentEngine.diff(original: [bpc, tb], proposed: [bpc, tb])
        XCTAssertTrue(diff.added.isEmpty)
        XCTAssertTrue(diff.removed.isEmpty)
        XCTAssertEqual(diff.unchanged.map(\.abbreviation), ["BPC-157", "TB-500"])
        XCTAssertFalse(diff.hasChanges)
        XCTAssertEqual(diff.summary, "No changes yet")
    }

    func test_diff_addOnly_summaryReflectsAddCount() {
        let bpc = peptide(abbr: "BPC-157")
        let tb = peptide(abbr: "TB-500")
        let diff = ProtocolAdjustmentEngine.diff(original: [bpc], proposed: [bpc, tb])
        XCTAssertEqual(diff.added.map(\.abbreviation), ["TB-500"])
        XCTAssertTrue(diff.removed.isEmpty)
        XCTAssertEqual(diff.summary, "Adding 1")
    }

    func test_diff_removeOnly_summaryReflectsRemoveCount() {
        let bpc = peptide(abbr: "BPC-157")
        let tb = peptide(abbr: "TB-500")
        let diff = ProtocolAdjustmentEngine.diff(original: [bpc, tb], proposed: [bpc])
        XCTAssertTrue(diff.added.isEmpty)
        XCTAssertEqual(diff.removed.map(\.abbreviation), ["TB-500"])
        XCTAssertEqual(diff.summary, "Removing 1")
    }

    func test_diff_addAndRemove_summaryReportsBoth() {
        let bpc = peptide(abbr: "BPC-157")
        let tb = peptide(abbr: "TB-500")
        let cjc = peptide(abbr: "CJC-1295")
        let diff = ProtocolAdjustmentEngine.diff(original: [bpc, tb], proposed: [bpc, cjc])
        XCTAssertEqual(diff.added.map(\.abbreviation), ["CJC-1295"])
        XCTAssertEqual(diff.removed.map(\.abbreviation), ["TB-500"])
        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.summary, "Adding 1, removing 1")
    }

    // MARK: - relocations

    func test_relocations_emptyRemoved_returnsEmpty() {
        let result = ProtocolAdjustmentEngine.relocations(
            for: [],
            sourceProtocolId: UUID(),
            sideEffectKey: nil,
            in: []
        )
        XCTAssertTrue(result.isEmpty)
    }

    /// Every relocation must always end with a "createStack" + "discard" option,
    /// regardless of what other targets exist.
    func test_relocations_alwaysIncludesCreateStackAndDiscard() {
        let dropped = peptide(abbr: "BPC-157")
        let result = ProtocolAdjustmentEngine.relocations(
            for: [dropped],
            sourceProtocolId: UUID(),
            sideEffectKey: nil,
            in: []
        )
        let firstOptions = result.first?.options ?? []
        let hasCreate = firstOptions.contains { if case .createStack = $0 { return true } else { return false } }
        let hasDiscard = firstOptions.contains { if case .discard = $0 { return true } else { return false } }
        XCTAssertTrue(hasCreate, "createStack option must be present")
        XCTAssertTrue(hasDiscard, "discard option must be present")
    }

    /// Compounding warnings are computed over every active protocol at
    /// once, so a move can't clear them — only Discard is offered.
    func test_relocations_compoundingWarning_offersOnlyDiscard() {
        let dropped = peptide(abbr: "DropMe", sideEffects: ["headache"])
        let clean = peptide(abbr: "Clean", sideEffects: ["fatigue"])
        let cleanProtocol = makeProtocol(name: "CleanStack", peptides: [clean])

        let result = ProtocolAdjustmentEngine.relocations(
            for: [dropped],
            sourceProtocolId: UUID(),
            sideEffectKey: "headache",
            in: [cleanProtocol]
        )

        XCTAssertEqual(result.first?.options, [.discard])
    }

    /// Inactive protocols are never offered as relocation targets.
    func test_relocations_skipsInactiveProtocols() {
        let dropped = peptide(abbr: "DropMe")
        let other = peptide(abbr: "Other")
        let paused = makeProtocol(name: "Paused", peptides: [other], status: .paused)

        let result = ProtocolAdjustmentEngine.relocations(
            for: [dropped],
            sourceProtocolId: UUID(),
            sideEffectKey: nil,
            in: [paused]
        )

        let firstOptions = result.first?.options ?? []
        let hasMoveOption = firstOptions.contains {
            if case .moveTo = $0 { return true } else { return false }
        }
        XCTAssertFalse(hasMoveOption)
    }

    /// `recommended` is the first non-discard option.
    func test_relocation_recommended_prefersFirstNonDiscardOption() {
        let dropped = peptide(abbr: "DropMe")
        let result = ProtocolAdjustmentEngine.relocations(
            for: [dropped],
            sourceProtocolId: UUID(),
            sideEffectKey: nil,
            in: []
        )
        guard let relocation = result.first else { return XCTFail("Expected one relocation") }
        if case .discard = relocation.recommended {
            XCTFail("recommended must not default to .discard when other options exist")
        }
    }

    // MARK: - proposedPeptides

    func test_proposedPeptides_peptideMissingFromDatabase_isKeptNotRemoved() {
        let custom = peptide(abbr: "Custom-1")
        let bpc = peptide(abbr: "BPC")
        let original = [custom, bpc]
        let proposed = ProtocolAdjustmentEngine.proposedPeptides(
            original: original,
            selectedIds: Set(original.map(\.id)),
            database: [bpc]
        )
        XCTAssertEqual(proposed.map(\.id), [custom.id, bpc.id])
        XCTAssertTrue(ProtocolAdjustmentEngine.diff(original: original, proposed: proposed).removed.isEmpty)
    }

    func test_proposedPeptides_keepsUserOrderAndAppendsAdditions() {
        let tb = peptide(abbr: "TB")
        let bpc = peptide(abbr: "BPC")
        let ghk = peptide(abbr: "GHK")
        let proposed = ProtocolAdjustmentEngine.proposedPeptides(
            original: [tb, bpc],
            selectedIds: [tb.id, bpc.id, ghk.id],
            database: [bpc, ghk, tb]
        )
        XCTAssertEqual(proposed.map(\.abbreviation), ["TB", "BPC", "GHK"])
    }

    // MARK: - Spin-off (E126)

    private let stockholm: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }()

    private func day(_ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        stockholm.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Week 7 of an 8-week cycle with a 4-week wash-out, dosing TB-500
    /// every third day from the protocol's start.
    private func weekSevenSource(with tb: Peptide, bpc: Peptide) -> PeptideProtocol {
        PeptideProtocol(
            id: UUID(),
            name: "Recovery",
            peptides: [bpc, tb],
            schedule: ProtocolSchedule(daysOfWeek: [], timesPerDay: 1, preferredTimes: ["8:00 AM"], intervalDays: 3),
            peptideDoses: [tb.id: "2 mg", bpc.id: "250 mcg"],
            cycleLengthWeeks: 8,
            washoutWeeks: 4,
            startDate: day(9, 1, hour: 9, minute: 15),
            status: .active,
            notes: ""
        )
    }

    func test_spinOff_startsAtStartOfToday_withoutPastMissedDoses() {
        let tb = peptide(abbr: "TB-500")
        let source = weekSevenSource(with: tb, bpc: peptide(abbr: "BPC-157"))
        let now = day(10, 16, hour: 15, minute: 42)

        let solo = ProtocolAdjustmentEngine.spinOff(tb, from: source, now: now, calendar: stockholm)

        XCTAssertEqual(solo.startDate, day(10, 16))
        XCTAssertEqual(solo.peptides.map(\.id), [tb.id])
        XCTAssertEqual(solo.peptideDoses, [tb.id: "2 mg"])
        XCTAssertEqual(solo.cycleLengthWeeks, 8)
        XCTAssertEqual(solo.washoutWeeks, 4)
        XCTAssertEqual(solo.adherenceCounts(entries: [], days: 30, now: now, calendar: stockholm).due, 0,
                       "Nothing before the spin-off may read as a missed dose")
    }

    func test_spinOff_everyThirdDay_keepsTheSourceDosingDays() {
        let tb = peptide(abbr: "TB-500")
        let source = weekSevenSource(with: tb, bpc: peptide(abbr: "BPC-157"))
        let now = day(10, 16, hour: 15)

        let solo = ProtocolAdjustmentEngine.spinOff(tb, from: source, now: now, calendar: stockholm)

        XCTAssertEqual(solo.schedule.intervalAnchor, day(9, 1))
        for offset in 0..<9 {
            let date = stockholm.date(byAdding: .day, value: offset, to: day(10, 16))!
            XCTAssertEqual(
                solo.schedule.isActive(on: date, protocolStart: solo.startDate, calendar: stockholm),
                source.schedule.isActive(on: date, protocolStart: source.startDate, calendar: stockholm),
                "Day +\(offset)"
            )
        }
    }
}
