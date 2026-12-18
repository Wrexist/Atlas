import CoreMotion
import Foundation

/// Writes one workout's raw motion to disk so a rep counter can later be
/// tuned against real sets: the Watch's own device motion at 50 Hz, the
/// head motion of AirPods connected to the Watch when there are any, and
/// one event line per logged set as the answer key. Nothing here counts
/// reps.
///
/// Sensor callbacks and file writes share one serial queue, so the
/// buffers and handles are only touched there.
final class RepRecorder: @unchecked Sendable {
    struct Files: Sendable {
        let watch: URL
        let airpods: URL
        let events: URL

        var all: [URL] { [watch, airpods, events] }
    }

    static let sampleRate: Double = 50

    static var directory: URL {
        URL.documentsDirectory.appending(path: "rep-recordings", directoryHint: .isDirectory)
    }

    let files: Files

    /// Fires once, on the main actor, when the first AirPods sample lands.
    var onFirstAirPodsSample: (@MainActor @Sendable () -> Void)?

    private static let header = "t,ax,ay,az,rx,ry,rz,gx,gy,gz,qw,qx,qy,qz\n"
    private static let flushInterval: TimeInterval = 2

    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private let motion = CMMotionManager()
    private let headphones = CMHeadphoneMotionManager()
    /// Wall-clock seconds minus uptime: sensor timestamps count from boot,
    /// the event log in Unix seconds, so both files share one clock.
    private let clockOffset: TimeInterval

    private var watchHandle: FileHandle?
    private var airpodsHandle: FileHandle?
    private var eventsHandle: FileHandle?
    private var watchBuffer = ""
    private var airpodsBuffer = ""
    private var airpodsSamples = 0
    private var lastFlush = Date()
    /// The last two minutes of raw acceleration (gravity included), for
    /// counting the set in progress.
    private var recent: [RepCountEngine.Sample] = []
    private static let recentSeconds: TimeInterval = 120

    /// Nil when the files can't be created, so a full disk skips the
    /// recording instead of failing mid-workout.
    init?(name: String) {
        let directory = Self.directory
        files = Files(
            watch: directory.appending(path: "\(name)-watch.csv"),
            airpods: directory.appending(path: "\(name)-airpods.csv"),
            events: directory.appending(path: "\(name)-events.jsonl")
        )
        clockOffset = Date().timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime
        let manager = FileManager.default
        guard (try? manager.createDirectory(at: directory, withIntermediateDirectories: true)) != nil else { return nil }
        for url in [files.watch, files.airpods] {
            guard manager.createFile(atPath: url.path(), contents: Data(Self.header.utf8)) else { return nil }
        }
        guard manager.createFile(atPath: files.events.path(), contents: nil),
              let watch = try? FileHandle(forWritingTo: files.watch),
              let airpods = try? FileHandle(forWritingTo: files.airpods),
              let events = try? FileHandle(forWritingTo: files.events)
        else { return nil }
        _ = try? watch.seekToEnd()
        _ = try? airpods.seekToEnd()
        watchHandle = watch
        airpodsHandle = airpods
        eventsHandle = events
    }

    func start() {
        if motion.isDeviceMotionAvailable {
            motion.deviceMotionUpdateInterval = 1 / Self.sampleRate
            motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] sample, _ in
                guard let self, let sample else { return }
                self.watchBuffer += self.row(sample)
                self.remember(sample)
                self.flushIfDue()
            }
        }
        if headphones.isDeviceMotionAvailable {
            headphones.startDeviceMotionUpdates(to: queue) { [weak self] sample, _ in
                guard let self, let sample else { return }
                self.airpodsBuffer += self.row(sample)
                self.airpodsSamples += 1
                if self.airpodsSamples == 1, let notify = self.onFirstAirPodsSample {
                    Task { @MainActor in notify() }
                }
                self.flushIfDue()
            }
        }
    }

    /// Appends one JSON line. `fields` must hold JSON-safe values only.
    func log(_ type: String, at date: Date = Date(), _ fields: [String: Any] = [:]) {
        var line = fields
        line["type"] = type
        line["t"] = date.timeIntervalSince1970
        guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        queue.addOperation { [weak self] in
            try? self?.eventsHandle?.write(contentsOf: data + Data("\n".utf8))
        }
    }

    /// Stops the sensors, writes what is buffered and closes the files.
    /// An AirPods file with no samples is deleted, since there is nothing
    /// in it to send.
    func stop(completion: @escaping @Sendable (Files) -> Void) {
        motion.stopDeviceMotionUpdates()
        headphones.stopDeviceMotionUpdates()
        queue.addOperation { [self] in
            flush()
            try? watchHandle?.close()
            try? airpodsHandle?.close()
            try? eventsHandle?.close()
            watchHandle = nil
            airpodsHandle = nil
            eventsHandle = nil
            if airpodsSamples == 0 {
                try? FileManager.default.removeItem(at: files.airpods)
            }
            completion(files)
        }
    }

    /// Counts the reps in the motion since `start` (Unix seconds) off the
    /// main thread, once the set looks finished. Nil mid-set, or when
    /// there is no clear rhythm to count.
    func countReps(since start: TimeInterval, completion: @escaping @Sendable (Int?) -> Void) {
        queue.addOperation { [self] in
            let window = recent.filter { $0.t >= start }
            completion(RepCountEngine.countAfterSet(window))
        }
    }

    private func remember(_ m: CMDeviceMotion) {
        let a = m.userAcceleration, g = m.gravity
        let t = m.timestamp + clockOffset
        recent.append(RepCountEngine.Sample(t: t, x: a.x + g.x, y: a.y + g.y, z: a.z + g.z))
        // Trimmed in chunks so the array isn't shifted on every sample.
        if let first = recent.first, t - first.t > Self.recentSeconds + 10 {
            recent.removeAll { t - $0.t > Self.recentSeconds }
        }
    }

    private func row(_ m: CMDeviceMotion) -> String {
        let a = m.userAcceleration, r = m.rotationRate, g = m.gravity, q = m.attitude.quaternion
        return String(
            format: "%.3f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.5f,%.5f,%.5f,%.5f\n",
            m.timestamp + clockOffset, a.x, a.y, a.z, r.x, r.y, r.z, g.x, g.y, g.z, q.w, q.x, q.y, q.z
        )
    }

    private func flushIfDue() {
        guard Date().timeIntervalSince(lastFlush) >= Self.flushInterval else { return }
        flush()
    }

    private func flush() {
        lastFlush = Date()
        if !watchBuffer.isEmpty {
            try? watchHandle?.write(contentsOf: Data(watchBuffer.utf8))
            watchBuffer = ""
        }
        if !airpodsBuffer.isEmpty {
            try? airpodsHandle?.write(contentsOf: Data(airpodsBuffer.utf8))
            airpodsBuffer = ""
        }
    }
}
