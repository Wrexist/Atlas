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
                Text("Measured only while you sit still. Walking, workouts and the time after them are left out, so this is your body's stress, not how busy you were.")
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

    /// Something to do about it, there and then.
    private var breatheButton: some View {
        Button { showsBreathing = true } label: {
            Label("Slow breathing, 1 or 3 min", systemImage: "wind")
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.accentPrimary)
                .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                .glassControl(.capsule)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.96))
        .accessibilityIdentifier("stress-breathe")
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
            items.append((Self.name(current.zone), Text("Now · \(current.level)"), current.zone == .high))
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
        }
        .chartYScale(domain: 0...100)
        .chartYAxis { Self.yAxis }
        .chartXAxis { Self.xAxis }
    }

    private static func recoveringMark(_ slot: StressEngine.Slot) -> some ChartContent {
        let end: Date = slot.start.addingTimeInterval(StressEngine.slotSeconds)
        let bottom: Int = 0
        let top: Int = 100
        let fill: Color = AppColor.track.opacity(0.35)
        let mark: RectangleMark = RectangleMark(
            xStart: .value("Start", slot.start),
            xEnd: .value("End", end),
            yStart: .value("Bottom", bottom),
            yEnd: .value("Top", top)
        )
        return mark.foregroundStyle(fill)
    }

    private static func levelMark(_ slot: StressEngine.Slot) -> some ChartContent {
        let end: Date = slot.start.addingTimeInterval(StressEngine.slotSeconds * 0.8)
        let level: Int = slot.level ?? 0
        let bottom: Int = 0
        let fill: Color = Self.color(slot.zone)
        let mark: RectangleMark = RectangleMark(
            xStart: .value("Start", slot.start),
            xEnd: .value("End", end),
            yStart: .value("Bottom", bottom),
            yEnd: .value("Level", level)
        )
        return mark.foregroundStyle(fill)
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
        // Every third hour, two digits, so no label clips at the edge as "0" or "…".
        AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
            AxisValueLabel(format: .dateTime.hour(.twoDigits(amPM: .omitted)), collisionResolution: .greedy)
                .foregroundStyle(AppColor.textTertiary)
        }
    }

    private static func color(_ zone: StressEngine.Zone?) -> Color {
        switch zone {
        case .high: AppColor.accentPrimary
        case .raised: AppColor.accentPrimary.opacity(0.45)
        case .calm, .rest, nil: AppColor.textTertiary.opacity(0.5)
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
            if let hrv = day.latestHRV, let normal = day.hrvMedian {
                reason(icon: "waveform.path.ecg", text: Text("Latest HRV \(Int(hrv.rounded())) ms, your daytime normal \(Int(normal.rounded())) ms"))
            }
            if let mismatch = StressEngine.mismatch(day, feltMood: feltMood) {
                reason(icon: "person.fill.questionmark", text: Self.mismatchText(mismatch))
            }
            if day.slots.contains(where: { $0.state == .recovering }) {
                reason(icon: "figure.cooldown", text: Text("Shaded: settling after a workout"))
            }
        }
    }

    private static func mismatchText(_ mismatch: StressEngine.Mismatch) -> Text {
        switch mismatch {
        case .feltStressedBodyCalm:
            Text("You noted a tough day while your body stayed calm. Both count: the watch only sees what reaches your heart.")
        case .bodyStressedFeltFine:
            Text("Your body ran high while you felt fine. Stress can sit in the body before you notice it.")
        }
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
