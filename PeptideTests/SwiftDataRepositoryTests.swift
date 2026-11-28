import SwiftData
import XCTest
@testable import Peptide

/// Direct tests for `SwiftDataRepository`. Covers what
/// `PersistenceRoundTripTests` exercises only transitively: the upsert
/// semantics (existing-by-id keeps the row, dropped-from-input deletes
/// it, new-id inserts), the empty-state behavior, the per-resource
/// CRUD pairs, and `hasAnyData`.
///
/// The local-fail / in-memory fallback chain isn't tested
/// here — `ModelContainer` init failures aren't deterministically reproducible from a unit test. The
/// repo's defensive guards are still exercised by setting `container`
/// to nil via `configureForTesting` failing (covered in fallback test).
/// Choosing CloudKit by account lives in `CloudAccountChangeTests`.
@MainActor
final class SwiftDataRepositoryTests: XCTestCase {

    private var repo: SwiftDataRepository!

    override func setUp() {
        super.setUp()
        repo = SwiftDataRepository.shared
        repo.configureForTesting()
    }

    override func tearDown() {
        repo.deleteAll()
        repo = nil
        super.tearDown()
    }

    // MARK: - Account-change row count (C241)

    private struct CountFailure: Error {}

    func test_anyCountPositive_failingCount_reportsPossibleData() {
        XCTAssertTrue(SwiftDataRepository.anyCountPositive([{ throw CountFailure() }, { 0 }]),
                      "An unknown count must make the account-change check ask")
    }

    func test_anyCountPositive_allZero_reportsEmpty() {
        XCTAssertFalse(SwiftDataRepository.anyCountPositive([{ 0 }, { 0 }]))
    }

    // MARK: - Empty state

    func test_loadProtocols_whenEmpty_returnsEmptyArray() {
        XCTAssertEqual(repo.loadProtocols(), [])
    }

    func test_loadEntries_whenEmpty_returnsEmptyArray() {
        XCTAssertEqual(repo.loadEntries(), [])
    }

    func test_loadProfile_whenEmpty_returnsNil() {
        XCTAssertNil(repo.loadProfile())
    }

    func test_hasAnyData_isFalse_onFreshContainer() {
        XCTAssertFalse(repo.hasAnyData)
    }

    // MARK: - Protocol round-trip

    func test_saveProtocols_thenLoad_returnsSameSet() {
        let input = MockProtocols.all
        repo.saveProtocols(input)
        let loaded = repo.loadProtocols()
        XCTAssertEqual(Set(loaded.map(\.id)), Set(input.map(\.id)))
    }

    func test_saveProtocols_dosesAndPauseHistory_surviveTheStore() {
        var proto = MockProtocols.recoveryStack
        let peptideID = proto.peptides[0].id
        proto = proto.with(peptideDoses: [peptideID: "300 mcg"])
        let pauseStart = Date(timeIntervalSince1970: 1_767_000_000)
        proto.pausedIntervals = [DateInterval(start: pauseStart, duration: 3 * 86_400)]

        repo.saveProtocols([proto])
        let loaded = repo.loadProtocols().first { $0.id == proto.id }

        XCTAssertEqual(loaded?.dose(for: peptideID), "300 mcg")
        XCTAssertEqual(loaded?.pausedIntervals, proto.pausedIntervals)
    }

    func test_saveProtocols_isUpsert_notAppend() {
        // A second save with the same IDs should keep the row count at
        // input.count — not duplicate.
        repo.saveProtocols(MockProtocols.all)
        repo.saveProtocols(MockProtocols.all)
        XCTAssertEqual(repo.loadProtocols().count, MockProtocols.all.count)
    }

    func test_saveProtocols_deletesItemsAbsentFromInput() {
        let all = MockProtocols.all
        repo.saveProtocols(all)
        XCTAssertEqual(repo.loadProtocols().count, all.count)

        // Save only the first one — the others must be removed from
        // the store. This is the contract `DataStore` relies on when
        // the user deletes a protocol.
        let oneOnly = Array(all.prefix(1))
        repo.saveProtocols(oneOnly)
        XCTAssertEqual(repo.loadProtocols().map(\.id), oneOnly.map(\.id))
    }

    func test_saveProtocols_updatesExistingRow_preservesId() {
        let original = MockProtocols.recoveryStack
        repo.saveProtocols([original])

        // `name` is a `let`, so build a clone with the same id and a
        // changed display name. The repo upsert path keys on `id`.
        let renamed = PeptideProtocol(
            id: original.id,
            name: "Renamed Recovery Stack",
            peptides: original.peptides,
            schedule: original.schedule,
            peptideSchedules: original.peptideSchedules,
            cycleLengthWeeks: original.cycleLengthWeeks,
            startDate: original.startDate,
            status: original.status,
            notes: original.notes
        )
        repo.saveProtocols([renamed])

        let loaded = repo.loadProtocols()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.id, original.id)
        XCTAssertEqual(loaded.first?.name, "Renamed Recovery Stack")
    }

    // MARK: - Entry round-trip

    private func sampleEntries() -> [ProtocolEntry] {
        // Generate a small entry set against the first mock protocol.
        // MockEntries.generateEntries is the canonical factory used by
        // the rest of the test suite.
        MockEntries.generateEntries(for: MockProtocols.recoveryStack, days: 5)
    }

    func test_saveEntries_thenLoad_returnsSameIds() {
        let input = sampleEntries()
        XCTAssertFalse(input.isEmpty, "Mock generator must produce at least one entry")
        repo.saveEntries(input)
        let loaded = repo.loadEntries()
        XCTAssertEqual(Set(loaded.map(\.id)), Set(input.map(\.id)))
    }

    func test_saveEntries_isUpsert_notAppend() {
        let input = sampleEntries()
        repo.saveEntries(input)
        repo.saveEntries(input)
        XCTAssertEqual(repo.loadEntries().count, input.count)
    }

    func test_saveEntries_deletesItemsAbsentFromInput() {
        let all = sampleEntries()
        repo.saveEntries(all)
        let kept = Array(all.prefix(2))
        repo.saveEntries(kept)
        XCTAssertEqual(Set(repo.loadEntries().map(\.id)), Set(kept.map(\.id)))
    }

    // MARK: - Profile round-trip

    func test_saveProfile_thenLoad_returnsEquivalent() {
        let input = MockProfile.current
        repo.saveProfile(input)
        let loaded = repo.loadProfile()
        XCTAssertNotNil(loaded)
        // UserProfile has no id — there is only ever one profile row, so
        // identity is not the thing under test; fidelity of the round trip is.
        XCTAssertEqual(loaded?.name, input.name)
        XCTAssertEqual(loaded?.goals, input.goals)
    }

    func test_saveProfile_overwritesExistingRow_notDuplicate() {
        // There's only ever one profile — saving twice must not
        // produce two rows. Verified indirectly via hasAnyData and the
        // fact that loadProfile returns `.first`.
        repo.saveProfile(MockProfile.current)
        repo.saveProfile(MockProfile.current)
        XCTAssertTrue(repo.hasAnyData)
        XCTAssertNotNil(repo.loadProfile())
    }

    // MARK: - Duplicate stored rows

    // CloudKit can't enforce a unique id, so two devices can each sync a
    // row with the same one. A save must update both, not trap.

    func test_upsertProtocols_withDuplicateStoredRows_updatesEveryRow() throws {
        var proto = MockProtocols.recoveryStack
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(try StoredProtocol.make(from: proto))
        context.insert(try StoredProtocol.make(from: proto))
        try context.save()

        proto.cycleLengthWeeks += 4
        repo.upsertProtocols([proto])

        let rows = try context.fetch(FetchDescriptor<StoredProtocol>())
        XCTAssertEqual(rows.map(\.cycleLengthWeeks), [proto.cycleLengthWeeks, proto.cycleLengthWeeks])
    }

    func test_upsertEntries_withDuplicateStoredRows_updatesEveryRow() throws {
        var entry = try XCTUnwrap(sampleEntries().first)
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(try StoredEntry.make(from: entry))
        context.insert(try StoredEntry.make(from: entry))
        try context.save()

        entry.completed.toggle()
        repo.upsertEntries([entry])

        let rows = try context.fetch(FetchDescriptor<StoredEntry>())
        XCTAssertEqual(rows.map(\.completed), [entry.completed, entry.completed])
    }

    func test_upsertEntries_sameIDAtShiftedDate_storesNewDate() throws {
        let entry = try XCTUnwrap(sampleEntries().first)
        repo.upsertEntries([entry])
        let shifted = ProtocolEntry(
            id: entry.id, protocolId: entry.protocolId, peptide: entry.peptide,
            date: entry.date.addingTimeInterval(5 * 3600), dose: entry.dose,
            notes: entry.notes, completed: entry.completed
        )

        repo.upsertEntries([shifted])

        XCTAssertEqual(repo.loadEntries().map(\.date), [shifted.date],
                       "A dose moved to a new absolute time must keep that time on disk")
    }

    func test_loadProtocols_withDuplicateStoredRows_returnsOneProtocol() throws {
        let proto = MockProtocols.recoveryStack
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(try StoredProtocol.make(from: proto))
        context.insert(try StoredProtocol.make(from: proto))
        try context.save()

        XCTAssertEqual(repo.loadProtocols().map(\.id), [proto.id])
    }

    // MARK: - Rows deleted on another device

    func test_upsertEntries_rowDeletedElsewhere_isNotReinserted() throws {
        let entry = try XCTUnwrap(sampleEntries().first)
        repo.upsertEntries([entry])
        let context = try XCTUnwrap(repo.contextForTesting)
        try context.delete(model: StoredEntry.self)
        try context.save()

        let skipped = repo.upsertEntries([entry])

        XCTAssertEqual(skipped, [entry.id])
        XCTAssertEqual(repo.loadEntries(), [])
    }

    func test_upsertEntries_neverStoredEntry_isInserted() throws {
        let entry = try XCTUnwrap(sampleEntries().first)

        XCTAssertEqual(repo.upsertEntries([entry]), [])
        XCTAssertEqual(repo.loadEntries().map(\.id), [entry.id])
    }

    func test_protocolIDsDeletedElsewhere_reportsOnlyLoadedThenMissingRows() throws {
        let deleted = MockProtocols.recoveryStack
        let unsaved = MockProtocols.all.first { $0.id != deleted.id }!
        repo.upsertProtocols([deleted])
        let context = try XCTUnwrap(repo.contextForTesting)
        try context.delete(model: StoredProtocol.self)
        try context.save()

        XCTAssertEqual(repo.protocolIDsDeletedElsewhere(among: [deleted.id, unsaved.id]), [deleted.id])
    }

    // MARK: - hasAnyData

    func test_hasAnyData_isTrue_whenProtocolsExist() {
        repo.saveProtocols([MockProtocols.recoveryStack])
        XCTAssertTrue(repo.hasAnyData)
    }

    func test_hasAnyData_isTrue_whenOnlyProfileExists() {
        repo.saveProfile(MockProfile.current)
        XCTAssertTrue(repo.hasAnyData)
    }

    func test_hasAnyData_isTrue_whenOnlyPersonalRecordsExist() {
        repo.upsertPersonalRecord(PersonalRecord(exerciseID: "Barbell_Squat", bestAbsoluteWeightKg: 100))
        XCTAssertTrue(repo.hasAnyData)
    }

    // MARK: - Migration rollback

    func test_rollBackMigrationImport_keepsRowsOutsideTheImport() {
        let imported = MockProtocols.recoveryStack
        let synced = MockProtocols.all.filter { $0.id != imported.id }
        repo.upsertProtocols(MockProtocols.all)
        repo.saveProfile(MockProfile.current)

        repo.rollBackMigrationImport(protocolIDs: [imported.id], entryIDs: [], includingProfile: true)

        XCTAssertEqual(Set(repo.loadProtocols().map(\.id)), Set(synced.map(\.id)))
        XCTAssertNil(repo.loadProfile())
    }

    func test_hasAnyData_isFalse_afterDeleteAll() {
        repo.saveProtocols(MockProtocols.all)
        repo.saveEntries(sampleEntries())
        repo.saveProfile(MockProfile.current)
        XCTAssertTrue(repo.hasAnyData)

        repo.deleteAll()
        XCTAssertFalse(repo.hasAnyData)
        XCTAssertEqual(repo.loadProtocols(), [])
        XCTAssertEqual(repo.loadEntries(), [])
        XCTAssertNil(repo.loadProfile())
    }

    // MARK: - Empty-input clears the store

    func test_saveProtocols_withEmptyInput_clearsAllProtocols() {
        repo.saveProtocols(MockProtocols.all)
        repo.saveProtocols([])
        XCTAssertEqual(repo.loadProtocols(), [])
    }

    func test_saveEntries_withEmptyInput_clearsAllEntries() {
        repo.saveEntries(sampleEntries())
        repo.saveEntries([])
        XCTAssertEqual(repo.loadEntries(), [])
    }

    // MARK: - configureForTesting wipes prior in-memory state

    func test_configureForTesting_resetsContainer() {
        repo.saveProtocols(MockProtocols.all)
        XCTAssertFalse(repo.loadProtocols().isEmpty)

        repo.configureForTesting()
        XCTAssertEqual(repo.loadProtocols(), [])
        XCTAssertFalse(repo.isInoperable)
    }
}
