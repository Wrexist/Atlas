import CoreGraphics
import Foundation

/// The geometry behind `SkillPoseFigure`, in model space (y up): where
/// every joint lands for a pose, and the outline of each body segment as
/// a side-view profile with muscle bellies, so the view only fills shapes.
/// Pure, and the same math the pose prototype drew its contact sheet with.
enum SkillFigureEngine {
    // MARK: Body proportions (standing height about 1)

    static let torsoLength = 0.30
    static let neckLength = 0.05
    static let headRadius = 0.066
    static let upperArmLength = 0.165
    static let forearmLength = 0.145
    static let handLength = 0.075
    static let thighLength = 0.245
    static let shinLength = 0.245
    static let footLength = 0.15
    private static let heelBack = 0.035
    private static let soleDrop = 0.012

    enum Kind: Sendable {
        case torso, neck, upperArm, forearm, hand, thigh, shin, foot

        /// (t along the segment, front radius, back radius) knots: the
        /// side-view silhouette, chest and calf bulges included. Muscular
        /// rather than mannequin-thin: limbs a quarter thicker than a
        /// neutral build.
        var profile: [(t: Double, front: Double, back: Double)] {
            switch self {
            case .torso:
                return [(0, 0.0605, 0.0756), (0.18, 0.0583, 0.0778), (0.4, 0.054, 0.0583), (0.62, 0.0626, 0.0659),
                        (0.8, 0.0756, 0.0713), (0.93, 0.0691, 0.0648), (1, 0.0562, 0.0562)]
            case .neck:
                return [(0, 0.0333, 0.0356), (1, 0.0299, 0.0322)]
            case .upperArm:
                return [(0, 0.0587, 0.0587), (0.25, 0.0537, 0.0562), (0.55, 0.0513, 0.05), (1, 0.0363, 0.0375)]
            case .forearm:
                return [(0, 0.0375, 0.0375), (0.25, 0.0425, 0.04), (1, 0.0263, 0.0263)]
            case .hand:
                return [(0, 0.0231, 0.0231), (0.45, 0.0253, 0.0242), (1, 0.0154, 0.0154)]
            case .thigh:
                return [(0, 0.0825, 0.0825), (0.35, 0.08, 0.0737), (0.8, 0.0612, 0.0562), (1, 0.0488, 0.0475)]
            case .shin:
                return [(0, 0.0462, 0.0462), (0.3, 0.0425, 0.065), (0.65, 0.0363, 0.0438), (1, 0.0287, 0.03)]
            case .foot:
                return [(0, 0.0286, 0.0286), (0.35, 0.0286, 0.0264), (1, 0.0143, 0.0154)]
            }
        }

        /// The torso and neck rise from the hip, so their front is 90°
        /// clockwise of their direction; limbs hang from it, the other way.
        var frontSign: Double {
            switch self {
            case .torso, .neck: return -1
            default: return 1
            }
        }
    }

    /// Where a muscle sits on a segment: its side (+1 front, -1 back), the
    /// stretch of the segment it covers, and how deep its belly reaches in.
    struct Patch: Sendable {
        let kind: Kind
        let side: Double
        let from: Double
        let to: Double
        let depth: Double
    }

    /// Bellies run past the segment's midline (depth over 1), so a working
    /// muscle reads as the hero of the figure rather than a stripe.
    static func patches(for muscle: SkillPose.Muscle) -> [Patch] {
        switch muscle {
        case .lats: return [Patch(kind: .torso, side: -1, from: 0.28, to: 0.95, depth: 1.05)]
        case .middleBack: return [Patch(kind: .torso, side: -1, from: 0.55, to: 1, depth: 1.05)]
        case .chest: return [Patch(kind: .torso, side: 1, from: 0.56, to: 1, depth: 1.1)]
        case .abdominals: return [Patch(kind: .torso, side: 1, from: 0.05, to: 0.64, depth: 1)]
        case .glutes: return [Patch(kind: .torso, side: -1, from: 0, to: 0.34, depth: 1.1)]
        case .shoulders:
            return [Patch(kind: .upperArm, side: 1, from: 0, to: 0.5, depth: 1.15),
                    Patch(kind: .upperArm, side: -1, from: 0, to: 0.5, depth: 1.15)]
        case .biceps: return [Patch(kind: .upperArm, side: 1, from: 0.3, to: 0.98, depth: 1.15)]
        case .triceps: return [Patch(kind: .upperArm, side: -1, from: 0.24, to: 1, depth: 1.15)]
        case .quadriceps: return [Patch(kind: .thigh, side: 1, from: 0.03, to: 0.97, depth: 1.15)]
        case .hamstrings: return [Patch(kind: .thigh, side: -1, from: 0.06, to: 0.97, depth: 1.15)]
        case .calves: return [Patch(kind: .shin, side: -1, from: 0, to: 0.74, depth: 1.15)]
        }
    }

    // MARK: Joints

    struct Points: Sendable {
        let hip: CGPoint
        let shoulder: CGPoint
        let neckEnd: CGPoint
        let head: CGPoint
        let near: Limbs
        let far: Limbs

        /// Every point, for bounds and the floor shadow.
        var all: [CGPoint] {
            [hip, shoulder, neckEnd, head] + near.all + far.all
        }
    }

    struct Limbs: Sendable {
        let hip: CGPoint
        let elbow: CGPoint
        let wrist: CGPoint
        let fingers: CGPoint
        let knee: CGPoint
        let ankle: CGPoint
        let heel: CGPoint
        let toe: CGPoint

        var all: [CGPoint] { [hip, elbow, wrist, fingers, knee, ankle, heel, toe] }
    }

    static func points(_ joints: SkillPose.Joints) -> Points {
        let hip = CGPoint(x: joints.rootX, y: joints.rootY)
        let shoulder = hip.moved(joints.torso, torsoLength)
        let neckEnd = shoulder.moved(joints.neck, neckLength)
        let head = neckEnd.moved(joints.neck, headRadius * 0.75).moved(joints.neck - 90, 0.008)
        let farHip = CGPoint(x: joints.rootX + joints.farHipX, y: joints.rootY + joints.farHipY)
        let near = limbs(
            shoulder: shoulder, hip: hip,
            arm: (joints.nearUpperArm, joints.nearForearm, joints.nearHand, 1),
            leg: (joints.nearThigh, joints.nearShin, joints.nearFoot, joints.nearLegScale)
        )
        let far = limbs(
            shoulder: shoulder, hip: farHip,
            arm: (joints.farUpperArm, joints.farForearm, joints.farHand, joints.farArmScale),
            leg: (joints.farThigh, joints.farShin, joints.farFoot, joints.farLegScale)
        )
        return Points(hip: hip, shoulder: shoulder, neckEnd: neckEnd, head: head, near: near, far: far)
    }

    private static func limbs(
        shoulder: CGPoint,
        hip: CGPoint,
        arm: (upper: Double, fore: Double, hand: Double, scale: Double),
        leg: (thigh: Double, shin: Double, foot: Double, scale: Double)
    ) -> Limbs {
        let elbow = shoulder.moved(arm.upper, upperArmLength * arm.scale)
        let wrist = elbow.moved(arm.fore, forearmLength * arm.scale)
        let fingers = wrist.moved(arm.hand, handLength)
        let knee = hip.moved(leg.thigh, thighLength * leg.scale)
        let ankle = knee.moved(leg.shin, shinLength * leg.scale)
        let heel = ankle.moved(leg.foot, -heelBack).moved(leg.foot - 90, soleDrop)
        let toe = heel.moved(leg.foot, footLength)
        return Limbs(hip: hip, elbow: elbow, wrist: wrist, fingers: fingers,
                     knee: knee, ankle: ankle, heel: heel, toe: toe)
    }

    // MARK: Segments

    struct Segment: Sendable {
        let kind: Kind
        let start: CGPoint
        let end: CGPoint
        let isNear: Bool
    }

    /// Back to front: far leg and arm, neck and torso, near leg, near arm.
    /// The head draws with the neck.
    static func segments(_ points: Points) -> [Segment] {
        let far = points.far
        let near = points.near
        return [
            Segment(kind: .thigh, start: far.hip, end: far.knee, isNear: false),
            Segment(kind: .shin, start: far.knee, end: far.ankle, isNear: false),
            Segment(kind: .foot, start: far.heel, end: far.toe, isNear: false),
            Segment(kind: .upperArm, start: points.shoulder, end: far.elbow, isNear: false),
            Segment(kind: .forearm, start: far.elbow, end: far.wrist, isNear: false),
            Segment(kind: .hand, start: far.wrist, end: far.fingers, isNear: false),
            Segment(kind: .neck, start: points.shoulder, end: points.neckEnd, isNear: true),
            Segment(kind: .torso, start: points.hip, end: points.shoulder, isNear: true),
            Segment(kind: .thigh, start: near.hip, end: near.knee, isNear: true),
            Segment(kind: .shin, start: near.knee, end: near.ankle, isNear: true),
            Segment(kind: .foot, start: near.heel, end: near.toe, isNear: true),
            Segment(kind: .upperArm, start: points.shoulder, end: near.elbow, isNear: true),
            Segment(kind: .forearm, start: near.elbow, end: near.wrist, isNear: true),
            Segment(kind: .hand, start: near.wrist, end: near.fingers, isNear: true),
        ]
    }

    private static let steps = 12
    private static let capSteps = 8

    /// The segment's silhouette as a closed polygon: front edge, a round
    /// cap over the end, back edge, a round cap over the start.
    static func outline(_ segment: Segment) -> [CGPoint] {
        let frame = Frame(segment)
        var front: [CGPoint] = []
        var back: [CGPoint] = []
        for index in 0...steps {
            let t = Double(index) / Double(steps)
            let point = frame.point(at: t)
            let width = radii(segment.kind, at: t)
            front.append(point.offset(frame.front, width.front))
            back.append(point.offset(frame.front, -width.back))
        }
        let endRadii = radii(segment.kind, at: 1)
        let startRadii = radii(segment.kind, at: 0)
        let endCap = cap(at: segment.end, edge: frame.front, along: frame.along,
                         fromRadius: endRadii.front, toRadius: endRadii.back)
        let startCap = cap(at: segment.start, edge: frame.front.negated, along: frame.along.negated,
                           fromRadius: startRadii.back, toRadius: startRadii.front)
        var polygon = front
        polygon.append(contentsOf: endCap)
        polygon.append(contentsOf: back.reversed())
        polygon.append(contentsOf: startCap)
        return polygon
    }

    /// A muscle belly hugging one side of a segment: the segment's edge on
    /// the outside, a curve dipping in by `depth` of the radius inside.
    static func belly(_ patch: Patch, on segment: Segment) -> [CGPoint] {
        let frame = Frame(segment)
        let normal = frame.front.scaled(patch.side)
        var outer: [CGPoint] = []
        var inner: [CGPoint] = []
        for index in 0...steps {
            let u = Double(index) / Double(steps)
            let t = patch.from + (patch.to - patch.from) * u
            let point = frame.point(at: t)
            let width = radii(segment.kind, at: t)
            let radius = patch.side > 0 ? width.front : width.back
            outer.append(point.offset(normal, radius))
            inner.append(point.offset(normal, radius * (1 - patch.depth * sin(.pi * u))))
        }
        return outer + Array(inner.reversed())
    }

    /// Light falls from the upper left. The gradient runs across the
    /// segment from its lit edge to its shaded one, so it reads as round.
    static func lightAxis(_ segment: Segment) -> (lit: CGPoint, shade: CGPoint) {
        let frame = Frame(segment)
        let lit = Double(frame.front.dx) * -0.41 + Double(frame.front.dy) * 0.91
        let toward = lit >= 0 ? frame.front : frame.front.negated
        let middle = frame.point(at: 0.5)
        let radius = [0, 0.5, 1].map { t -> Double in
            let width = radii(segment.kind, at: t)
            return max(width.front, width.back)
        }.max() ?? 0
        return (middle.offset(toward, radius), middle.offset(toward, -radius))
    }

    static func radii(_ kind: Kind, at t: Double) -> (front: Double, back: Double) {
        let knots = kind.profile
        let clamped = min(max(t, 0), 1)
        for (lower, upper) in zip(knots, knots.dropFirst()) where clamped <= upper.t {
            let span = upper.t - lower.t
            let u = span > 0 ? smoothstep((clamped - lower.t) / span) : 0
            return (lower.front + (upper.front - lower.front) * u,
                    lower.back + (upper.back - lower.back) * u)
        }
        let last = knots[knots.count - 1]
        return (last.front, last.back)
    }

    private static func smoothstep(_ u: Double) -> Double {
        u * u * (3 - 2 * u)
    }

    /// Half a circle from the `edge` side round through `along` to the
    /// other side, centred between the two radii.
    private static func cap(at centre: CGPoint, edge: CGVector, along: CGVector,
                            fromRadius: Double, toRadius: Double) -> [CGPoint] {
        let radius = (fromRadius + toRadius) / 2
        let middle = centre.offset(edge, (fromRadius - toRadius) / 2)
        let middleX = Double(middle.x)
        let middleY = Double(middle.y)
        let edgeX = Double(edge.dx)
        let edgeY = Double(edge.dy)
        let alongX = Double(along.dx)
        let alongY = Double(along.dy)
        return (1..<capSteps).map { index -> CGPoint in
            let s = Double.pi * Double(index) / Double(capSteps)
            return CGPoint(x: middleX + radius * (cos(s) * edgeX + sin(s) * alongX),
                           y: middleY + radius * (cos(s) * edgeY + sin(s) * alongY))
        }
    }

    /// A segment's direction and its front normal.
    private struct Frame {
        let start: CGPoint
        let end: CGPoint
        let along: CGVector
        let front: CGVector

        init(_ segment: Segment) {
            start = segment.start
            end = segment.end
            let dx = Double(end.x - start.x)
            let dy = Double(end.y - start.y)
            let length = max((dx * dx + dy * dy).squareRoot(), 1e-6)
            let unitX = dx / length
            let unitY = dy / length
            along = CGVector(dx: unitX, dy: unitY)
            let sign = segment.kind.frontSign
            front = CGVector(dx: -unitY * sign, dy: unitX * sign)
        }

        func point(at t: Double) -> CGPoint {
            CGPoint(x: Double(start.x) + Double(end.x - start.x) * t,
                    y: Double(start.y) + Double(end.y - start.y) * t)
        }
    }
}

extension CGPoint {
    /// This point moved `distance` along `degrees` (counter-clockwise from +x).
    fileprivate func moved(_ degrees: Double, _ distance: Double) -> CGPoint {
        let radians = degrees * .pi / 180
        return CGPoint(x: Double(x) + cos(radians) * distance, y: Double(y) + sin(radians) * distance)
    }

    fileprivate func offset(_ vector: CGVector, _ distance: Double) -> CGPoint {
        CGPoint(x: Double(x) + Double(vector.dx) * distance, y: Double(y) + Double(vector.dy) * distance)
    }
}

extension CGVector {
    fileprivate var negated: CGVector { CGVector(dx: -dx, dy: -dy) }

    fileprivate func scaled(_ factor: Double) -> CGVector {
        CGVector(dx: Double(dx) * factor, dy: Double(dy) * factor)
    }
}
