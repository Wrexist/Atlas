import SwiftUI

/// Configurable ring used across the Today hero trio, the protocol
/// score card, the stack-completeness tile, and (eventually) every
/// other ring surface. One source of truth so the visual language
/// stays consistent — a tweak to stroke width or animation curve
/// takes effect everywhere a metric ring lives.
///
/// Renders a track + gradient progress arc + an optional centred
/// content view. `progress` is clamped 0…1 so the arc never wraps
/// and out-of-bounds inputs (e.g. `score > 1.0` from a stale
/// value, or NaN from a 0/0 ratio) degrade cleanly.
///
/// No accent halo under the arc by default: Craft R2 — emphasis comes
/// from size, weight, contrast and space. The one exception is `glows`,
/// which Today's "At a glance" trio opts into (Isac's design, 2026-12-11):
/// a soft bloom in the arc's own colours, lit like the raised finish.
///
/// Three optional behaviours stay defaulted-off so callers like
/// `HeroMetricTrio` opt into the simple ring, while branded
/// surfaces like the adherence detail sheet opt in to the appear sweep +
/// celebration pulse. `GlassProgressBar` is the linear
/// counterpart for the same idea inside a row.
struct MetricRing<Center: View>: View {
    let progress: Double
    let diameter: CGFloat
    let strokeWidth: CGFloat
    let gradient: [Color]
    /// When set, a hatched "capacity used" band replaces the leading
    /// portion of the track. Mirrors Bevel's Strain ring where the
    /// striped section indicates "already spent today". Pass `nil` to
    /// disable.
    let hatchedFraction: Double?
    /// Sweeps the arc from 0 → `progress` once on appear via spring.
    /// Defaults off — the hero trio mounts with its values ready and
    /// doesn't want a flash. The protocol-score card uses it to draw
    /// the eye to the day's adherence.
    let appearAnimated: Bool
    /// When `progress` crosses 1.0 from below, briefly scale-pulses
    /// the centre content so a finished day reads as a moment, not
    /// just a number flip. Suppressed under Reduce Motion.
    let celebrateAtCompletion: Bool
    /// Draws the ring as a lit object: the track sunk as a groove, the arc
    /// raised off it with a sheen, a crest and a shadow cast by its leading
    /// end. Defaults off so flat rings stay flat until a screen opts in.
    let raised: Bool
    /// Seconds to hold the appear sweep, so a row of rings fills one after
    /// another instead of all at once.
    let appearDelay: Double
    /// Lays a soft bloom in the arc's own gradient under it. Only drawn
    /// with `raised`, and only while there is an arc to bloom.
    let glows: Bool
    /// How the arc travels to its value. Rings default to the app's smooth
    /// spring; a hero that fills like a charge passes `AppAnimation.charge`.
    let fillAnimation: Animation
    /// Content centred inside the ring, typically the value and its label.
    @ViewBuilder let center: () -> Center

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var animatedProgress: Double = 0
    @State private var hasAppeared = false
    @State private var completionTrigger = 0

    init(
        progress: Double,
        diameter: CGFloat = 100,
        strokeWidth: CGFloat = 11,
        gradient: [Color],
        hatchedFraction: Double? = nil,
        appearAnimated: Bool = false,
        celebrateAtCompletion: Bool = false,
        raised: Bool = false,
        appearDelay: Double = 0,
        glows: Bool = false,
        fillAnimation: Animation = AppAnimation.springSmooth,
        @ViewBuilder center: @escaping () -> Center
    ) {
        self.progress = progress.unitClamped
        self.diameter = diameter
        self.strokeWidth = strokeWidth
        self.gradient = gradient
        self.hatchedFraction = hatchedFraction.map(\.unitClamped)
        self.appearAnimated = appearAnimated
        self.celebrateAtCompletion = celebrateAtCompletion
        self.raised = raised
        self.appearDelay = appearDelay
        self.glows = glows
        self.fillAnimation = fillAnimation
        self.center = center
    }

    var body: some View {
        ZStack {
            // Track — the unfilled portion of the ring, so a low value
            // still reads as part of a whole in both schemes.
            track

            // Hatched capacity band (optional). Drawn on top of the
            // track but underneath the progress arc.
            if let hatched = hatchedFraction, hatched > 0 {
                hatchedArc(fraction: hatched)
            }

            // Progress arc.
            progressArc

            // Centres hold a short number, and `AppFont.scaled` has no
            // cap, so at accessibility sizes they shrink to fit inside the
            // stroke instead of spilling over it.
            center()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: centerSide, maxHeight: centerSide)
                .completionPulse(trigger: completionTrigger, isActive: celebrateAtCompletion && progress >= 1)
        }
        .frame(width: diameter, height: diameter)
        .onAppear { handleAppear() }
        .onChange(of: progress) { oldValue, newValue in
            handleProgressChange(from: oldValue, to: newValue)
        }
    }

    /// A raised ring sits in a groove: the track's own inner shadow is the
    /// wall the arc stands out of.
    @ViewBuilder
    private var track: some View {
        if raised {
            Circle().stroke(RaisedRingFinish.groove(AppColor.track, strokeWidth: strokeWidth), lineWidth: strokeWidth)
        } else {
            Circle().stroke(AppColor.track, lineWidth: strokeWidth)
        }
    }

    /// The square that fits inside the ring's inner edge.
    private var centerSide: CGFloat {
        max(0, (diameter - 2 * strokeWidth) * 0.75)
    }

    @ViewBuilder
    private var progressArc: some View {
        let renderedProgress = appearAnimated && !reduceMotion ? animatedProgress : progress
        let arc = Circle()
            .trim(from: 0, to: renderedProgress)
            .stroke(
                // Shifted back by the round cap's width: the start cap
                // reaches behind 0°, and an unshifted gradient paints it
                // in the last stop's colour.
                AngularGradient(
                    gradient: Gradient(colors: arcColors(closed: renderedProgress >= 1)),
                    center: .center,
                    startAngle: .degrees(-capDegrees),
                    endAngle: .degrees(360 - capDegrees)
                ),
                style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
            )
            .rotationEffect(.degrees(-90))
            .animation(AppAnimation.motionAware(fillAnimation, reduceMotion: reduceMotion), value: renderedProgress)

        if raised {
            ZStack {
                if glows, renderedProgress > 0 {
                    arc.ringGlow(strokeWidth: strokeWidth, colorScheme: colorScheme)
                }
                arc.appShadow(AppShadow.ringRaise)
                RaisedRingFinish(
                    progress: renderedProgress,
                    diameter: diameter,
                    strokeWidth: strokeWidth,
                    tipColor: color(at: renderedProgress)
                )
                .animation(AppAnimation.motionAware(fillAnimation, reduceMotion: reduceMotion), value: renderedProgress)
            }
        } else {
            arc
        }
    }

    /// The open gradient's colour where the arc ends, so the raised tip
    /// matches the stroke under it. The stops are spread evenly over the
    /// cap-shifted turn the angular gradient draws.
    private func color(at progress: Double) -> Color {
        guard let first = gradient.first else { return AppColor.track }
        guard gradient.count > 1 else { return first }
        let position = (progress + capDegrees / 360).unitClamped * Double(gradient.count - 1)
        let index = min(Int(position), gradient.count - 2)
        return gradient[index].mix(with: gradient[index + 1], by: position - Double(index))
    }

    /// The angle a round cap of `strokeWidth` spans on this ring.
    private var capDegrees: Double {
        RingGeometry.capDegrees(strokeWidth: strokeWidth, diameter: diameter)
    }

    /// A full ring's end cap lands on its start, so an open gradient shows
    /// a hard colour step at 12 o'clock and 100% reads like an arc that
    /// almost made it. Closing the gradient back to its first stop draws
    /// a seamless loop exactly when the goal is met.
    private func arcColors(closed: Bool) -> [Color] {
        guard closed, let first = gradient.first, gradient.count > 1 else { return gradient }
        return gradient + [first]
    }

    /// Drawn as a striped pattern over the same trim arc so it reads
    /// as part of the ring, not a separate overlay. Uses a fixed
    /// 4pt-on / 3pt-off dash so the stripes stay legible at every
    /// size.
    private func hatchedArc(fraction: Double) -> some View {
        Circle()
            .trim(from: 0, to: fraction)
            .stroke(
                gradient.first?.opacity(0.45) ?? AppColor.textPrimary.opacity(0.3),
                style: StrokeStyle(lineWidth: strokeWidth, lineCap: .butt, dash: [4, 3])
            )
            .rotationEffect(.degrees(-90))
    }

    // MARK: - Animation hooks
    //
    // Wired only when the caller opts in via `appearAnimated` /
    // `celebrateAtCompletion`. For the simple ring path (the hero
    // trio), `animatedProgress` is set once on appear and never
    // touched again — the body reads from `progress` directly.

    private func handleAppear() {
        guard appearAnimated else {
            animatedProgress = progress
            hasAppeared = true
            return
        }
        if hasAppeared {
            animatedProgress = progress
        } else {
            hasAppeared = true
            withAnimation(AppAnimation.motionAware(fillAnimation.delay(appearDelay), reduceMotion: reduceMotion)) {
                animatedProgress = progress
            }
        }
    }

    private func handleProgressChange(from old: Double, to new: Double) {
        if appearAnimated {
            withAnimation(AppAnimation.motionAware(fillAnimation, reduceMotion: reduceMotion)) {
                animatedProgress = new
            }
        }
        if celebrateAtCompletion, old < 1.0, new >= 1.0, !reduceMotion {
            completionTrigger &+= 1
        }
    }
}

// MARK: - Progress clamping

extension Double {
    /// Clamped to 0…1 for ring and bar fills, with NaN and infinities
    /// mapped to 0. `min(1, .nan)` returns 1, so a plain clamp would draw
    /// a 0/0 ratio as a full ring.
    var unitClamped: Double {
        isFinite ? Swift.min(Swift.max(self, 0), 1) : 0
    }
}

// MARK: - Empty-center convenience

extension MetricRing where Center == EmptyView {
    init(
        progress: Double,
        diameter: CGFloat = 100,
        strokeWidth: CGFloat = 11,
        gradient: [Color],
        hatchedFraction: Double? = nil,
        appearAnimated: Bool = false,
        celebrateAtCompletion: Bool = false,
        raised: Bool = false
    ) {
        self.init(
            progress: progress,
            diameter: diameter,
            strokeWidth: strokeWidth,
            gradient: gradient,
            hatchedFraction: hatchedFraction,
            appearAnimated: appearAnimated,
            celebrateAtCompletion: celebrateAtCompletion,
            raised: raised,
            center: { EmptyView() }
        )
    }
}

#Preview {
    ZStack {
        AppColor.background.ignoresSafeArea()
        HStack(spacing: Spacing.lg) {
            MetricRing(
                progress: 0.17,
                gradient: [Color.orange, Color.yellow],
                hatchedFraction: 0.30
            ) {
                Text("17%")
                    .font(AppFont.scaled(20, weight: .medium))
                    .foregroundStyle(.white)
            }
            MetricRing(
                progress: 0.85,
                gradient: [AppColor.accentDark, AppColor.accentPrimary, AppColor.accentLight],
                appearAnimated: true,
                celebrateAtCompletion: true
            ) {
                Text("85")
                    .font(AppFont.scaled(30, weight: .light, in: .large))
                    .foregroundStyle(.white)
            }
        }
    }
    .preferredColorScheme(.dark)
}

// MARK: - Raised finish

/// Light falling on a raised ring from the top left: a sheen over the
/// tube's near side fading to shade on its far side, a bright crest along
/// its centre, and the arc's leading end casting a shadow onto the track
/// ahead, the cue that makes the arc read as lying on top of it. Laid
/// over any arc drawn on a circle of `diameter` from 12 o'clock.
struct RaisedRingFinish: View {
    let progress: Double
    let diameter: CGFloat
    let strokeWidth: CGFloat
    let tipColor: Color

    /// Below this the arc is little more than its own caps, and a tip
    /// shadow would read as a smudge.
    private static let minTipProgress = 0.04

    var body: some View {
        ZStack {
            // An empty ring has no arc to light; a lit zero-length arc
            // would show as a dot at 12 o'clock.
            if progress > 0 {
                light
            }
        }
        // The stroke straddles the ring's path, so half of it lies outside
        // `diameter`. The light is laid over the whole stroke's box, or the
        // gradients stop at the path's box and cut a seam across the arc.
        .frame(width: diameter + strokeWidth, height: diameter + strokeWidth)
        .frame(width: diameter, height: diameter)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var light: some View {
        if progress > Self.minTipProgress, progress < 1 {
            tip
        }
        LinearGradient(
            colors: [AppColor.ringSheen, .clear, AppColor.ringShade],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .mask { arc(width: strokeWidth) }
        LinearGradient(
            colors: [AppColor.ringCrest, .clear],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .mask { crest }
    }

    /// A narrow, softened highlight that stops short of both caps, so it
    /// reads as light on a rounded tube rather than a painted stripe.
    private var crest: some View {
        let fade = RingGeometry.capDegrees(strokeWidth: strokeWidth, diameter: diameter) / 360 * 2
        return Circle()
            .inset(by: strokeWidth / 2)
            .trim(from: fade, to: max(fade, progress - fade))
            .stroke(style: StrokeStyle(lineWidth: strokeWidth * 0.22, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .blur(radius: strokeWidth * 0.08)
    }

    /// A track sunk into the card: a shadow under its upper wall and a
    /// faint lit lower lip. Shared with rings that draw their own track.
    static func groove<S: ShapeStyle>(_ track: S, strokeWidth: CGFloat) -> some ShapeStyle {
        track
            .shadow(.inner(color: AppColor.ringGroove, radius: strokeWidth * 0.12, y: strokeWidth * 0.14))
            .shadow(.inner(color: AppColor.ringGrooveLip, radius: strokeWidth * 0.06, y: -strokeWidth * 0.06))
    }

    private func arc(width: CGFloat) -> some View {
        Circle()
            .inset(by: strokeWidth / 2)
            .trim(from: 0, to: progress)
            .stroke(style: StrokeStyle(lineWidth: width, lineCap: .round))
            .rotationEffect(.degrees(-90))
    }

    /// The end cap redrawn on top of the arc so it can throw its shadow a
    /// little way along the direction of travel.
    private var tip: some View {
        let angle = progress * 2 * .pi
        let radius = diameter / 2
        let centre = radius + strokeWidth / 2
        let reach = strokeWidth * 0.2
        let shadow = AppShadow.ringTip
        return Circle()
            .fill(tipColor)
            .frame(width: strokeWidth, height: strokeWidth)
            .shadow(color: shadow.color, radius: shadow.radius, x: cos(angle) * reach, y: sin(angle) * reach)
            .position(x: centre + sin(angle) * radius, y: centre - cos(angle) * radius)
            .mask { shadowOnly }
    }

    /// Everything but the stroke, so the tip's disc only casts its shadow
    /// ahead and never sits on the cap as a second, differently lit coin.
    private var shadowOnly: some View {
        Rectangle()
            .overlay { arc(width: strokeWidth).blendMode(.destinationOut) }
            .compositingGroup()
    }
}

/// `MetricRing(glows:)`. The bloom reaches about one stroke width past the
/// arc. On the near-black dark card it is the depth cue; on the pale light
/// card a dark-weight bloom would read as a smudge, so it stays faint there.
private enum RingGlow {
    static let spread: CGFloat = 0.8
    static let opacityDark = 0.45
    static let opacityLight = 0.3
}

extension View {
    /// A soft bloom of this arc, drawn under the arc itself. Only the
    /// glance-language rings use it (MetricRing `glows`, the Meals rings).
    func ringGlow(strokeWidth: CGFloat, colorScheme: ColorScheme) -> some View {
        blur(radius: strokeWidth * RingGlow.spread)
            .opacity(colorScheme == .dark ? RingGlow.opacityDark : RingGlow.opacityLight)
            .accessibilityHidden(true)
    }
}

/// Geometry shared by the gradient rings.
enum RingGeometry {
    /// Degrees of arc a round cap covers on a ring of `diameter`: half the
    /// stroke width, measured along the stroke's centre line.
    static func capDegrees(strokeWidth: CGFloat, diameter: CGFloat) -> Double {
        guard diameter > 0 else { return 0 }
        return Double(strokeWidth / 2 / (.pi * diameter) * 360)
    }
}
