import SwiftUI

/// The Atlas body, the same figure as the muscle map, with a soft glow
/// where each of last night's vitals comes from: the heart (resting HR,
/// HRV), the lungs (breathing rate, breathing disturbances) and the wrist
/// Apple Watch sits on (blood oxygen, temperature). A glow is green when
/// its vitals sat inside the user's normal, amber when one didn't, and
/// grey while any of them is still learning its range.
///
/// The heart glow beats at last night's resting rate and the lungs swell
/// at last night's breathing rate: a picture of the night's averages, not
/// a live reading. Reduce Motion and the screenshot build hold them still.
struct VitalsBodyFigure: View {
    let summary: NightlyVitalsEngine.Summary

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The pulse stops once the card scrolls away, so it doesn't redraw
    /// glows and shadows nobody can see.
    @State private var isOnScreen = true

    /// Artwork pixels on the 1024 × 1536 canvas. The figure faces the
    /// viewer, so its left side (heart, watch wrist) is on the right.
    enum Spot: CaseIterable {
        // Drawn in this order, so the heart sits over the lungs.
        case lungs, heart, wrist

        var metrics: [NightlyVitalsEngine.Metric] {
            switch self {
            case .heart: [.restingHeartRate, .hrv]
            case .lungs: [.respiratoryRate, .breathingDisturbances]
            case .wrist: [.oxygenSaturation, .wristTemperature]
            }
        }

        var centres: [CGPoint] {
            switch self {
            case .heart: [CGPoint(x: 536, y: 376)]
            case .lungs: [CGPoint(x: 446, y: 346), CGPoint(x: 574, y: 346)]
            case .wrist: [CGPoint(x: 762, y: 660)]
            }
        }

        /// Glow radius as a share of the figure's width.
        var radius: CGFloat {
            switch self {
            case .heart: 0.09
            case .lungs: 0.12
            case .wrist: 0.08
            }
        }
    }

    private var isAnimated: Bool { !reduceMotion && !ScreenshotMode.shared.isEnabled }

    var body: some View {
        // A slow pulse reads the same at 30 frames a second, for half the work.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isAnimated || !isOnScreen)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            GeometryReader { proxy in
                let size = proxy.size
                ZStack {
                    Image(TrainingAnatomy.front)
                        .resizable()
                        .scaledToFit()
                        .opacity(0.9)
                    ForEach(Spot.allCases.filter(isMeasured), id: \.self) { spot in
                        ForEach(spot.centres.indices, id: \.self) { index in
                            glow(spot, scale: isAnimated ? swell(spot, at: time) : 1, in: size)
                                .position(
                                    x: spot.centres[index].x / 1024 * size.width,
                                    y: spot.centres[index].y / 1536 * size.height
                                )
                        }
                    }
                }
            }
        }
        .aspectRatio(TrainingAnatomy.aspect, contentMode: .fit)
        .onScrollVisibilityChange { isOnScreen = $0 }
        .accessibilityHidden(true)
    }

    private func glow(_ spot: Spot, scale: CGFloat, in size: CGSize) -> some View {
        let tint = color(for: spot)
        let diameter = size.width * spot.radius * 2
        return ZStack {
            Circle()
                .fill(RadialGradient(
                    colors: [tint.opacity(0.75), tint.opacity(0.25), tint.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: diameter / 2
                ))
            Circle()
                .fill(tint)
                .frame(width: diameter * 0.16, height: diameter * 0.16)
                .shadow(color: tint.opacity(0.8), radius: diameter * 0.08)
        }
        .frame(width: diameter, height: diameter)
        .scaleEffect(scale)
    }

    private func isMeasured(_ spot: Spot) -> Bool {
        summary.vitals.contains { spot.metrics.contains($0.metric) }
    }

    private func color(for spot: Spot) -> Color {
        let vitals = summary.vitals.filter { spot.metrics.contains($0.metric) }
        if vitals.contains(where: \.status.isOutOfRange) { return AppColor.textPrimary }
        // Calm grey once every vital behind the spot has a normal range.
        if vitals.contains(where: { if case .calibrating = $0.status { true } else { false } }) { return AppColor.textTertiary }
        return AppColor.textSecondary
    }

    /// 1 at rest, a few percent larger at the peak of a beat or a breath.
    private func swell(_ spot: Spot, at time: TimeInterval) -> CGFloat {
        switch spot {
        case .heart:
            let bpm = value(.restingHeartRate) ?? 60
            return 1 + 0.12 * VitalsRhythm.beat(phase: time * bpm / 60)
        case .lungs:
            let breaths = value(.respiratoryRate) ?? 14
            return 1 + 0.08 * VitalsRhythm.breath(phase: time * breaths / 60)
        case .wrist:
            return 1
        }
    }

    private func value(_ metric: NightlyVitalsEngine.Metric) -> Double? {
        summary.vitals.first { $0.metric == metric }?.value
    }
}

/// Wave shapes for the figure's motion, 0 at rest and 1 at the peak.
/// Pure functions of a phase in cycles so they test without a clock.
enum VitalsRhythm {
    /// A quick double thump (lub-dub) in the first third of each beat,
    /// then stillness, rather than a sine that never rests.
    static func beat(phase: Double) -> Double {
        let t = phase - phase.rounded(.down)
        return max(bump(t, centre: 0.08, width: 0.07), 0.6 * bump(t, centre: 0.24, width: 0.07))
    }

    /// A slow, even swell in and out over the whole breath.
    static func breath(phase: Double) -> Double {
        let t = phase - phase.rounded(.down)
        return (1 - cos(2 * .pi * t)) / 2
    }

    private static func bump(_ t: Double, centre: Double, width: Double) -> Double {
        let x = (t - centre) / width
        return exp(-x * x)
    }
}
