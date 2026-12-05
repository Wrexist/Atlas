import SwiftUI

/// "Movement" on the Biology tab: the week's exercise minutes from Apple
/// Watch as seven bars against the user's own goal, with stand hours and
/// active days under them. The parent shows it only once `load()` finds
/// any movement.
struct MovementSection: View {
    let summary: MovementEngine.Summary

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HomeSectionHeader(title: "Movement", subtitle: "Apple Watch, last 7 days")
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    headline
                    WeekBars(week: summary.week, goal: summary.exerciseGoal)
                        .frame(height: 96)
                    tiles
                }
            }
        }
        .biologyCardReveal()
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("Exercise today")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                // No summary yet today is unknown, not zero.
                Text(verbatim: summary.today.map { Self.minutes($0.exerciseMinutes) } ?? "—")
                    .font(AppFont.scaled(24, weight: .light))
                    .foregroundStyle(AppColor.textPrimary)
                    .monospacedDigit()
                if let today = summary.today {
                    Text("of \(Self.minutes(today.exerciseGoal))")
                        .font(AppFont.scaled(13))
                        .foregroundStyle(AppColor.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var tiles: some View {
        let columnCount = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        let columns = Array(repeating: GridItem(.flexible(), spacing: Spacing.sm, alignment: .top), count: columnCount)
        return LazyVGrid(columns: columns, spacing: Spacing.sm) {
            if let today = summary.today {
                StatTile(
                    label: "Stand hours",
                    value: String(localized: "\(Int(today.standHours)) of \(Int(today.standGoal))"),
                    icon: "figure.stand",
                    tint: AppColor.accentPrimary,
                    footnote: String(localized: "Today")
                )
            }
            StatTile(
                label: "Active days",
                value: String(localized: "\(summary.activeDays) of \(summary.daysWithData)"),
                icon: "flame.fill",
                tint: AppColor.accentPrimary,
                footnote: summary.averageExercise.map { String(localized: "Avg \(Self.minutes($0)) a day") }
            )
        }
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
/// the week reads at a glance.
private struct WeekBars: View {
    let week: [MovementEngine.Day]
    let goal: Double

    /// Slim bars, like the Activity app's: wide capsules read as blobs.
    private static let barWidth: CGFloat = 12

    var body: some View {
        let ceiling = max(goal * 1.25, week.map(\.exerciseMinutes).max() ?? 0)
        VStack(spacing: Spacing.xs) {
            GeometryReader { proxy in
                let height = proxy.size.height
                ZStack(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: Spacing.sm) {
                        ForEach(week, id: \.date) { day in
                            Capsule()
                                .fill(day.metExerciseGoal ? AppColor.accentPrimary : AppColor.textTertiary.opacity(0.35))
                                .frame(width: Self.barWidth, height: max(Self.barWidth, height * day.exerciseMinutes / ceiling))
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
        .accessibilityElement()
        .accessibilityLabel(Text("Exercise minutes, last 7 days"))
        .accessibilityValue(Text(week.map { "\($0.date.formatted(.dateTime.weekday(.wide))) \(Int($0.exerciseMinutes))" }.joined(separator: ", ")))
    }
}
