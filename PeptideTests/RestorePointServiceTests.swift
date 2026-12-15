import CloudKit
import XCTest
@testable import Peptide

@MainActor
final class RestorePointServiceTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        try await super.setUp()
        SwiftDataRepository.shared.configureForTesting()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RestorePointServiceTests-\(UUID().uuidString)", isDirectory: true)
        RestorePointService.directoryOverrideForTesting = directory
    }

    override func tearDown() async throws {
        RestorePointService.deleteAll()
        RestorePointService.directoryOverrideForTesting = nil
        try await super.tearDown()
    }

    func test_writeIfDue_noPointYet_writesARestorableBackup() async throws {
        let store = DataStore(seedSampleData: false)
        store.profile.name = "Isac"

        await RestorePointService.writeIfDue(dataStore: store)

        let point = try XCTUnwrap(RestorePointService.restorePoints().first)
        let (backup, _) = try BackupImportService.validate(BackupSnapshotService.read(point))
        XCTAssertEqual(backup.profile.name, "Isac")
    }

    func test_writeIfDue_restoredIntoFreshStore_bringsBackTheData() async throws {
        let source = DataStore(seedSampleData: false)
        source.profile.name = "Isac"
        source.profile.minimumDay = MinimumDay(parts: [.logFood, .checkIn], metDayKeys: ["20261201", "20261202"])
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Recovery",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: [1, 2, 3, 4, 5, 6, 7], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 8,
            startDate: Date(),
            status: .active,
            notes: ""
        )
        source.addProtocol(proto)
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let fast = FastSession(startedAt: start, endedAt: start.addingTimeInterval(16 * 3600), targetHours: 16, plan: .sixteen)
        SwiftDataRepository.shared.upsertFast(fast)
        let entryIDs = Set(source.entries.map(\.id))
        XCTAssertFalse(entryIDs.isEmpty)

        await RestorePointService.writeIfDue(dataStore: source)
        let point = try XCTUnwrap(RestorePointService.restorePoints().first)
        let (backup, _) = try BackupImportService.validate(BackupSnapshotService.read(point))
        SwiftDataRepository.shared.configureForTesting()
        let restored = DataStore(seedSampleData: false)
        try await BackupImportService.apply(backup, strategy: .replace, into: restored)

        XCTAssertEqual(restored.profile.name, "Isac")
        XCTAssertEqual(restored.minimumDay.metDayKeys, ["20261201", "20261202"])
        XCTAssertEqual(restored.protocols.map(\.id), [proto.id])
        XCTAssertEqual(restored.protocols.first?.peptides.map(\.id), [MockPeptides.bpc157.id])
        XCTAssertEqual(Set(restored.entries.map(\.id)), entryIDs)
        XCTAssertEqual(SwiftDataRepository.shared.loadFasts().map(\.id), [fast.id])
    }

    func test_writeIfDue_pointFromAnHourAgo_writesNothing() async {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        await RestorePointService.writeIfDue(dataStore: store, now: now.addingTimeInterval(-3600))

        await RestorePointService.writeIfDue(dataStore: store, now: now)

        XCTAssertEqual(RestorePointService.restorePoints().count, 1)
    }

    func test_writeIfDue_ephemeralStore_writesNothing() async {
        let store = DataStore(seedSampleData: false)
        store.isEphemeral = true

        await RestorePointService.writeIfDue(dataStore: store)

        XCTAssertTrue(RestorePointService.restorePoints().isEmpty)
    }

    func test_writeIfDue_storeHeldForAccountChange_writesNothing() async {
        let repo = SwiftDataRepository.shared
        defer { repo.configureForTesting() }
        repo.useCloudAccountForTesting(FakeCloudAccount(recordName: "account-a")) { "drive-token" as NSString }
        await repo.refreshCloudAccount()
        repo.saveProfile(.fresh)
        repo.useCloudAccountForTesting(FakeCloudAccount(recordName: "account-b")) { "drive-token" as NSString }
        await repo.refreshCloudAccount()
        XCTAssertTrue(repo.isAwaitingAccountDecision)
        let store = DataStore(seedSampleData: false)

        await RestorePointService.writeIfDue(dataStore: store)

        XCTAssertTrue(RestorePointService.restorePoints().isEmpty)
    }

    func test_writeIfDue_manyDays_prunesToTheRetentionLimit() async {
        let store = DataStore(seedSampleData: false)
        let start = Date()
        for day in (0..<30).reversed() {
            await RestorePointService.writeIfDue(dataStore: store, now: start.addingTimeInterval(-Double(day) * 86_400))
        }

        let points = RestorePointService.restorePoints()
        XCTAssertLessThanOrEqual(points.count, RestorePointEngine.dailyPointsKept + RestorePointEngine.weeklyPointsKept)
        XCTAssertEqual(points.first?.createdAt.timeIntervalSince1970.rounded(.down), start.timeIntervalSince1970.rounded(.down))
    }

    func test_writeIfDue_pointDatedInTheFuture_isIgnoredAndPruned() async {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        await RestorePointService.writeIfDue(dataStore: store, now: now.addingTimeInterval(3 * 86_400))

        await RestorePointService.writeIfDue(dataStore: store, now: now)

        let points = RestorePointService.restorePoints()
        XCTAssertEqual(points.count, 1)
        XCTAssertLessThanOrEqual(points.first?.createdAt ?? .distantFuture, now)
    }

    func test_writeIfDue_excludesThePointFromICloudBackup() async throws {
        let store = DataStore(seedSampleData: false)

        await RestorePointService.writeIfDue(dataStore: store)

        let point = try XCTUnwrap(RestorePointService.restorePoints().first)
        let values = try point.url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func test_createdAt_readsTheTimeFromTheFileName() {
        XCTAssertEqual(
            RestorePointService.createdAt(fromFileName: "atlas-restore-point-1796126400.json"),
            Date(timeIntervalSince1970: 1_796_126_400)
        )
        XCTAssertNil(RestorePointService.createdAt(fromFileName: "notes.json"))
    }

    private struct FakeCloudAccount: CloudAccountProviding {
        let recordName: String

        func accountStatus() async throws -> CKAccountStatus { .available }
        func userRecordName() async throws -> String { recordName }
    }
}
