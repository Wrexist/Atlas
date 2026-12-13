import SwiftUI

/// "Movement" on the Biology tab: the week's exercise minutes from Apple
/// Watch as seven bars against the user's own goal, with stand hours and
/// active days under them. The parent shows it only once `load()` finds
/// any movement.
struct MovementSection: View {
    let summary: MovementEngine.Summary

    /// Width of the ring row, measured so the rings shrink to fit on
    /// small phones instead of clipping. Zero until first layout.
    @State private var rowWidth: CGFloat = 0

    private static let maxRingDiameter: CGFloat = 88
    private static let strokeRatio: CGFloat = 9 / 96
    private static let tileSpacing = Spacing.md

    private var ringDiameter: CGFloat {
        guard rowWidth > 0 else { return Self.maxRingDiameter }
        return min(Self.maxRingDiameter, (rowWidth - 2 * Self.tileSpacing) / 3)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HomeSectionHeader(title: "Movement", subtitle: "Apple Watch, last 7 days", marked: true)
            VStack(alignment: .leading, spacing: Spacing.lg) {
                rings
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
                WeekBars(week: summary.week, goal: summary.exerciseGoal)
                    .frame(height: 96)
                if let footnote {
                    Text(footnote)
                        .font(AppFont.scaled(13))
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Spacing.cardPadding)
            .glanceSurface()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("movement-card")
        }
        .biologyCardReveal()
    }

    // MARK: - Rings

    /// Today's exercise and stand hours, and the week's active days, as
    /// three glance rings filling left to right, one beat apart.
    private var rings: some View {
        HStack(alignment: .top, spacing: Self.tileSpacing) {
            exerciseRing
            if let today = summary.today {
                ring(
                    done: Int(today.standHours),
                    goal: Int(today.standGoal),
                    icon: "figure.stand",
                    label: "Stand hours",
                    order: 1
                )
                .accessibilityLabel(Text("Stand hours today, \(Int(today.standHours)) of \(Int(today.standGoal))"))
            }
            ring(
                done: summary.activeDays,
                goal: summary.daysWithData,
                icon: "flame.fill",
                label: "Active days",
                order: 2
            )
            .accessibilityLabel(Text("Active days, \(summary.activeDays) of \(summary.daysWithData)"))
        }
    }

    /// No summary yet today is unknown, not zero: the ring stays empty
    /// and reads a dash.
    private var exerciseRing: some View {
        let minutes = summary.today.map { Int($0.exerciseMinutes.rounded()) }
        let goal = summary.today?.exerciseGoal ?? summary.exerciseGoal
        let progress = minutes.map { goal > 0 ? min(1, Double($0) / goal) : 0 } ?? 0
        return GlanceRingTile(
            progress: progress,
            diameter: ringDiameter,
            strokeWidth: ringDiameter * Self.strokeRatio,
            gradient: Self.gradient,
            tint: (minutes ?? 0) > 0 ? AppColor.accentPrimary : nil,
            icon: "figure.run",
            label: "Exercise minutes",
            celebrates: true
        ) {
            if let minutes {
                CountUpNumber(value: minutes) { Text("\($0) min") }
            } else {
                Text(verbatim: "—").foregroundStyle(AppColor.textSecondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(minutes.map {
            Text("Exercise today, \($0) of \(Int(goal)) minutes")
        } ?? Text("Exercise today, no data yet"))
    }

    private func ring(done: Int, goal: Int, icon: String, label: LocalizedStringKey, order: Int) -> some View {
        let delay = Double(order) * AppAnimation.sectionDelay * 2
        return GlanceRingTile(
            progress: goal > 0 ? min(1, Double(done) / Double(goal)) : 0,
            diameter: ringDiameter,
            strokeWidth: ringDiameter * Self.strokeRatio,
            gradient: Self.gradient,
            tint: done > 0 ? AppColor.accentPrimary : nil,
            icon: icon,
            label: label,
            delay: delay,
            celebrates: true
        ) {
            CountUpNumber(value: done, delay: delay) { Text("\($0)/\(goal)") }
        }
        .accessibilityElement(children: .ignore)
    }

    private static let gradient = [AppColor.accentLight, AppColor.accentPrimary]

    /// The goal and the week's average under the bars, the context the
    /// rings leave out.
    private var footnote: String? {
        let goal = String(localized: "Goal \(Self.minutes(summary.exerciseGoal)) a day")
        guard let average = summary.averageExercise else { return goal }
        return "\(goal) · \(String(localized: "Avg \(Self.minutes(average)) a day"))"
    }

    // MARK: - Loading

    static func load(now: Date = .now) async -> MovementEngine.Summary? {
        let days = await HealthKitService.shared.movementDays(days: MovementEngine.weekDays)
        return MovementEngine.summary(days: days, now: now, calendar: .current)
    }

    static var demoSummary: MovementEngine.Summary? {
        let minutes: [Double] = [42, 18, 64, 31, 0, 55, 26]
        let stand: [Double] = [11, 9, 12, 10, 7, 12, 8]
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let days = minutes.indices.compactMap { index -> MovementEngine.Day? in
            guard let date = calendar.date(byAdding: .day, value: index - (minutes.count - 1), to: today) else { return nil }
            return MovementEngine.Day(date: date, exerciseMinutes: minutes[index], exerciseGoal: 30, standHours: stand[index], standGoal: 12)
        }
        return MovementEngine.summary(days: days, now: .now, calendar: calendar)
    }

    private static func minutes(_ value: Double) -> String {
        Duration.seconds(value * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

/// Seven bars of exercise minutes with the goal as a dashed line. A day
/// that met the goal is drawn in the accent, the rest in a quiet ink, so
/// the week reads at a glance. The bars grow in left to right on appear.
private struct WeekBars: View {
    let week: [MovementEngine.Day]
    let goal: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    /// Slim bars, like the Activity app's: wide capsules read as blobs.
    private static let barWidth: CGFloat = 16

    var body: some View {
        let ceiling = max(goal * 1.25, week.map(\.exerciseMinutes).max() ?? 0)
        VStack(spacing: Spacing.xs) {
            GeometryReader { proxy in
                let height = proxy.size.height
                ZStack(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: Spacing.sm) {
                        ForEach(Array(week.enumerated()), id: \.element.date) { index, day in
                            Capsule()
                                .fill(day.metExerciseGoal ? AppColor.accentPrimary : AppColor.textTertiary.opacity(0.55))
                                .frame(width: Self.barWidth, height: max(Self.barWidth, height * day.exerciseMinutes / ceiling))
                                .scaleEffect(x: 1, y: grown || reduceMotion ? 1 : 0.02, anchor: .bottom)
                                .animation(
                                    AppAnimation.motionAware(AppAnimation.staggered(index: index), reduceMotion: reduceMotion),
                                    value: grown
                                )
                                .frame(maxWidth: .infinity)
                        }
                    }
                    Path { path in
                        path.move(to: .zero)
                        path.addLine(to: CGPoint(x: proxy.size.width, y: 0))
                    }
                    .stroke(AppColor.textSecondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(height: 1)
                    .offset(y: -height * goal / ceiling)
                }
            }
            HStack(spacing: Spacing.sm) {
                ForEach(week, id: \.date) { day in
                    let isToday = day.date == week.last?.date
                    Text(day.date.formatted(.dateTime.weekday(.narrow)))
                        .font(AppFont.scaled(11, weight: isToday ? .semibold : .regular))
                        .foregroundStyle(isToday ? AppColor.textPrimary : AppColor.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear { grown = true }
        .accessibilityElement()
        .accessibilityLabel(Text("Exercise minutes, last 7 days"))
        .accessibilityValue(Text(week.map(Self.spokenDay).joined(separator: ". ")))
    }

    private static func spokenDay(_ day: MovementEngine.Day) -> String {
        let weekday = day.date.formatted(.dateTime.weekday(.wide))
        guard day.hasData else { return String(localized: "\(weekday), no data") }
        return String(localized: "\(weekday), \(Int(day.exerciseMinutes)) of \(Int(day.exerciseGoal)) minutes")
    }
}
