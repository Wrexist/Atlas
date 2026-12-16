import Charts
import SwiftUI

/// Today's body stress on the Energy sheet, right under the energy curve
/// it drains: the level now, the day's average and time in High, one bar
/// per still 5-minute slot, and why — heart rate and HRV against the
/// user's own normal. One accent: calm slots are grey, Raised is a faint
/// accent and High the full one, so the eye goes straight to the tense
/// stretches.
struct StressDaySection: View {
    let day: StressEngine.Day
    /// Today's check-in mood, 1–5. Felt and measured stress agree only
    /// loosely, so they are set side by side, never blended.
    var feltMood: Int?
    /// Last night's vitals rose together (`IllnessWatchEngine`): a raised
    /// heart rate today may be the body fighting something, not stress.
    var fightingIllness = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsBreathing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Stress today")
                .font(AppFont.scaled(11, weight: .semibold))
                .textCase(.uppercase)
                .tracking(1.0)
                .foregroundStyle(AppColor.textSecondary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Spacing.md) {
                switch day.status {
                case .ready:
                    figures
                    chart
                        .frame(height: 110)
                        .accessibilityHidden(true)
                    reasons
                    breatheButton
                case .calibrating(let days):
                    calibrating(days: days)
                }
                (day.slots.contains { $0.state == .recovering }
                    ? Text("Measured only while you sit still. Walking, workouts and the time after them (the grey strip along the bottom) are left out, so this is your body's stress, not how busy you were.")
                    : Text("Measured only while you sit still. Walking, workouts and the time after them are left out, so this is your body's stress, not how busy you were."))
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Spacing.md)
            .glanceSurface(cornerRadius: Spacing.cardCornerRadius)
            .accessibilityElement(children: .contain)
        }
        .accessibilityIdentifier("stress-day")
        .sheet(isPresented: $showsBreathing) { BreathingSessionView() }
    }

    /// Something to do about it, there and then. A full button only while
    /// stress is Raised or High; on a calm moment a quiet link, so the
    /// sheet never pushes breathing at someone who is fine.
    @ViewBuilder
    private var breatheButton: some View {
        let label = Label("Slow breathing, 1 or 3 min", systemImage: "wind")
        if isTense {
            Button { showsBreathing = true } label: {
                label
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                    .glassControl(.capsule)
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.96))
            .accessibilityIdentifier("stress-breathe")
        } else {
            Button { showsBreathing = true } label: {
                HStack(spacing: Spacing.xs) {
                    label
                    Image(systemName: "chevron.right")
                        .font(AppFont.caption2.weight(.semibold))
                        .foregroundStyle(AppColor.textTertiary)
                        .accessibilityHidden(true)
                }
                .font(AppFont.footnote.weight(.medium))
                .foregroundStyle(AppColor.textSecondary)
                .frame(minHeight: Spacing.minimumHitTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.96))
            .accessibilityLabel(Text("Slow breathing, 1 or 3 min"))
            .accessibilityIdentifier("stress-breathe")
        }
    }

    private var isTense: Bool {
        day.current?.zone == .raised || day.current?.zone == .high
    }

    // MARK: - Figures

    @ViewBuilder
    private var figures: some View {
        let items = figureItems
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                ForEach(items.indices, id: \.self) { figure(items[$0]) }
            }
        } else {
            HStack(alignment: .top, spacing: Spacing.md) {
                ForEach(items.indices, id: \.self) {
                    figure(items[$0]).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var figureItems: [(value: Text, label: Text, high: Bool)] {
        var items: [(Text, Text, Bool)] = []
        if let current = day.current {
            items.append((Self.name(current.zone), Text("Now, level \(current.level)"), current.zone == .high))
        }
        if let average = day.average {
            items.append((Text("\(average)"), Text("Average today"), false))
        }
        items.append((Text("\(day.minutes[.high] ?? 0) min"), Text("In High"), false))
        return items.map { (value: $0.0, label: $0.1, high: $0.2) }
    }

    private func figure(_ item: (value: Text, label: Text, high: Bool)) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            item.value
                .font(AppFont.scaled(20, weight: .medium))
                .foregroundStyle(item.high ? AppColor.accentPrimary : AppColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            item.label
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    // MARK: - Chart

    private var recoveringSlots: [StressEngine.Slot] { day.slots.filter { $0.state == .recovering } }
    private var scoredSlots: [StressEngine.Slot] { day.slots.filter { $0.level != nil } }
    private static let axisLevels: [Int] = [StressEngine.Zone.raised.floor, StressEngine.Zone.high.floor]

    private var chart: some View {
        Chart {
            ForEach(recoveringSlots, id: \.start) { slot in
                Self.recoveringMark(slot)
            }
            ForEach(scoredSlots, id: \.start) { slot in
                Self.levelMark(slot)
            }
            Self.baselineMark
            ForEach(day.breathing, id: \.interval.start) { session in
                Self.breathingMark(session.interval.start)
            }
            if let now = day.current?.at {
                Self.nowMark(now)
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis { Self.yAxis }
        .chartXAxis { Self.xAxis }
    }

    private static func recoveringMark(_ slot: StressEngine.Slot) -> some ChartContent {
        let end: Date = slot.start.addingTimeInterval(StressEngine.slotSeconds)
        let bottom: Int = 0
        // A low strip along the floor: it marks the time, never reads as a level.
        let top: Int = recoveringStripTop
        let fill: Color = AppColor.track.opacity(0.6)
        let mark: RectangleMark = RectangleMark(
            xStart: .value("Start", slot.start),
            xEnd: .value("End", end),
            yStart: .value("Bottom", bottom),
            yEnd: .value("Top", top)
        )
        return mark.foregroundStyle(fill)
    }

    private static let recoveringStripTop = 6

    private static var baselineMark: some ChartContent {
        RuleMark(y: .value("Floor", 0))
            .lineStyle(StrokeStyle(lineWidth: 0.5))
            .foregroundStyle(AppColor.track)
    }

    private static func breathingMark(_ start: Date) -> some ChartContent {
        RuleMark(x: .value("Breathing", start))
            .lineStyle(StrokeStyle(lineWidth: 1))
            .foregroundStyle(AppColor.textSecondary)
            .annotation(position: .top, spacing: 2) {
                Image(systemName: "wind")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
    }

    private static func nowMark(_ now: Date) -> some ChartContent {
        RuleMark(x: .value("Now", now))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
            .foregroundStyle(AppColor.textTertiary)
    }

    private static func levelMark(_ slot: StressEngine.Slot) -> some ChartContent {
        let end: Date = slot.start.addingTimeInterval(StressEngine.slotSeconds * 0.9)
        let level: Int = slot.level ?? 0
        let bottom: Int = 0
        let fill: Color = Self.color(slot.zone)
        let mark: RectangleMark = RectangleMark(
            xStart: .value("Start", slot.start),
            xEnd: .value("End", end),
            yStart: .value("Bottom", bottom),
            yEnd: .value("Level", level)
        )
        return mark.foregroundStyle(fill).cornerRadius(1)
    }

    private static var yAxis: some AxisContent {
        AxisMarks(position: .trailing, values: axisLevels) { value in
            AxisGridLine().foregroundStyle(AppColor.track)
            AxisValueLabel {
                if let level = value.as(Int.self) {
                    zoneLabel(level)
                }
            }
        }
    }

    private static func zoneLabel(_ level: Int) -> some View {
        name(StressEngine.Zone.of(level: level))
            .font(AppFont.caption2)
            .foregroundStyle(AppColor.textTertiary)
    }

    private static var xAxis: some AxisContent {
        // Every second hour, two digits, so the span reads at a glance.
        AxisMarks(values: .stride(by: .hour, count: 2)) { _ in
            AxisValueLabel(format: .dateTime.hour(.defaultDigits(amPM: .abbreviated)))
                .foregroundStyle(AppColor.textTertiary)
        }
    }

    private static func color(_ zone: StressEngine.Zone?) -> Color {
        switch zone {
        case .high: AppColor.accentPrimary
        case .raised: AppColor.accentPrimary.opacity(0.45)
        case .calm, .rest, nil: AppColor.chartHistory
        }
    }

    // MARK: - Why

    @ViewBuilder
    private var reasons: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if fightingIllness {
                reason(icon: "thermometer.medium", text: Text("Your vitals rose last night. A higher heart rate today may be your body fighting something off, not stress."))
            }
            if let current = day.current {
                reason(icon: "heart.fill", text: heartRateText(current.heartRateAbove))
            }
            if let earlier = earlierHighText {
                reason(icon: "clock", text: earlier)
            }
            if let hrv = day.latestHRV, let normal = day.hrvMedian {
                reason(icon: "waveform.path.ecg", text: day.hrvIsRMSSD
                    ? Text("Latest HRV (RMSSD, beat to beat) \(Int(hrv.rounded())) ms, your daytime normal \(Int(normal.rounded())) ms")
                    : Text("Latest HRV \(Int(hrv.rounded())) ms, your daytime normal \(Int(normal.rounded())) ms"))
            }
            ForEach(day.breathing.suffix(3), id: \.interval.start) { session in
                reason(icon: "wind", text: Self.breathingText(session))
            }
            ForEach(day.explainedCauses, id: \.self) { cause in
                reason(icon: Self.icon(cause), text: Self.explainedText(cause))
            }
            if let mismatch = StressEngine.mismatch(day, feltMood: feltMood) {
                reason(icon: "person.fill.questionmark", text: Self.mismatchText(mismatch))
            }
            if let readings = day.stillReadings {
                reason(icon: "chart.bar.xaxis", text: readings < Self.thinReadings
                    ? Text("Only \(readings) heart-rate readings while still so far today, so this is a rough read")
                    : Text("From \(readings) heart-rate readings while you sat still"))
            }
        }
    }

    private static func breathingText(_ session: BreathingEffectEngine.Session) -> Text {
        let time = session.interval.start.formatted(date: .omitted, time: .shortened)
        if let before = session.before, let after = session.after {
            return Text("Slow breathing at \(time): heart rate \(before) → \(after) bpm")
        }
        return Text("Slow breathing at \(time): heart rate after shows once your watch reads it")
    }

    /// Fewer still readings than this and the sheet says the read is rough.
    static let thinReadings = 12

    private static func icon(_ cause: StressEngine.Cause) -> String {
        switch cause {
        case .meal: "fork.knife"
        case .alcohol: "wineglass"
        case .heat: "thermometer.sun"
        }
    }

    private static func explainedText(_ cause: StressEngine.Cause) -> Text {
        switch cause {
        case .meal: Text("Left out for 90 min after a big meal: digesting lifts heart rate too")
        case .alcohol: Text("Left out while alcohol clears: it lifts heart rate too")
        case .heat: Text("Left out for an hour after sauna or heat: cooling down lifts heart rate too")
        }
    }

    private static func mismatchText(_ mismatch: StressEngine.Mismatch) -> Text {
        switch mismatch {
        case .feltStressedBodyCalm:
            Text("You noted a tough day while your body stayed calm. Both count: the watch only sees what reaches your heart.")
        case .bodyStressedFeltFine:
            Text("Your body ran high while you felt fine. Body and feelings often disagree, and both are real.")
        }
    }

    /// Calm now after High earlier: say so in the past tense, so the sheet
    /// never reads as calm and tense at once.
    private var earlierHighText: Text? {
        let high = day.minutes[.high] ?? 0
        guard high > 0, !isTense else { return nil }
        return Text("Earlier today: \(high) min in High while sitting still")
    }

    private func heartRateText(_ above: Double) -> Text {
        let bpm = Int(above.rounded())
        if bpm > 0 { return Text("Heart rate while still \(bpm) bpm above your normal") }
        if bpm < 0 { return Text("Heart rate while still \(-bpm) bpm below your normal") }
        return Text("Heart rate while still right at your normal")
    }

    private func reason(icon: String, text: Text) -> some View {
        Label {
            text
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon)
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .accessibilityHidden(true)
        }
    }

    private func calibrating(days: Int) -> some View {
        Text("Learning your normal: \(days) of \(StressEngine.minBaselineDays) days with still heart rate from your watch.")
            .font(AppFont.subheadline)
            .foregroundStyle(AppColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Zone names, apart from Recovery's words so "Rest" never reads as
    /// the morning's Recovery score.
    static func name(_ zone: StressEngine.Zone) -> Text {
        switch zone {
        case .rest: Text("Rest", comment: "Stress zone: lowest")
        case .calm: Text("Calm", comment: "Stress zone")
        case .raised: Text("Raised", comment: "Stress zone")
        case .high: Text("High", comment: "Stress zone: highest")
        }
    }
}
