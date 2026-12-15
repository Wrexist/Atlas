import SwiftUI

/// A day of work and sleep on a 24-hour dial, the way the Clock app shows
/// a sleep schedule: the night in violet, the shift in the accent with
/// its break left open, the trips either side in a lighter accent. The
/// arcs draw in on appear and glide to the next day when the day changes.
/// With `onDrag`, knobs at the ends of the night and the shift can be
/// dragged around the dial; the ring reports each snapped minute and the
/// last one when the finger lifts.
struct DayRing<Center: View>: View {
    typealias Handle = DayRingDragEngine.Handle

    let day: DayRingEngine.Day
    /// The minute of the clock to mark as now; nil on another day.
    var now: Int?
    var handles: [Handle: Int] = [:]
    var onDrag: ((Handle, Int, _ isFinal: Bool) -> Void)?
    @ViewBuilder let center: () -> Center

    @State private var drawn = false

    static var lineWidth: CGFloat { 22 }

    var body: some View {
        ZStack {
            Circle()
                .stroke(AppColor.track, lineWidth: Self.lineWidth)
                .padding(Self.lineWidth / 2)
            ForEach(day.arcs) { arc in
                RingArc(start: Self.turns(arc.start), length: drawn ? Self.turns(arc.length) : 0)
                    .stroke(arc.kind.color, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .butt))
                    .padding(Self.lineWidth / 2)
                    .transition(.opacity)
            }
            HourMarks()
                .padding(Self.lineWidth + Spacing.sm)
            if let now {
                NowMark(turns: Self.turns(now), length: Self.lineWidth + Spacing.xs)
                    .padding(Self.lineWidth / 2)
            }
            center()
                .padding(Self.lineWidth + Spacing.xxl)
            if let onDrag, drawn {
                RingKnobs(handles: handles, inset: Self.lineWidth / 2, onDrag: onDrag)
                    .transition(.opacity)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .appAnimation(AppAnimation.springSmooth, value: day)
        .onAppear { AppAnimation.with(AppAnimation.draw) { drawn = true } }
    }

    static func turns(_ minutes: Int) -> Double {
        Double(minutes) / Double(DayRingEngine.dayMinutes)
    }
}

/// The draggable ends of the night and the shift. A knob follows the
/// finger in snapped steps with a tick of haptics on each, and grows
/// while it is held so it reads as picked up.
private struct RingKnobs: View {
    typealias Handle = DayRingDragEngine.Handle

    let handles: [Handle: Int]
    let inset: CGFloat
    let onDrag: (Handle, Int, Bool) -> Void

    @State private var held: Handle?
    @State private var heldMinute = 0
    @State private var moved = false

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            let middle = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let radius = size / 2 - inset
            ZStack {
                ForEach(Handle.allCases.filter { handles[$0] != nil }, id: \.self) { handle in
                    let minute = held == handle ? heldMinute : handles[handle] ?? 0
                    RingKnob(handle: handle, isHeld: held == handle)
                        .position(Self.point(minute, middle: middle, radius: radius))
                        .gesture(drag(handle, middle: middle))
                        .appAnimation(AppAnimation.springSnappy, value: minute)
                }
            }
            .coordinateSpace(.named(Self.space))
        }
        .accessibilityHidden(true)
    }

    private static let space = "day-ring-knobs"

    private func drag(_ handle: Handle, middle: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let minute = DayRingDragEngine.minute(turns: Self.turns(at: value.location, middle: middle), step: handle.step)
                if held != handle {
                    // Picked up where it sits, so a touch alone changes nothing.
                    held = handle
                    heldMinute = handles[handle] ?? minute
                    moved = false
                    Haptics.selection()
                }
                if minute != heldMinute {
                    heldMinute = minute
                    moved = true
                    Haptics.selection()
                    onDrag(handle, minute, false)
                }
            }
            .onEnded { _ in
                if moved { onDrag(handle, heldMinute, true) }
                held = nil
            }
    }

    /// Turns clockwise from the top of the dial to `point`.
    private static func turns(at point: CGPoint, middle: CGPoint) -> Double {
        let angle = atan2(Double(point.x - middle.x), Double(middle.y - point.y))
        return angle / (2 * .pi)
    }

    private static func point(_ minute: Int, middle: CGPoint, radius: CGFloat) -> CGPoint {
        let angle = Double(minute) / Double(DayRingEngine.dayMinutes) * 2 * .pi
        return CGPoint(x: middle.x + radius * CGFloat(sin(angle)), y: middle.y - radius * CGFloat(cos(angle)))
    }
}

private struct RingKnob: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let handle: DayRingDragEngine.Handle
    let isHeld: Bool

    var body: some View {
        Image(systemName: icon)
            .font(AppFont.scaled(13, weight: .bold, in: min(dynamicTypeSize, .xxxLarge)))
            .foregroundStyle(AppColor.onAccent)
            .frame(width: 32, height: 32)
            .background(Circle().fill(tint))
            .overlay(Circle().strokeBorder(AppColor.onAccent.opacity(0.9), lineWidth: 2))
            .appShadow(AppShadow.ringRaise)
            .scaleEffect(isHeld ? 1.2 : 1)
            .appAnimation(AppAnimation.quick, value: isHeld)
            .minimumHitArea()
    }

    private var icon: String {
        switch handle {
        case .bedtime:   "moon.fill"
        case .wake:      "alarm.fill"
        case .workStart: "briefcase.fill"
        case .workEnd:   "house.fill"
        }
    }

    private var tint: Color {
        handle.isSleep ? DayRingEngine.Kind.sleep.color : DayRingEngine.Kind.work.color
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

/// Hour ticks inside the dial, a moon at midnight and a sun at noon, so
/// the clock reads without numbers in any language.
private struct HourMarks: View {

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
                Image(systemName: "moon.fill")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .offset(y: -radius + 8)
                Image(systemName: "sun.max.fill")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .offset(y: radius - 8)
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

/// Where the clock is now: a short hand across the ring, like a watch
/// face's, so it reads as a time and not as a handle.
private struct NowMark: View {
    let turns: Double
    let length: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let radius = min(proxy.size.width, proxy.size.height) / 2
            Capsule()
                .fill(AppColor.textPrimary)
                .frame(width: 2, height: length)
                .overlay(alignment: .top) {
                    Circle()
                        .fill(AppColor.textPrimary)
                        .frame(width: 7, height: 7)
                        .offset(y: -3.5)
                }
                .offset(y: -radius)
                .rotationEffect(.radians(turns * 2 * .pi))
                .frame(width: proxy.size.width, height: proxy.size.height)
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
            if day.arc(.pause) != nil { item(.pause, "Break") }
        }
        .font(AppFont.footnote)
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
        case .pause: AppColor.textTertiary.opacity(0.55)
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
