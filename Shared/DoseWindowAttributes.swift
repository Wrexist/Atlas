import Foundation

#if canImport(ActivityKit)
import ActivityKit

/// ActivityAttributes describing the lock-screen + Dynamic Island dose
/// window for one dose slot: every peptide a protocol doses at the same
/// minute, the way one dose reminder covers them, so three peptides at
/// 08:00 raise one card rather than three. Lives in /Shared so both the
/// app target (which starts and updates the activity) and the widget
/// extension (which renders it) see the same struct.
///
/// `staticAttributes` carries everything that doesn't change for the
/// lifetime of one dose window — the peptide name, dose string, and
/// the window bounds used by the progress ring. The `ContentState`
/// carries everything the system pushes updates for — the completion
/// flag + the optional logged-at timestamp — so widgets can tween the
/// countdown and ring without the app having to push every second.
@available(iOS 16.1, *)
struct DoseWindowAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Wall-clock time the dose was scheduled for. The widget
        /// renders `Text(timerInterval:)` and the ring against this
        /// without needing per-second push updates.
        public var doseTime: Date
        /// Earliest wall-clock the window opens — the progress ring's
        /// 0% anchor. Defaults on the app side to `doseTime - 30min`
        /// so the arc fills smoothly as the dose approaches.
        public var windowStart: Date
        /// True once the user marks the dose taken. Flips the live
        /// activity into a brief "Logged" confirmation before the
        /// parent app ends it.
        public var completed: Bool
        /// When the user logged the dose. Nil while the dose is still
        /// pending; set by `markCompleted` so the widget can show a
        /// "Logged at 8:14 AM" subtitle.
        public var loggedAt: Date?

        public init(
            doseTime: Date,
            windowStart: Date,
            completed: Bool,
            loggedAt: Date? = nil
        ) {
            self.doseTime = doseTime
            self.windowStart = windowStart
            self.completed = completed
            self.loggedAt = loggedAt
        }
    }

    /// The slot's `ProtocolEntry` ids, in display order. Used by
    /// `DoseLiveActivityService` to match active activities back to
    /// the entries the app's UI is mutating, by the Log button to log
    /// the whole slot, and by a tap on a one-dose card to open that
    /// dose's logging sheet.
    public let entryIds: [UUID]
    /// Display label, e.g. "BPC-157", or "BPC-157 · TB-500 · GHK-Cu"
    /// for a slot of several.
    public let peptideAbbreviation: String
    /// Full peptide name, e.g. "Body Protection Compound", for a slot
    /// of one; the abbreviation line for a slot of several. Used by the
    /// lock screen, which has room for the longer form.
    public let peptideName: String
    /// Dose string, e.g. "250 mcg", or each dose joined in display
    /// order — pre-formatted in the app so the widget doesn't need any
    /// model dependencies.
    public let doseDisplay: String
    /// Hex string of the compound's vial palette so the widget can
    /// tint without depending on `VialPalette` (which lives in the
    /// app target).
    public let tintHex: UInt

    public init(
        entryIds: [UUID],
        peptideAbbreviation: String,
        peptideName: String,
        doseDisplay: String,
        tintHex: UInt
    ) {
        self.entryIds = entryIds
        self.peptideAbbreviation = peptideAbbreviation
        self.peptideName = peptideName
        self.doseDisplay = doseDisplay
        self.tintHex = tintHex
    }

    private enum CodingKeys: String, CodingKey {
        case entryIds, peptideAbbreviation, peptideName, doseDisplay, tintHex
        /// The single id an activity started by an earlier build carries.
        case entryId
    }

    /// An activity still open from before the update carries `entryId`
    /// alone. Read as a slot of one, so the app can still match and end
    /// it instead of leaving an undecodable card up.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entryIds = try container.decodeIfPresent([UUID].self, forKey: .entryIds)
            ?? [container.decode(UUID.self, forKey: .entryId)]
        peptideAbbreviation = try container.decode(String.self, forKey: .peptideAbbreviation)
        peptideName = try container.decode(String.self, forKey: .peptideName)
        doseDisplay = try container.decode(String.self, forKey: .doseDisplay)
        tintHex = try container.decode(UInt.self, forKey: .tintHex)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(entryIds, forKey: .entryIds)
        try container.encode(peptideAbbreviation, forKey: .peptideAbbreviation)
        try container.encode(peptideName, forKey: .peptideName)
        try container.encode(doseDisplay, forKey: .doseDisplay)
        try container.encode(tintHex, forKey: .tintHex)
    }
}

// MARK: - Status state machine

@available(iOS 16.1, *)
extension DoseWindowAttributes.ContentState {

    /// Derived status the widget renders. Computed from `doseTime`,
    /// `completed`, and the current wall-clock — keeping the math in
    /// the shared layer means the lock screen and the expanded
    /// Dynamic Island read the same enum without duplicating
    /// time-offset thresholds.
    ///
    /// Access level: internal. `/Shared` is compiled into both the
    /// app and the widget-extension targets, so every member here
    /// only needs to be reachable within each compiled module —
    /// `public` would be vestigial and the compiler caps it at the
    /// (internal) enclosing struct anyway.
    enum Status: Equatable {
        /// More than 5 minutes before `doseTime`. Carries the
        /// rounded minute count so the widget can render "in 12 min"
        /// without re-doing the math.
        case upcoming(minutesUntil: Int)
        /// Within ±5 minutes of `doseTime`. The "take it now" beat —
        /// the live activity flips to its primary action state.
        case dueNow
        /// More than 5 minutes past `doseTime`. Carries the rounded
        /// minute count of how late the user is so the widget can
        /// render "8 min late".
        case late(minutes: Int)
        /// User has marked the dose taken. Terminal state — the
        /// service will dismiss the activity a few seconds after.
        case completed
    }

    /// Window after which a dose flips from "due now" into "late".
    /// 5 minutes is wide enough to catch the natural "I'll do it in
    /// a moment" pause without showing a red badge the second the
    /// scheduled time hits.
    static let dueNowToleranceMinutes: Int = 5

    /// How long after `doseTime` the window stays open. Past it the
    /// app ends the activity for an unlogged dose the next time it runs:
    /// on launch or foreground, or from the background refresh
    /// `DoseLiveActivityService` schedules for the window's close, which
    /// iOS runs at its own discretion.
    static let windowCloseMinutes: Int = 90

    /// How long the "Logged" badge stays up before the activity
    /// dismisses itself, whichever process ends it.
    static let loggedBadgeSeconds: TimeInterval = 4

    /// When the activity's content goes stale: just past the due-now
    /// tolerance. A Live Activity only redraws on a push or at its
    /// stale date, and status is read from the clock at draw time, so
    /// this redraw is what moves a suspended app's activity into
    /// `.late`. It is the only redraw a suspended app gets, so an
    /// unlogged dose stays on Late until the app ends the activity
    /// (see `windowCloseMinutes`).
    var lateBoundary: Date {
        doseTime.addingTimeInterval(Double((Self.dueNowToleranceMinutes + 1) * 60))
    }

    /// Resolves the current status against `now`. Pure — same input
    /// always yields the same output so the widget renders are
    /// deterministic and unit-testable.
    func status(at now: Date = Date()) -> Status {
        if completed { return .completed }
        let delta = doseTime.timeIntervalSince(now)
        let minutes = Int((abs(delta) / 60).rounded())
        if delta > Double(Self.dueNowToleranceMinutes * 60) {
            return .upcoming(minutesUntil: minutes)
        }
        if delta < -Double(Self.dueNowToleranceMinutes * 60) {
            return .late(minutes: minutes)
        }
        return .dueNow
    }

    /// The active window as a range, for `ProgressView(timerInterval:)`
    /// rings that fill on their own between pushes. Lower bound clamped
    /// to `doseTime` because a `ClosedRange` with `lower > upper` traps.
    var windowInterval: ClosedRange<Date> {
        min(windowStart, doseTime)...doseTime
    }

    /// Countdown range for `Text(timerInterval:countsDown:)`, which stops
    /// at 0:00 at `doseTime` instead of counting back up. Starts at `now`
    /// (clamped) so the text shows the true time remaining even before
    /// `windowStart`.
    func countdownInterval(from now: Date = Date()) -> ClosedRange<Date> {
        min(now, doseTime)...doseTime
    }
}
#endif
