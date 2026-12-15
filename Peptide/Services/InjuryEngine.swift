import Foundation

/// Training around an injury the user placed on the body, as Bevel's
/// "Injured" status does: the day stays a training day, and the muscles
/// the injured part moves rest in Today's plan and the session builder
/// until a week after the pause ends, when the return ramp takes over.
/// Pure, so every rule is pinned by a test.
enum InjuryEngine {

    typealias Target = SessionBuilderEngine.Target

    /// The injured area keeps resting this long after the pause ends: the
    /// first sessions back shouldn't load it at once.
    static let carryOverDays = 7

    /// The muscles an area moves. A sore shoulder takes pressing and
    /// pulling with it; a knee or hip takes the legs.
    static func targets(of area: RoutinePause.InjuryArea) -> Set<Target> {
        switch area {
        case .shoulder: [.shoulders, .rearDelts, .chest, .traps]
        case .armWrist: [.biceps, .triceps, .forearms]
        case .back: [.back, .lowerBack, .traps]
        case .hipKnee: [.quads, .hamstrings, .glutes, .adductors]
        case .ankle: [.calves]
        }
    }

    /// The area still kept out of training at `now`: during an injury
    /// pause and for `carryOverDays` after it ends.
    static func restingArea(_ pause: RoutinePause?, now: Date, calendar: Calendar) -> RoutinePause.InjuryArea? {
        guard let pause, pause.reason == .injured, let area = pause.area, pause.start <= now else { return nil }
        let back = calendar.startOfDay(for: pause.resumeAt)
        guard let until = calendar.date(byAdding: .day, value: carryOverDays, to: back), now < until else { return nil }
        return area
    }

    static func restingTargets(_ pause: RoutinePause?, now: Date, calendar: Calendar) -> Set<Target> {
        restingArea(pause, now: now, calendar: calendar).map(targets(of:)) ?? []
    }

    /// An injury placed on one area pauses reminders but not training:
    /// the rest of the body still trains.
    static func trainsAround(_ pause: RoutinePause?) -> Bool {
        pause?.reason == .injured && pause?.area != nil
    }

    /// `recovery` with every head of `resting` at zero, so the builder's
    /// body map shows it resting and no plan picks it.
    static func applying(
        _ resting: Set<Target>,
        to recovery: [AnatomicalMuscle: MuscleRecoveryEngine.Recovery]
    ) -> [AnatomicalMuscle: MuscleRecoveryEngine.Recovery] {
        guard !resting.isEmpty else { return recovery }
        var result = recovery
        for head in AnatomicalMuscle.allCases where resting.contains(Target(head)) {
            result[head] = MuscleRecoveryEngine.Recovery(fraction: 0, lastTrained: recovery[head]?.lastTrained)
        }
        return result
    }

    /// True when a routine leans on the resting area, so Today offers a
    /// plan around the injury instead.
    static func routineHitsInjury(trains: Set<Target>, resting: Set<Target>) -> Bool {
        !trains.isDisjoint(with: resting)
    }
}
