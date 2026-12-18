import Foundation

/// Motion recordings the Watch sends after a workout with "Record reps"
/// on: raw device motion, AirPods head motion and a line per logged set.
/// Kept on this phone, out of backups, until shared for tuning a rep
/// counter.
enum RepRecordingStore {
    /// `RepSensing.transferKind` on the Watch.
    static let transferKind = "repRecording"

    static var directory: URL? {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("RepRecordings", isDirectory: true)
    }

    /// Moves a received file in. Must run before the WatchConnectivity
    /// callback returns, since the system deletes the file after it.
    static func adopt(_ url: URL, metadata: [String: Any]?) {
        guard metadata?["kind"] as? String == transferKind, let directory else { return }
        let manager = FileManager.default
        let sent = (metadata?["name"] as? String).map { ($0 as NSString).lastPathComponent }
        let name = sent.flatMap { $0.hasPrefix("reps-") ? $0 : nil } ?? url.lastPathComponent
        let destination = directory.appendingPathComponent(name)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var folder = directory
            try? folder.setResourceValues(values)
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
            try manager.moveItem(at: url, to: destination)
        } catch {
            AppLog.watch.error("RepRecordingStore: could not keep \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Every recording file, oldest first.
    static func files() -> [URL] {
        guard let directory,
              let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return [] }
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Workouts recorded: one events file per workout.
    static func workoutCount(in files: [URL]) -> Int {
        files.filter { $0.lastPathComponent.hasSuffix("-events.jsonl") }.count
    }

    static func totalBytes(of files: [URL]) -> Int {
        files.reduce(0) { total, url in
            total + ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    static func deleteAll() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
    }
}
