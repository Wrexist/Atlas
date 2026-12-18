import Combine
import Foundation
@preconcurrency import WatchConnectivity
import WatchKit

/// "Record reps": while a workout runs and the switch is on, keeps the app
/// awake with the screen off and records motion for every set, then sends
/// the files to the phone when the workout ends. Collects the data a rep
/// counter needs; it does not count yet.
///
/// The app stays awake through a physical-therapy extended runtime
/// session, which needs no HealthKit entitlement and leaves Health and the
/// rings as they were. It lasts up to an hour and can only start while the
/// app is frontmost, so it is restarted whenever the app comes back to the
/// front during the workout.
@MainActor
final class RepSensing: NSObject, ObservableObject {
    static let shared = RepSensing()

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            reconcile()
        }
    }
    /// The app is kept running with the screen off.
    @Published private(set) var isKeptAwake = false
    /// AirPods motion has arrived during this recording.
    @Published private(set) var hasAirPods = false

    nonisolated static let transferKind = "repRecording"
    private static let enabledKey = "repSensing.enabled"

    /// File names sort by start time and never collide within a second.
    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private var workout: WatchWorkoutSnapshot?
    private var recorder: RepRecorder?
    private var recordingSessionID: UUID?
    private var completedSetIDs: Set<UUID> = []
    private var runtime: WKExtendedRuntimeSession?
    private var observation: AnyCancellable?

    private override init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        super.init()
    }

    /// Follows the workout the Workout page shows, the phone's or the
    /// Watch's own. A publisher rather than a view's `onChange`, so set
    /// changes still land while the app runs with the screen off.
    func observe(_ workouts: AnyPublisher<WatchWorkoutSnapshot?, Never>) {
        observation = workouts
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] workout in
                MainActor.assumeIsolated { self?.update(workout) }
            }
    }

    /// The extended runtime session can only start while the app is
    /// frontmost, so each return to the front is a chance to restart it.
    func appDidBecomeActive() {
        reconcile()
    }

    /// Sends finished recordings the phone hasn't received yet. Files are
    /// deleted once a transfer succeeds (`WatchStore`'s delegate).
    func sendPendingRecordings() {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let inFlight = Set(session.outstandingFileTransfers.map(\.file.fileURL.lastPathComponent))
        let recording = Set(recorder?.files.all.map(\.lastPathComponent) ?? [])
        let files = (try? FileManager.default.contentsOfDirectory(at: RepRecorder.directory, includingPropertiesForKeys: nil)) ?? []
        for url in files where !inFlight.contains(url.lastPathComponent) && !recording.contains(url.lastPathComponent) {
            session.transferFile(url, metadata: ["kind": Self.transferKind, "name": url.lastPathComponent])
        }
    }

    // MARK: - Workout

    private func update(_ workout: WatchWorkoutSnapshot?) {
        if let recordingSessionID, workout?.sessionId != recordingSessionID {
            finishRecording()
        }
        self.workout = workout
        reconcile()
        logNewlyCompletedSets()
    }

    private func reconcile() {
        guard isEnabled, let workout else {
            finishRecording()
            endRuntime()
            return
        }
        if recorder == nil { startRecording(workout) }
        startRuntimeIfPossible()
    }

    private func startRecording(_ workout: WatchWorkoutSnapshot) {
        guard let recorder = RepRecorder(name: "reps-\(Self.stampFormatter.string(from: Date()))") else { return }
        recorder.onFirstAirPodsSample = { [weak self] in self?.hasAirPods = true }
        recorder.log("start", [
            "workout": workout.name,
            "sessionId": workout.sessionId.uuidString,
            "watchModel": WKInterfaceDevice.current().model,
            "wristLocation": WKInterfaceDevice.current().wristLocation == .left ? "left" : "right",
            "crownOrientation": WKInterfaceDevice.current().crownOrientation == .left ? "left" : "right",
        ])
        recorder.start()
        self.recorder = recorder
        recordingSessionID = workout.sessionId
        hasAirPods = false
        // Sets done before recording began have no motion to match.
        completedSetIDs = Set(workout.exercises.flatMap(\.sets).filter(\.completed).map(\.id))
    }

    private func finishRecording() {
        guard let recorder else { return }
        recorder.log("stop")
        recorder.stop { _ in
            Task { @MainActor in RepSensing.shared.sendPendingRecordings() }
        }
        self.recorder = nil
        recordingSessionID = nil
        completedSetIDs = []
        hasAirPods = false
    }

    /// One event per set that turned completed since the last snapshot,
    /// and one per set un-ticked, so an undo doesn't leave a false answer.
    private func logNewlyCompletedSets() {
        guard let recorder, let workout else { return }
        let now = Date()
        var stillCompleted: Set<UUID> = []
        for exercise in workout.exercises {
            for set in exercise.sets where set.completed {
                stillCompleted.insert(set.id)
                guard !completedSetIDs.contains(set.id) else { continue }
                var fields: [String: Any] = [
                    "exercise": exercise.name,
                    "setId": set.id.uuidString,
                    "setIndex": set.index,
                    "reps": set.reps,
                    "weightKg": set.weightKg,
                    "warmup": set.isWarmup,
                    "logsReps": set.logsReps,
                ]
                if let libraryID = exercise.libraryID { fields["exerciseId"] = libraryID }
                // The phone starts the rest when it files the set, so the
                // rest's start is when the set was logged, wherever it was tapped.
                if let rest = workout.rest, rest.sourceExerciseID == exercise.id {
                    fields["restStartedAt"] = rest.endsAt.addingTimeInterval(-rest.totalSeconds).timeIntervalSince1970
                }
                recorder.log("set", at: now, fields)
            }
        }
        for undone in completedSetIDs.subtracting(stillCompleted) {
            recorder.log("unset", at: now, ["setId": undone.uuidString])
        }
        completedSetIDs = stillCompleted
    }

    // MARK: - Runtime session

    private func startRuntimeIfPossible() {
        guard runtime == nil, WKApplication.shared().applicationState == .active else { return }
        let session = WKExtendedRuntimeSession()
        session.delegate = self
        session.start()
        runtime = session
    }

    private func endRuntime() {
        runtime?.invalidate()
        runtime = nil
        isKeptAwake = false
    }

    private func runtimeStarted(_ id: ObjectIdentifier) {
        guard runtime.map { ObjectIdentifier($0) } == id else { return }
        isKeptAwake = true
        recorder?.log("awakeStarted")
    }

    private func runtimeEnded(_ id: ObjectIdentifier, reason: String) {
        guard runtime.map { ObjectIdentifier($0) } == id else { return }
        recorder?.log("awakeEnded", ["reason": reason])
        runtime = nil
        isKeptAwake = false
    }
}

extension RepSensing: WKExtendedRuntimeSessionDelegate {
    nonisolated func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        let id = ObjectIdentifier(extendedRuntimeSession)
        Task { @MainActor in self.runtimeStarted(id) }
    }

    nonisolated func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        Task { @MainActor in self.recorder?.log("awakeExpiring") }
    }

    nonisolated func extendedRuntimeSession(
        _ extendedRuntimeSession: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
        error: Error?
    ) {
        let description = error.map { "\(reason.rawValue): \($0.localizedDescription)" } ?? "\(reason.rawValue)"
        let id = ObjectIdentifier(extendedRuntimeSession)
        Task { @MainActor in self.runtimeEnded(id, reason: description) }
    }
}
