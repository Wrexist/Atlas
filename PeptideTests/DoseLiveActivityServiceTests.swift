import SwiftUI
import XCTest
@testable import Peptide

/// Pins the pure logic inside the Live Activity controller (audit
/// Phase 9): the active-window boundaries that decide when a dose
/// surfaces on the Lock Screen, and the Color → packed-RGB hex
/// round-trip the widget rebuilds its tint from. The ActivityKit
/// side effects (request/update/end) stay untested here — they
/// require system authorisation a unit host never has.
@MainActor
final class DoseLiveActivityServiceTests: XCTestCase {

    private let calendar = Calendar.current
    private let doseTime = Date()

    private func minutes(_ offset: Int) -> Date {
        calendar.date(byAdding: .minute, value: offset, to: doseTime)!
    }

    private func makeEntry(
        protocolId: UUID = UUID(),
        peptide: Peptide = MockPeptides.bpc157,
        dose: String = "250mcg",
        completed: Bool = false
    ) -> ProtocolEntry {
        ProtocolEntry(
            id: UUID(),
            protocolId: protocolId,
            peptide: peptide,
            date: doseTime,
            dose: dose,
            notes: "",
            completed: completed
        )
    }

    // MARK: - Active window (30 min lead → 90 min staleness)

    func test_isInActiveWindow_trueAtScheduledTime() {
        XCTAssertTrue(DoseLiveActivityService.isInActiveWindow(makeEntry(), at: doseTime))
    }

    func test_isInActiveWindow_inclusiveAtLeadBoundary() {
        XCTAssertTrue(DoseLiveActivityService.isInActiveWindow(makeEntry(), at: minutes(-30)))
        XCTAssertFalse(DoseLiveActivityService.isInActiveWindow(makeEntry(), at: minutes(-31)))
    }

    func test_isInActiveWindow_inclusiveAtStalenessBoundary() {
        XCTAssertTrue(DoseLiveActivityService.isInActiveWindow(makeEntry(), at: minutes(90)))
        XCTAssertFalse(DoseLiveActivityService.isInActiveWindow(makeEntry(), at: minutes(91)))
    }

    func test_isInActiveWindow_false_forCompletedEntries() {
        // A logged dose must never resurrect a Lock Screen banner,
        // even squarely inside the window.
        XCTAssertFalse(DoseLiveActivityService.isInActiveWindow(makeEntry(completed: true), at: doseTime))
    }

    // MARK: - Open activity still matches its slot

    private func attributes(for slot: [ProtocolEntry], dose: String? = nil) -> DoseWindowAttributes {
        let built = DoseLiveActivityService.attributes(for: slot, tintHex: 0)
        return DoseWindowAttributes(
            entryIds: built.entryIds,
            peptideAbbreviation: built.peptideAbbreviation,
            peptideName: built.peptideName,
            doseDisplay: dose ?? built.doseDisplay,
            tintHex: 0
        )
    }

    func test_attributesMatch_unchangedEntry_keepsActivity() {
        let entry = makeEntry()
        XCTAssertTrue(DoseLiveActivityService.attributesMatch(attributes(for: [entry]), [entry]))
    }

    func test_attributesMatch_editedDose_restartsActivity() {
        let entry = makeEntry()
        XCTAssertFalse(DoseLiveActivityService.attributesMatch(attributes(for: [entry], dose: "500mcg"), [entry]))
    }

    func test_attributesMatch_slotGainedAnEntry_restartsActivity() {
        let protocolId = UUID()
        let first = makeEntry(protocolId: protocolId, peptide: MockPeptides.bpc157)
        let second = makeEntry(protocolId: protocolId, peptide: MockPeptides.tb500)
        XCTAssertFalse(DoseLiveActivityService.attributesMatch(attributes(for: [first]), [first, second]))
    }

    // MARK: - One activity per dose slot

    /// Three peptides a protocol doses at the same minute raise one card,
    /// as they raise one reminder, not three.
    func test_openSlots_peptidesDosedAtTheSameMinute_formOneSlot() {
        let protocolId = UUID()
        let slot = [MockPeptides.bpc157, MockPeptides.tb500, MockPeptides.ghkCu]
            .map { makeEntry(protocolId: protocolId, peptide: $0) }

        let slots = DoseLiveActivityService.openSlots(in: slot, at: doseTime, calendar: calendar)

        XCTAssertEqual(slots.count, 1)
        XCTAssertEqual(Set(slots.first?.map(\.id) ?? []), Set(slot.map(\.id)))
    }

    func test_openSlots_differentProtocolsAtTheSameMinute_formSeparateSlots() {
        let entries = [makeEntry(protocolId: UUID()), makeEntry(protocolId: UUID())]
        XCTAssertEqual(DoseLiveActivityService.openSlots(in: entries, at: doseTime, calendar: calendar).count, 2)
    }

    /// Logging one dose of the slot in the app keeps it on the card, so
    /// the card isn't restarted for the rest, and the slot closes only
    /// once every dose in it is logged.
    func test_openSlots_oneDoseLogged_keepsItInTheSlotUntilAllAreLogged() {
        let protocolId = UUID()
        let logged = makeEntry(protocolId: protocolId, peptide: MockPeptides.bpc157, completed: true)
        let open = makeEntry(protocolId: protocolId, peptide: MockPeptides.tb500)

        XCTAssertEqual(DoseLiveActivityService.openSlots(in: [logged, open], at: doseTime, calendar: calendar).first?.count, 2)
        let allLogged = [logged, makeEntry(protocolId: protocolId, peptide: MockPeptides.tb500, completed: true)]
        XCTAssertTrue(DoseLiveActivityService.openSlots(in: allLogged, at: doseTime, calendar: calendar).isEmpty)
    }

    func test_attributesForSlot_severalDoses_joinsAbbreviationsAndDoses() throws {
        let protocolId = UUID()
        let slot = try XCTUnwrap(DoseLiveActivityService.openSlots(
            in: [makeEntry(protocolId: protocolId, peptide: MockPeptides.tb500, dose: "2mg"),
                 makeEntry(protocolId: protocolId, peptide: MockPeptides.bpc157, dose: "250mcg")],
            at: doseTime, calendar: calendar
        ).first)

        let attributes = DoseLiveActivityService.attributes(for: slot, tintHex: 0)

        let expectedLine = slot.map(\.peptide.abbreviation).joined(separator: " · ")
        XCTAssertEqual(attributes.peptideAbbreviation, expectedLine)
        XCTAssertEqual(attributes.peptideName, expectedLine)
        XCTAssertEqual(attributes.doseDisplay, slot.map(\.dose).joined(separator: " · "))
        XCTAssertEqual(attributes.entryIds, slot.map(\.id))
    }

    /// An activity started by an earlier build carries a single
    /// `entryId`; it must still decode so the app can match and end it.
    func test_decodeAttributes_legacySingleEntryId_readsAsSlotOfOne() throws {
        let id = UUID()
        let json = #"{"entryId":"\#(id.uuidString)","peptideAbbreviation":"BPC-157","peptideName":"BPC-157","doseDisplay":"250mcg","tintHex":0}"#
        let decoded = try JSONDecoder().decode(DoseWindowAttributes.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.entryIds, [id])
    }

    // MARK: - Color → packed RGB hex

    func test_hex_packsPrimariesAndExtremes() {
        XCTAssertEqual(DoseLiveActivityService.hex(of: Color(red: 1, green: 0, blue: 0)), 0xFF0000)
        XCTAssertEqual(DoseLiveActivityService.hex(of: Color(red: 0, green: 1, blue: 0)), 0x00FF00)
        XCTAssertEqual(DoseLiveActivityService.hex(of: Color(red: 0, green: 0, blue: 1)), 0x0000FF)
        XCTAssertEqual(DoseLiveActivityService.hex(of: Color(red: 1, green: 1, blue: 1)), 0xFFFFFF)
        XCTAssertEqual(DoseLiveActivityService.hex(of: Color(red: 0, green: 0, blue: 0)), 0x000000)
    }

    func test_hex_clampsOutOfRangeComponents() {
        // Extended-sRGB inputs outside 0...1 must clamp, not wrap —
        // a wrapped byte would tint the widget a wildly wrong color.
        XCTAssertEqual(DoseLiveActivityService.hex(of: Color(red: 1.5, green: -0.2, blue: 0)), 0xFF0000)
    }
}
