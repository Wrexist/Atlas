import SwiftUI

/// A calisthenics step as a grey clay figure on its equipment, the working
/// muscles in the exercise pictures' orange (primary) and blue (secondary).
/// Animatable: change `pose` inside an animation and the figure moves from
/// one position to the other rather than swapping, so a tuck front lever
/// unfolds into the advanced tuck. Decorative; the caller labels it.
struct SkillPoseFigure: View, Animatable {
    var pose: SkillPose

    var animatableData: SkillPoseVector {
        get { pose.joints.vector }
        set { pose.joints.vector = newValue }
    }

    var body: some View {
        Canvas { context, size in
            SkillFigurePainter(pose: pose, size: size).paint(in: &context)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// A ladder step's figure in motion: a rep exercise moves between the top
/// and the bottom of the rep, a hold breathes. Still under Reduce Motion,
/// where `motionAwareLoop` never starts.
struct SkillMotionFigure: View {
    let motion: SkillPose.Motion

    @State private var isMoving = false

    var body: some View {
        SkillPoseFigure(pose: isMoving ? motion.end : motion.start)
            .motionAwareLoop(
                motion.isHold ? AppAnimation.skillHold : AppAnimation.skillRep,
                autoreverses: true,
                isRunning: $isMoving
            )
    }
}

/// Draws one pose into a canvas: floor and its shadow, the equipment behind
/// the body, the body back to front, then the rails and roller over it.
private struct SkillFigurePainter {
    let pose: SkillPose
    let size: CGSize

    private var joints: SkillPose.Joints { pose.joints }

    /// Points per model unit, and the model-space top-left corner.
    private var scale: Double { Double(min(size.width, size.height)) / max(joints.cameraSpan, 0.01) }
    private var left: Double { joints.cameraX - joints.cameraSpan / 2 }
    private var top: Double { joints.cameraY + joints.cameraSpan / 2 }
    private var insetX: Double { (Double(size.width) - joints.cameraSpan * scale) / 2 }
    private var insetY: Double { (Double(size.height) - joints.cameraSpan * scale) / 2 }

    private static let clay = [AppColor.skillClayLit, AppColor.skillClayBase, AppColor.skillClayShade]
    private static let primary = [AppColor.skillPrimaryLit, AppColor.skillPrimaryBase, AppColor.skillPrimaryShade]
    private static let secondary = [AppColor.skillSecondaryLit, AppColor.skillSecondaryBase, AppColor.skillSecondaryShade]
    /// Secondary muscles stay a hint; the primary ones carry the figure.
    private static let secondaryOpacity = 0.42
    /// Model-space widths shared by every prop: tubes (bars, rails, posts,
    /// the pole) and the edge line round boxes, the wall and the roller.
    private static let tube = 0.026
    private static let line = 0.008
    private static let plateRadius = 0.085

    func paint(in context: inout GraphicsContext) {
        let points = SkillFigureEngine.points(joints)
        if !pose.isHanging {
            paintFloor(points, in: &context)
        }
        for prop in pose.props {
            paintBehind(prop, in: &context)
        }
        for segment in SkillFigureEngine.segments(points) {
            if segment.kind == .neck {
                for case let .pole(x) in pose.props {
                    paintPole(x: x, in: &context)
                }
                if pose.carriesPlate {
                    paintPlate(points, in: &context)
                }
                paintHead(at: points.head, in: &context)
            }
            let outline = path(SkillFigureEngine.outline(segment))
            paint(segment, outline: outline, in: &context)
            if segment.kind == .torso, pose.carriesPlate {
                paintBelt(points, clippedTo: outline, in: &context)
            }
        }
        for prop in pose.props {
            paintInFront(prop, in: &context)
        }
        if pose.isHold {
            paintHoldCue(in: &context)
        }
    }

    // MARK: Body

    private func paint(_ segment: SkillFigureEngine.Segment, outline: Path, in context: inout GraphicsContext) {
        let axis = SkillFigureEngine.lightAxis(segment)
        let lit = map(axis.lit)
        let shade = map(axis.shade)
        context.fill(outline, with: shading(Self.clay, from: lit, to: shade))

        var muscles = context
        muscles.clip(to: outline)
        let primary = Set(pose.primary)
        for muscle in pose.secondary where !primary.contains(muscle) {
            var layer = muscles
            layer.opacity = Self.secondaryOpacity
            paint(muscle, on: segment, colors: Self.secondary, lit: lit, shade: shade, in: &layer)
        }
        for muscle in pose.primary {
            paint(muscle, on: segment, colors: Self.primary, lit: lit, shade: shade, in: &muscles)
        }

        if !segment.isNear {
            context.fill(outline, with: .color(AppColor.skillFarVeil))
        }
        // Both strokes are clipped to the outline, so only their inner half shows.
        var edges = context
        edges.clip(to: outline)
        edges.stroke(
            outline,
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .clear, location: 0.72),
                    .init(color: AppColor.skillRim, location: 1),
                ]),
                startPoint: lit,
                endPoint: shade
            ),
            lineWidth: max(1, 0.012 * scale)
        )
        edges.stroke(outline, with: .color(AppColor.skillEdge), lineWidth: max(1, 0.010 * scale))
    }

    private func paint(
        _ muscle: SkillPose.Muscle,
        on segment: SkillFigureEngine.Segment,
        colors: [Color],
        lit: CGPoint,
        shade: CGPoint,
        in context: inout GraphicsContext
    ) {
        for patch in SkillFigureEngine.patches(for: muscle) where patch.kind == segment.kind {
            let belly = path(SkillFigureEngine.belly(patch, on: segment))
            context.fill(belly, with: shading(colors, from: lit, to: shade))
        }
    }

    private func paintHead(at centre: CGPoint, in context: inout GraphicsContext) {
        let radius = SkillFigureEngine.headRadius
        let x = Double(centre.x)
        let y = Double(centre.y)
        let head = Path(ellipseIn: rect(minX: x - radius, minY: y - radius, maxX: x + radius, maxY: y + radius))
        context.fill(head, with: shading(
            Self.clay,
            from: map(CGPoint(x: x - radius * 0.8, y: y + radius * 0.8)),
            to: map(CGPoint(x: x + radius, y: y - radius))
        ))
        var edge = context
        edge.clip(to: head)
        edge.stroke(head, with: .color(AppColor.skillEdge), lineWidth: max(1, 0.010 * scale))
    }

    // MARK: Dip belt

    /// The belt's band round the waist, just above the hip, and the
    /// direction the chest faces.
    private func belt(_ points: SkillFigureEngine.Points) -> (band: [CGPoint], low: CGPoint, front: CGVector) {
        let hip = points.hip
        let length = max(SkillFigureEngine.torsoLength, 1e-6)
        let upX = Double(points.shoulder.x - hip.x) / length
        let upY = Double(points.shoulder.y - hip.y) / length
        let front = CGVector(dx: upY, dy: -upX)
        let low = CGPoint(x: Double(hip.x) + upX * 0.03, y: Double(hip.y) + upY * 0.03)
        let high = CGPoint(x: Double(hip.x) + upX * 0.085, y: Double(hip.y) + upY * 0.085)
        let reach = 0.2
        let band = [
            CGPoint(x: Double(low.x) - upY * reach, y: Double(low.y) + upX * reach),
            CGPoint(x: Double(low.x) + upY * reach, y: Double(low.y) - upX * reach),
            CGPoint(x: Double(high.x) + upY * reach, y: Double(high.y) - upX * reach),
            CGPoint(x: Double(high.x) - upY * reach, y: Double(high.y) + upX * reach),
        ]
        return (band, low, front)
    }

    private func paintBelt(_ points: SkillFigureEngine.Points, clippedTo torso: Path, in context: inout GraphicsContext) {
        var layer = context
        layer.clip(to: torso)
        layer.fill(path(belt(points).band), with: .color(AppColor.skillBelt))
    }

    /// A plate on a chain from the belt, hanging between the thighs: drawn
    /// after the far leg and before the near one.
    private func paintPlate(_ points: SkillFigureEngine.Points, in context: inout GraphicsContext) {
        let waist = belt(points)
        let centreX = Double(points.hip.x) + 0.07
        let centreY = Double(points.hip.y) - 0.19
        let radius = Self.plateRadius
        var chain = Path()
        chain.move(to: map(CGPoint(x: Double(waist.low.x) + Double(waist.front.dx) * 0.07,
                                   y: Double(waist.low.y) + Double(waist.front.dy) * 0.07)))
        chain.addLine(to: map(CGPoint(x: centreX, y: centreY + radius)))
        context.stroke(chain, with: .color(AppColor.skillBelt), lineWidth: max(1, Self.line * scale))
        context.fill(Path(ellipseIn: rect(minX: centreX - radius, minY: centreY - radius,
                                          maxX: centreX + radius, maxY: centreY + radius)),
                     with: .color(AppColor.skillBelt))
        let hole = radius * 0.32
        context.fill(Path(ellipseIn: rect(minX: centreX - hole, minY: centreY - hole,
                                          maxX: centreX + hole, maxY: centreY + hole)),
                     with: .color(AppColor.skillPropFill))
    }

    // MARK: Floor and equipment

    /// A hairline floor and a soft shadow that only shows when the body is
    /// near the ground, so a plank sits on it and a dip floats above it.
    private func paintFloor(_ points: SkillFigureEngine.Points, in context: inout GraphicsContext) {
        guard top - joints.cameraSpan < 0.02 else { return }
        context.fill(path(rectangle(minX: left - 0.1, minY: -0.006, maxX: left + joints.cameraSpan + 0.1, maxY: 0)),
                     with: .color(AppColor.skillFloor))
        let xs = points.all.map { Double($0.x) }
        let lowest = points.all.map { Double($0.y) }.min() ?? 0
        guard let minX = xs.min(), let maxX = xs.max() else { return }
        let fade = max(0, 1 - lowest / 0.3)
        guard fade > 0 else { return }
        let halfWidth = (maxX - minX) / 2 + 0.06
        let centre = (minX + maxX) / 2
        let shadow = Path(ellipseIn: rect(minX: centre - halfWidth, minY: -0.025, maxX: centre + halfWidth, maxY: 0.025))
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 0.02 * scale))
            layer.opacity = fade
            layer.fill(shadow, with: .color(AppColor.skillContactShadow))
        }
    }

    /// Everything that stands behind the body. The pole draws later, in
    /// front of the far limbs; the dip rail and roller draw over the body.
    private func paintBehind(_ prop: SkillPose.Prop, in context: inout GraphicsContext) {
        switch prop {
        case let .bar(from, to, height, fromCeiling):
            let end = fromCeiling ? top + 0.1 : 0
            for x in [from + Self.tube, to - Self.tube] {
                paintTube(from: CGPoint(x: x, y: height), to: CGPoint(x: x, y: end), in: &context)
            }
            paintTube(from: CGPoint(x: from, y: height), to: CGPoint(x: to, y: height), in: &context)
        case let .dipBars(from, to, height):
            for x in [from + Self.tube, to - Self.tube] {
                paintTube(from: CGPoint(x: x, y: height), to: CGPoint(x: x, y: 0), in: &context)
            }
        case let .parallettes(from, to, height):
            paintTube(from: CGPoint(x: from + Self.tube, y: height), to: CGPoint(x: from - 0.03, y: 0), in: &context)
            paintTube(from: CGPoint(x: to - Self.tube, y: height), to: CGPoint(x: to + 0.03, y: 0), in: &context)
            paintTube(from: CGPoint(x: from, y: height), to: CGPoint(x: to, y: height), in: &context)
        case let .box(from, to, height), let .pad(from, to, height):
            paintSlab(rectangle(minX: from, minY: 0, maxX: to, maxY: height), in: &context)
        case let .wall(x):
            paintSlab(rectangle(minX: left - 0.1, minY: -0.1, maxX: x, maxY: top + 0.1), in: &context)
        case .pole, .roller:
            break
        }
    }

    private func paintInFront(_ prop: SkillPose.Prop, in context: inout GraphicsContext) {
        switch prop {
        case let .dipBars(from, to, height):
            paintTube(from: CGPoint(x: from, y: height), to: CGPoint(x: to, y: height), in: &context)
        case let .roller(x, y):
            paintTube(from: CGPoint(x: x, y: y), to: CGPoint(x: x - 0.10, y: 0), in: &context)
            let radius = 0.034
            let roller = Path(ellipseIn: rect(minX: x - radius, minY: y - radius, maxX: x + radius, maxY: y + radius))
            context.fill(roller, with: .color(AppColor.skillPropFill))
            context.stroke(roller, with: .color(AppColor.skillProp), lineWidth: max(1, Self.line * scale))
        default:
            break
        }
    }

    private func paintPole(x: Double, in context: inout GraphicsContext) {
        paintTube(from: CGPoint(x: x, y: 0), to: CGPoint(x: x, y: top + 0.1), in: &context)
    }

    private func paintTube(from start: CGPoint, to end: CGPoint, in context: inout GraphicsContext) {
        var segment = Path()
        segment.move(to: map(start))
        segment.addLine(to: map(end))
        context.stroke(segment, with: .color(AppColor.skillProp),
                       style: StrokeStyle(lineWidth: max(1, Self.tube * scale), lineCap: .round))
    }

    /// A box face, pad or wall: a flat light face and the shared edge.
    private func paintSlab(_ corners: [CGPoint], in context: inout GraphicsContext) {
        let face = path(corners)
        context.fill(face, with: .color(AppColor.skillPropFill))
        context.stroke(face, with: .color(AppColor.skillProp), lineWidth: max(1, Self.line * scale))
    }

    /// A small stopwatch arc in the top-right corner: this step is held.
    private func paintHoldCue(in context: inout GraphicsContext) {
        let span = joints.cameraSpan
        let centre = map(CGPoint(x: left + span * 0.92, y: top - span * 0.08))
        let radius = span * 0.035 * scale
        let width = max(1, span * 0.011 * scale)
        let dial = Path(ellipseIn: CGRect(x: Double(centre.x) - radius, y: Double(centre.y) - radius,
                                          width: radius * 2, height: radius * 2))
        context.stroke(dial, with: .color(AppColor.skillFloor), lineWidth: width)
        var arc = Path()
        arc.addArc(center: centre, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(180), clockwise: false)
        context.stroke(arc, with: .color(AppColor.skillProp), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    // MARK: Space

    /// Model space (y up) to the canvas (y down), centred in a non-square canvas.
    private func map(_ point: CGPoint) -> CGPoint {
        CGPoint(x: insetX + (Double(point.x) - left) * scale,
                y: insetY + (top - Double(point.y)) * scale)
    }

    private func path(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(points.map { self.map($0) })
        path.closeSubpath()
        return path
    }

    /// A model-space rectangle's corners, for `path`.
    private func rectangle(minX: Double, minY: Double, maxX: Double, maxY: Double) -> [CGPoint] {
        [CGPoint(x: minX, y: maxY), CGPoint(x: maxX, y: maxY),
         CGPoint(x: maxX, y: minY), CGPoint(x: minX, y: minY)]
    }

    /// A model-space rectangle as a canvas rect, for ellipses.
    private func rect(minX: Double, minY: Double, maxX: Double, maxY: Double) -> CGRect {
        let topLeft = map(CGPoint(x: minX, y: maxY))
        let bottomRight = map(CGPoint(x: maxX, y: minY))
        return CGRect(x: topLeft.x, y: topLeft.y,
                      width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
    }

    /// Lit, base and shade spread across a shape.
    private func shading(_ colors: [Color], from start: CGPoint, to end: CGPoint) -> GraphicsContext.Shading {
        let stops = [Gradient.Stop(color: colors[0], location: 0),
                     Gradient.Stop(color: colors[1], location: 0.45),
                     Gradient.Stop(color: colors[2], location: 1)]
        return .linearGradient(Gradient(stops: stops), startPoint: start, endPoint: end)
    }
}

#Preview {
    VStack(spacing: Spacing.lg) {
        if let motion = SkillPose.motion(for: "Advanced_Tuck_Front_Lever") {
            SkillMotionFigure(motion: motion).frame(width: 200)
        }
        if let pose = SkillPose.pose(for: "Pushups") {
            SkillPoseFigure(pose: pose).frame(width: 44)
        }
    }
    .padding()
    .background(AppColor.background)
}
