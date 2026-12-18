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
    /// The reps counted so far for the set up next, while one is under way.
    @Published private(set) var counted: CountedSet?

    struct CountedSet: Equatable {
        let setID: UUID
        let reps: Int
    }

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
    /// Reps and load of each completed set as last logged, so a set fixed
    /// after it was ticked logs its corrected answer.
    private var loggedSets: [UUID: LoggedSet] = [:]
    /// Files of recordings still being flushed, kept out of a transfer.
    private var stoppingFiles: Set<String> = []
    /// Starts of the stay-awake session since the app last came to the
    /// front, so a session that keeps failing isn't retried on every push.
    private var runtimeAttempts = 0

    private struct LoggedSet: Equatable {
        let reps: Int
        let weightKg: Double
    }
    private var runtime: WKExtendedRuntimeSession?
    private var observation: AnyCancellable?
    private var countTimer: AnyCancellable?
    /// Where the set in progress starts: the last logged set, or the start
    /// of the recording. A rest that ended later moves it forward.
    private var windowStart = Date()
    private static let countInterval: TimeInterval = 2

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
        runtimeAttempts = 0
        reconcile()
    }

    /// Sends finished recordings the phone hasn't received yet. Files are
    /// deleted once a transfer succeeds (`WatchStore`'s delegate).
    func sendPendingRecordings() {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let inFlight = Set(session.outstandingFileTransfers.map(\.file.fileURL.lastPathComponent))
        let recording = Set(recorder?.files.all.map(\.lastPathComponent) ?? []).union(stoppingFiles)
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
        let name = "reps-\(Self.stampFormatter.string(from: Date()))-\(UUID().uuidString.prefix(4))"
        guard let recorder = RepRecorder(name: name) else { return }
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
        windowStart = Date()
        countTimer = Timer.publish(every: Self.countInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.recount() } }
        recordingSessionID = workout.sessionId
        hasAirPods = false
        // Sets done before recording began have no motion to match.
        loggedSets = Dictionary(uniqueKeysWithValues: workout.exercises.flatMap(\.sets).filter(\.completed).map {
            ($0.id, LoggedSet(reps: $0.reps, weightKg: $0.weightKg))
        })
    }

    private func finishRecording() {
        guard let recorder else { return }
        recorder.log("stop")
        let names = Set(recorder.files.all.map(\.lastPathComponent))
        stoppingFiles.formUnion(names)
        recorder.stop { _ in
            Task { @MainActor in
                RepSensing.shared.stoppingFiles.subtract(names)
                RepSensing.shared.sendPendingRecordings()
            }
        }
        self.recorder = nil
        recordingSessionID = nil
        loggedSets = [:]
        countTimer = nil
        counted = nil
        hasAirPods = false
    }

    /// One event per set that turned completed, one with the corrected
    /// values when a ticked set's reps or load is fixed, and one per set
    /// un-ticked, so the answer key ends up holding what was really done.
    private func logNewlyCompletedSets() {
        guard let recorder, let workout else { return }
        let now = Date()
        var current: [UUID: LoggedSet] = [:]
        for exercise in workout.exercises {
            for set in exercise.sets where set.completed {
                let values = LoggedSet(reps: set.reps, weightKg: set.weightKg)
                current[set.id] = values
                switch loggedSets[set.id] {
                case nil:
                    var line = fields(for: set, in: exercise, rest: workout.rest)
                    if let counted, counted.setID == set.id { line["countedReps"] = counted.reps }
                    recorder.log("set", at: now, line)
                    windowStart = now
                    counted = nil
                case let logged? where logged != values:
                    recorder.log("setEdited", at: now, ["setId": set.id.uuidString, "reps": set.reps, "weightKg": set.weightKg])
                default:
                    break
                }
            }
        }
        for undone in Set(loggedSets.keys).subtracting(current.keys) {
            recorder.log("unset", at: now, ["setId": undone.uuidString])
        }
        loggedSets = current
    }

    private func fields(
        for set: WatchWorkoutSnapshot.SetRow,
        in exercise: WatchWorkoutSnapshot.Exercise,
        rest: WatchWorkoutSnapshot.Rest?
    ) -> [String: Any] {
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
        // The phone starts the rest when it files the set, so a rest that
        // follows this set dates its logging, wherever it was tapped.
        if let rest, rest.sourceExerciseID == exercise.id {
            fields["restStartedAt"] = rest.endsAt.addingTimeInterval(-rest.totalSeconds).timeIntervalSince1970
            fields["restEndsAt"] = rest.endsAt.timeIntervalSince1970
        }
        return fields
    }

    // MARK: - Counting

    private func recount() {
        let now = Date()
        guard let recorder, let workout, !workout.isPaused, !workout.isResting(at: now),
              let next = workout.upNext, next.set.logsReps
        else {
            if counted != nil { counted = nil }
            return
        }
        // From the last logged set, not the rest's end: a set started
        // before the timer ran out still counts in full, and the engine
        // keeps only the longest stretch of movement.
        let setID = next.set.id
        recorder.countReps(since: windowStart.timeIntervalSince1970) { reps in
            Task { @MainActor in RepSensing.shared.adoptCount(reps, for: setID) }
        }
    }

    private func adoptCount(_ reps: Int?, for setID: UUID) {
        guard workout?.upNext?.set.id == setID else { return }
        let next = reps.map { CountedSet(setID: setID, reps: $0) }
        if next != counted { counted = next }
    }

    // MARK: - Runtime session

    private func startRuntimeIfPossible() {
        guard runtime == nil, runtimeAttempts < 3,
              WKApplication.shared().applicationState == .active else { return }
        runtimeAttempts += 1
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
