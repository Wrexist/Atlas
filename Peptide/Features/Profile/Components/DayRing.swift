import SwiftUI

/// A day of work and sleep on a 24-hour dial, the way the Clock app shows
/// a sleep schedule: the night in violet, the shift in the accent with
/// its break left open, the trips either side in a lighter accent. The
/// arcs draw in on appear and glide to the next day when the day changes.
struct DayRing<Center: View>: View {
    let day: DayRingEngine.Day
    /// The minute of the clock to mark as now; nil on another day.
    var now: Int?
    @ViewBuilder let center: () -> Center

    @State private var drawn = false

    static var lineWidth: CGFloat { 22 }

    var body: some View {
        ZStack {
            Circle()
                .stroke(AppColor.track, lineWidth: Self.lineWidth)
                .padding(Self.lineWidth / 2)
            ForEach(day.arcs.filter { $0.kind != .pause }) { arc in
                RingArc(start: Self.turns(arc.start), length: drawn ? Self.turns(arc.length) : 0)
                    .stroke(arc.kind.color, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .butt))
                    .padding(Self.lineWidth / 2)
                    .transition(.opacity)
            }
            HourMarks()
                .padding(Self.lineWidth + Spacing.sm)
            if let now {
                NowDot(turns: Self.turns(now))
                    .padding(Self.lineWidth / 2)
            }
            center()
                .padding(Self.lineWidth + Spacing.xxxl)
        }
        .aspectRatio(1, contentMode: .fit)
        .appAnimation(AppAnimation.springSmooth, value: day)
        .onAppear { AppAnimation.with(AppAnimation.draw) { drawn = true } }
    }

    static func turns(_ minutes: Int) -> Double {
        Double(minutes) / Double(DayRingEngine.dayMinutes)
    }
}

/// An arc of the dial, from `start` for `length`, both in turns from
/// midnight at the top. Both animate, so a shift slides and stretches
/// into the next day's.
private struct RingArc: Shape {
    var start: Double
    var length: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(start, length) }
        set {
            start = newValue.first
            length = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard length > 0 else { return path }
        let from = Angle.degrees(start * 360 - 90)
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: min(rect.width, rect.height) / 2,
            startAngle: from,
            endAngle: from + .degrees(length * 360),
            clockwise: false
        )
        return path
    }
}

/// Hour ticks inside the dial, and a glyph at midnight, six, noon and
/// eighteen so the clock reads without numbers in any language.
private struct HourMarks: View {
    private static let glyphs = ["moon.fill", "sunrise.fill", "sun.max.fill", "sunset.fill"]

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            let radius = size / 2
            ZStack {
                ForEach(0..<24, id: \.self) { hour in
                    if hour % 6 != 0 {
                        Capsule()
                            .fill(AppColor.textTertiary.opacity(hour % 3 == 0 ? 0.6 : 0.3))
                            .frame(width: 1.5, height: hour % 3 == 0 ? 6 : 4)
                            .offset(y: -radius + 4)
                            .rotationEffect(.degrees(Double(hour) * 15))
                    }
                }
                ForEach(0..<4, id: \.self) { quarter in
                    Image(systemName: Self.glyphs[quarter])
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(AppColor.textTertiary)
                        .offset(Self.offset(quarter: quarter, radius: radius - 6))
                }
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }

    private static func offset(quarter: Int, radius: CGFloat) -> CGSize {
        switch quarter {
        case 0: CGSize(width: 0, height: -radius)
        case 1: CGSize(width: radius, height: 0)
        case 2: CGSize(width: 0, height: radius)
        default: CGSize(width: -radius, height: 0)
        }
    }
}

/// Where the clock is now, on the ring itself.
private struct NowDot: View {
    let turns: Double

    var body: some View {
        GeometryReader { proxy in
            let radius = min(proxy.size.width, proxy.size.height) / 2
            let angle = turns * 2 * .pi - .pi / 2
            Circle()
                .fill(AppColor.textPrimary)
                .frame(width: 10, height: 10)
                .overlay { Circle().stroke(AppColor.background, lineWidth: 2) }
                .position(x: proxy.size.width / 2 + radius * CGFloat(cos(angle)), y: proxy.size.height / 2 + radius * CGFloat(sin(angle)))
        }
        .accessibilityHidden(true)
    }
}

/// The colour key under the ring: only the kinds the day shows.
struct DayRingLegend: View {
    let day: DayRingEngine.Day

    var body: some View {
        HStack(spacing: Spacing.lg) {
            item(.sleep, "Sleep")
            if day.arcs.contains(where: { $0.kind.isWork }) { item(.work, "Work") }
            if day.arcs.contains(where: { $0.kind.isCommute }) { item(.commuteIn, "Travel") }
            if day.arc(.pause) != nil {
                HStack(spacing: Spacing.xs) {
                    Circle()
                        .strokeBorder(AppColor.textTertiary, lineWidth: 1.5)
                        .frame(width: 8, height: 8)
                    Text("Break")
                }
            }
        }
        .font(AppFont.caption2)
        .foregroundStyle(AppColor.textSecondary)
        .accessibilityHidden(true)
    }

    private func item(_ kind: DayRingEngine.Kind, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: Spacing.xs) {
            Circle()
                .fill(kind.color)
                .frame(width: 8, height: 8)
            Text(title)
        }
    }
}

extension DayRingEngine.Kind {
    var color: Color {
        switch self {
        case .sleep: AppColor.sleepCore
        case .nightShift, .work, .workAfterBreak: AppColor.accentPrimary
        case .nightCommute, .commuteIn, .commuteOut: AppColor.accentPrimary.opacity(0.4)
        case .pause: .clear
        }
    }
}

#Preview {
    DayRing(
        day: DayRingEngine.day(
            today: .standard,
            yesterday: nil,
            commute: 30,
            bedtime: 23 * 60,
            sleep: 480,
            morning: 60
        ),
        now: 10 * 60
    ) {
        Text(verbatim: "08:00–17:00")
            .font(AppFont.title3)
    }
    .frame(width: 260)
    .padding(Spacing.screenPadding)
    .background(AppColor.background)
}
