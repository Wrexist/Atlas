import Foundation

/// Pre-import snapshot store. Plan E's rollback layer — before
/// `BackupImportService.apply` mutates anything, the current state
/// is serialised to a timestamped JSON file under the system Caches
/// directory. If the import goes wrong, the user can pick that
/// snapshot from the restore sheet's safety-copy list and restore it
/// just like a regular backup.
///
/// Snapshots live in `Caches/` so the OS can evict under storage
/// pressure without losing user data — these are recovery
/// artifacts, not the canonical store. They're also excluded from
/// iCloud Backup (same pattern as widget/watch caches) so they
/// don't waste user quota.
///
/// Retention: oldest snapshots are pruned to `maxSnapshots` on every
/// write. 5 days is enough for a user to realise an import was a
/// mistake without letting the snapshot pile grow indefinitely.
@MainActor
enum BackupSnapshotService {

    static let maxSnapshots: Int = 5
    private static let fileNamePrefix = "atlas-pre-restore-"
    private static let fileExtension = "json"

    struct Info: Identifiable, Equatable, Sendable {
        let id: String
        let url: URL
        let createdAt: Date
        let sizeBytes: Int
    }

    // MARK: - Write

    /// Serialises the current state and writes to a new snapshot
    /// file. Returns the URL on success, nil on failure (no-op for
    /// the import path — a failed snapshot shouldn't block the
    /// import, just remove the safety net).
    ///
    /// The stores are read here on the main actor; the encode and write
    /// run detached, as the daily restore point does, so years of
    /// history don't freeze the restore screen.
    ///
    /// `now` names the file and stamps the backup. File names have
    /// one-second resolution, so tests inject distinct instants rather
    /// than sleeping between writes.
    @discardableResult
    static func snapshotCurrentState(dataStore: DataStore, now: Date = Date()) async -> URL? {
        guard let directory = snapshotDirectory() else { return nil }

        let timestamp = Int(now.timeIntervalSince1970)
        let url = directory.appendingPathComponent(
            "\(fileNamePrefix)\(timestamp).\(fileExtension)"
        )

        // The full v2 shape: a Replace import can delete training rows
        // the backup didn't carry, so the safety net must capture them.
        let service = ExportService.shared
        let backup = AppBackup.current(from: dataStore, exportDate: now)
        let written = await Task.detached(priority: .userInitiated) {
            guard let data = service.encodeFullBackup(backup) else { return false }
            return write(data, to: url)
        }.value
        guard written else { return nil }
        prune()
        return url
    }

    /// Complete protection: a snapshot is a full copy of the user's
    /// data, and it is only ever written and read from the foreground
    /// import / restore UI — never by a widget or a background task — so
    /// it has no reason to be readable while the device is locked.
    nonisolated private static func write(_ data: Data, to url: URL) -> Bool {
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            PersistenceService.excludeFromBackup(url)
            return true
        } catch {
            AppLog.persistence.error(
                "BackupSnapshot write failed: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
    }

    // MARK: - List + read

    static func availableSnapshots() -> [Info] {
        guard let directory = snapshotDirectory() else { return [] }
        let fm = FileManager.default
        let contents = (try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        )) ?? []
        return contents
            .filter { $0.lastPathComponent.hasPrefix(fileNamePrefix) }
            .compactMap { url -> Info? in
                let values = try? url.resourceValues(forKeys: [
                    .contentModificationDateKey, .fileSizeKey,
                ])
                let date = values?.contentModificationDate ?? .distantPast
                let size = values?.fileSize ?? 0
                return Info(
                    id: url.lastPathComponent,
                    url: url,
                    createdAt: date,
                    sizeBytes: size
                )
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Reads the snapshot bytes for re-import. Used by the restore
    /// sheet's "Restore a safety copy" list — the rollback path just
    /// feeds these bytes back through `BackupImportService.validate`
    /// and `apply`, like a picked file. Nonisolated so the read runs off
    /// the main actor.
    nonisolated static func read(_ info: Info) throws -> Data {
        try Data(contentsOf: info.url)
    }

    // MARK: - Prune

    private static func prune() {
        let infos = availableSnapshots()
        guard infos.count > maxSnapshots else { return }
        let fm = FileManager.default
        for info in infos.dropFirst(maxSnapshots) {
            try? fm.removeItem(at: info.url)
        }
    }

    // MARK: - Erase

    /// Removes every snapshot. "Delete all data" / account-deletion path —
    /// a snapshot is a full copy of the user's data and must not outlive
    /// an erase.
    static func deleteAll() {
        guard let directory = snapshotDirectory() else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Paths

    /// Tests point this somewhere unwritable to exercise a failed write.
    static var directoryOverrideForTesting: URL?

    private static func snapshotDirectory() -> URL? {
        let fm = FileManager.default
        if let directoryOverrideForTesting { return directoryOverrideForTesting }
        guard let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("PeptideBackupSnapshots", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }
}
