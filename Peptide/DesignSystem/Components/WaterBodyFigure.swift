import SwiftUI

/// The Atlas body, the same figure as the muscle map, filling with water
/// up to the day's share of the goal. A log raises the level with a calm
/// spring and a short slosh that settles flat; an undo lowers it the same
/// way. Reduce Motion moves the level without either.
struct WaterBodyFigure: View {
    /// Share of the day's water goal; past 1 the body stays full.
    let progress: Double
    /// Where the level starts when the figure first appears, so a toast
    /// mounted by a log can show the rise that log caused. Nil starts at
    /// `progress`.
    var startProgress: Double?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownProgress: Double?
    @State private var sloshStart: Date?

    private var level: Double {
        WaterFillEngine.surfaceY(progress: shownProgress ?? startProgress ?? progress)
    }

    var body: some View {
        TimelineView(.animation(paused: sloshStart == nil)) { context in
            let elapsed = sloshStart.map { context.date.timeIntervalSince($0) } ?? WaterFillEngine.sloshDuration
            figure(
                amplitude: WaterFillEngine.sloshAmplitude(elapsed: elapsed),
                phase: WaterFillEngine.sloshPhase(elapsed: elapsed)
            )
        }
        .aspectRatio(TrainingAnatomy.aspect, contentMode: .fit)
        .onAppear {
            // Mounted mid-log (a toast): rise from the start level.
            // Otherwise draw the level as it is, without a slosh.
            if startProgress == nil { shownProgress = progress } else { settle(on: progress) }
        }
        .onChange(of: progress) { _, newValue in settle(on: newValue) }
        .task(id: sloshStart) {
            guard sloshStart != nil else { return }
            try? await Task.sleep(for: .seconds(WaterFillEngine.sloshDuration))
            guard !Task.isCancelled else { return }
            sloshStart = nil
        }
        .accessibilityHidden(true)
    }

    /// The grey body, a water-tinted copy of it under the surface (the
    /// tint multiplies the shading, as the muscle map's does), and a
    /// bright line along the surface itself.
    private func figure(amplitude: Double, phase: Double) -> some View {
        ZStack {
            bodyImage
            Image(TrainingAnatomy.front)
                .resizable()
                .scaledToFit()
                .colorMultiply(AppColor.macroWaterLight)
                .mask {
                    WaterSurfaceShape(level: level, amplitude: amplitude, phase: phase)
                }
            WaterSurfaceShape(level: level, amplitude: amplitude, phase: phase, isLineOnly: true)
                .stroke(AppColor.macroWaterLight, lineWidth: 1)
                .opacity(level < WaterFillEngine.solesY ? 0.9 : 0)
                .mask { bodyImage }
        }
    }

    private var bodyImage: some View {
        Image(TrainingAnatomy.front)
            .resizable()
            .scaledToFit()
    }

    private func settle(on target: Double) {
        guard shownProgress != target else { return }
        guard !reduceMotion else {
            shownProgress = target
            return
        }
        // A tick after mount, so a toast's first frame draws the start level.
        Task { @MainActor in
            AppAnimation.with(AppAnimation.springGentle) {
                shownProgress = target
                sloshStart = Date()
            }
        }
    }
}

/// The water under a gently waving surface, in a figure-sized rect.
/// `level` is the surface's height from the top (0…1) and is what
/// animates; the wave comes from the timeline, frame by frame.
private struct WaterSurfaceShape: Shape {
    var level: Double
    let amplitude: Double
    let phase: Double
    var isLineOnly = false

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    /// Wave crests across the figure's width.
    private static let crests = 1.4
    private static let step: CGFloat = 3

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x: CGFloat = 0
        path.move(to: point(x: x, in: rect))
        while x < rect.width {
            x = min(rect.width, x + Self.step)
            path.addLine(to: point(x: x, in: rect))
        }
        guard !isLineOnly else { return path }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }

    private func point(x: CGFloat, in rect: CGRect) -> CGPoint {
        let angle = phase + Double(x / max(rect.width, 1)) * Self.crests * 2 * .pi
        let y = (level + amplitude * sin(angle)) * rect.height
        return CGPoint(x: rect.minX + x, y: rect.minY + y)
    }
}

#Preview {
    struct PreviewHost: View {
        @State private var progress = 0.35
        var body: some View {
            WaterBodyFigure(progress: progress)
                .frame(height: 220)
                .onTapGesture { progress = progress >= 1 ? 0 : progress + 0.2 }
                .padding()
            .background(AppColor.background)
        }
    }
    return PreviewHost()
}
