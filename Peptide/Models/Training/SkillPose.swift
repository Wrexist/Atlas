import SwiftUI

/// A calisthenics ladder step drawn as a side-view figure: a root (the
/// hip) and the direction of every body segment, so two poses blend into
/// each other by blending numbers. Model space: standing height about 1,
/// y up, the figure faces +x, angles in degrees counter-clockwise from +x.
/// Near limbs are the ones on the viewer's side; far limbs draw behind.
struct SkillPose: Hashable, Sendable {
    var joints: Joints
    let props: [Prop]
    let primary: [Muscle]
    let secondary: [Muscle]
    /// A plate hanging from a dip belt: the loaded pull-up and dip steps.
    let carriesPlate: Bool
    /// A held position rather than a rep; the figure shows a small timer.
    let isHold: Bool

    /// Hanging from a bar: no floor, no contact shadow.
    var isHanging: Bool { props.contains(where: \.hangsFromCeiling) }

    /// Everything that moves, as named numbers. `values` lists them in
    /// order, and `vector` is that list as something SwiftUI interpolates.
    struct Joints: Hashable, Sendable {
        var rootX: Double
        var rootY: Double
        var torso: Double
        var neck: Double
        var nearUpperArm: Double
        var nearForearm: Double
        var nearHand: Double
        var farUpperArm: Double
        var farForearm: Double
        var farHand: Double
        var nearThigh: Double
        var nearShin: Double
        var nearFoot: Double
        var farThigh: Double
        var farShin: Double
        var farFoot: Double
        /// Foreshortening: a straddled leg or a sideways archer arm points
        /// partly at the viewer, so it draws shorter.
        var nearLegScale: Double
        var farLegScale: Double
        var farArmScale: Double
        /// The far hip drawn a little off the near one, so a straddle reads
        /// as two legs apart rather than one.
        var farHipX: Double
        var farHipY: Double
        /// The square of model space shown: its centre and side. Shared by
        /// every step of a ladder, so a strip's figures share one scale.
        var cameraX: Double
        var cameraY: Double
        var cameraSpan: Double

        static let count = 24

        /// Values in `vector` order. A list of the wrong length (an
        /// animation's zero) reads as all zeros past its end.
        init(_ values: [Double]) {
            func value(_ index: Int) -> Double {
                index < values.count ? values[index] : 0
            }
            rootX = value(0)
            rootY = value(1)
            torso = value(2)
            neck = value(3)
            nearUpperArm = value(4)
            nearForearm = value(5)
            nearHand = value(6)
            farUpperArm = value(7)
            farForearm = value(8)
            farHand = value(9)
            nearThigh = value(10)
            nearShin = value(11)
            nearFoot = value(12)
            farThigh = value(13)
            farShin = value(14)
            farFoot = value(15)
            nearLegScale = value(16)
            farLegScale = value(17)
            farArmScale = value(18)
            farHipX = value(19)
            farHipY = value(20)
            cameraX = value(21)
            cameraY = value(22)
            cameraSpan = value(23)
        }

        var values: [Double] {
            [rootX, rootY, torso, neck,
             nearUpperArm, nearForearm, nearHand,
             farUpperArm, farForearm, farHand,
             nearThigh, nearShin, nearFoot,
             farThigh, farShin, farFoot,
             nearLegScale, farLegScale, farArmScale, farHipX, farHipY,
             cameraX, cameraY, cameraSpan]
        }

        var vector: SkillPoseVector {
            get { SkillPoseVector(values: values) }
            set { self = Joints(newValue.values) }
        }
    }

    /// Equipment the figure works on, in model space (the floor is y 0).
    enum Prop: Hashable, Sendable {
        /// A bar across the frame at `height`, hung from the ceiling (a
        /// pull-up or lever bar) or stood on posts (a row station).
        case bar(from: Double, to: Double, height: Double, fromCeiling: Bool)
        /// Parallel bars: the posts stand behind the body, the near rail
        /// runs in front of it under the hands.
        case dipBars(from: Double, to: Double, height: Double)
        case parallettes(from: Double, to: Double, height: Double)
        case box(from: Double, to: Double, height: Double)
        /// A wall whose face is at `x`, standing to its left.
        case wall(x: Double)
        /// A pole beside the standing leg: in front of the far limbs, behind
        /// the body and the near hand that closes round it.
        case pole(x: Double)
        /// A kneeling pad under the shins.
        case pad(from: Double, to: Double, height: Double)
        /// The padded roller that pins the heels in a nordic curl.
        case roller(x: Double, y: Double)

        /// A bar hung from the ceiling: the body hangs, nothing touches the floor.
        var hangsFromCeiling: Bool {
            if case let .bar(_, _, _, fromCeiling) = self { return fromCeiling }
            return false
        }
    }

    /// The working muscles a figure tints, named as `exercises.json` names
    /// them (`middle back` is `middleBack`).
    enum Muscle: String, CaseIterable, Hashable, Sendable {
        case lats, middleBack, chest, abdominals, glutes, shoulders
        case biceps, triceps, quadriceps, hamstrings, calves
    }

    /// A rep exercise moves between `start` and `end` (top and bottom);
    /// a hold breathes between them.
    struct Motion: Hashable, Sendable {
        let start: SkillPose
        let end: SkillPose
        let isHold: Bool

        init(start: Joints, end: Joints, isHold: Bool, props: [Prop],
             primary: [Muscle], secondary: [Muscle], carriesPlate: Bool) {
            self.start = SkillPose(joints: start, props: props, primary: primary,
                                   secondary: secondary, carriesPlate: carriesPlate, isHold: isHold)
            self.end = SkillPose(joints: end, props: props, primary: primary,
                                 secondary: secondary, carriesPlate: carriesPlate, isHold: isHold)
            self.isHold = isHold
        }

        private init(start: SkillPose, end: SkillPose, isHold: Bool) {
            self.start = start
            self.end = end
            self.isHold = isHold
        }

        /// The same motion with a plate on the belt.
        var loaded: Motion {
            Motion(start: start.withPlate, end: end.withPlate, isHold: isHold)
        }
    }

    fileprivate var withPlate: SkillPose {
        SkillPose(joints: joints, props: props, primary: primary, secondary: secondary,
                  carriesPlate: true, isHold: isHold)
    }

    /// The motion drawn for a ladder step's exercise. `loaded` is the
    /// step's `addsLoad`: the same movement with a plate on a belt.
    static func motion(for exerciseID: String, loaded: Bool = false) -> Motion? {
        guard let motion = table(exerciseID) else { return nil }
        return loaded ? motion.loaded : motion
    }

    /// The still a list shows: the top of a rep, or the hold itself.
    static func pose(for exerciseID: String, loaded: Bool = false) -> SkillPose? {
        motion(for: exerciseID, loaded: loaded)?.start
    }
}

/// `SkillPose.Joints` as something SwiftUI can interpolate. A list of any
/// length, so `zero` can be empty; a missing entry counts as 0.
struct SkillPoseVector: VectorArithmetic, Sendable {
    var values: [Double]

    static var zero: SkillPoseVector { SkillPoseVector(values: []) }

    static func + (lhs: SkillPoseVector, rhs: SkillPoseVector) -> SkillPoseVector {
        combine(lhs, rhs) { $0 + $1 }
    }

    static func - (lhs: SkillPoseVector, rhs: SkillPoseVector) -> SkillPoseVector {
        combine(lhs, rhs) { $0 - $1 }
    }

    mutating func scale(by rhs: Double) {
        values = values.map { $0 * rhs }
    }

    var magnitudeSquared: Double {
        values.reduce(0) { $0 + $1 * $1 }
    }

    private static func combine(
        _ lhs: SkillPoseVector,
        _ rhs: SkillPoseVector,
        _ operation: (Double, Double) -> Double
    ) -> SkillPoseVector {
        let count = max(lhs.values.count, rhs.values.count)
        return SkillPoseVector(values: (0..<count).map { index in
            operation(index < lhs.values.count ? lhs.values[index] : 0,
                      index < rhs.values.count ? rhs.values[index] : 0)
        })
    }
}
