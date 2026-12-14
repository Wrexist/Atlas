import Foundation

/// The hold timer's clock, read off the moment Start was tapped: a short
/// get-ready count to get onto the bar, then the hold counting up from
/// zero, and the cues that let someone under a lever follow it without
/// looking at the screen.
enum HoldTimerEngine {
    /// Seconds from tapping Start to the hold clock starting.
    static let getReadySeconds = 5
    /// How long before the target the warning tap lands.
    static let warningSeconds = 3

    enum Phase: Equatable {
        /// Whole seconds until the hold starts, from 5 down to 1.
        case getReady(remaining: Int)
        /// Whole seconds held, from 0.
        case holding(seconds: Int)
    }

    struct Cue: Equatable {
        enum Kind: Equatable {
            /// One get-ready second has gone.
            case tick
            /// The hold clock starts.
            case go
            /// A few seconds left to the target.
            case warning
            /// The target is reached.
            case target
        }

        let kind: Kind
        /// Seconds after Start was tapped.
        let offset: TimeInterval
    }

    static func phase(tappedAt start: Date, now: Date) -> Phase {
        let sinceTap = max(0, now.timeIntervalSince(start))
        let ready = Double(getReadySeconds)
        guard sinceTap >= ready else {
            return .getReady(remaining: getReadySeconds - Int(sinceTap))
        }
        let held = min(sinceTap - ready, Double(SetEntryLimits.holdSeconds.upperBound))
        return .holding(seconds: Int(held))
    }

    /// Every cue of a hold, in order. The tap on Start is the first
    /// get-ready second's cue, so the ticks start one second in. The
    /// warning only comes on a hold long enough that it can't be taken
    /// for the start.
    static func cues(targetSeconds: Int) -> [Cue] {
        let ready = Double(getReadySeconds)
        var cues = (1..<getReadySeconds).map { Cue(kind: .tick, offset: Double($0)) }
        cues.append(Cue(kind: .go, offset: ready))
        guard targetSeconds > 0 else { return cues }
        if targetSeconds > 2 * warningSeconds {
            cues.append(Cue(kind: .warning, offset: ready + Double(targetSeconds - warningSeconds)))
        }
        cues.append(Cue(kind: .target, offset: ready + Double(targetSeconds)))
        return cues
    }
}
