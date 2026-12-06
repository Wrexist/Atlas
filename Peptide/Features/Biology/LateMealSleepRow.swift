import SwiftUI

/// One quiet line at the foot of "Sleep and rhythm": how nights after a
/// meal logged within 3 h of falling asleep compare with other nights, from
/// `LateMealSleepEngine`. Worded as an observation, never advice. The
/// parent shows it only when `load(meals:)` returns a result.
struct LateMealSleepRow: View {
    let result: LateMealSleepEngine.Result

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Image(systemName: "fork.knife")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textSecondary)
                .accessibilityHidden(true)
            content
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var content: some View {
        switch result {
        case .found(let finding):
            comparison(Self.findingText(finding), lateNights: finding.lateNights, otherNights: finding.otherNights)
        case .noClearDifference(let lateNights, let otherNights):
            comparison(
                Text("No clear difference between nights after late meals and other nights."),
                lateNights: lateNights,
                otherNights: otherNights
            )
        case .learning(let lateNights, let otherNights):
            Text(Self.learningText(lateNights: lateNights, otherNights: otherNights))
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textTertiary)
        }
    }

    private func comparison(_ line: Text, lateNights: Int, otherNights: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("Late meals and your sleep")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
            line
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
            Text("\(lateNights) late nights vs \(otherNights) other nights, last 4 weeks. A pattern, not proof.")
                .font(AppFont.scaled(11))
                .foregroundStyle(AppColor.textTertiary)
        }
    }

    // MARK: - Copy

    /// Sign-aware: a late meal can come with better nights too, and the
    /// line says so as plainly as it would say worse.
    private static func findingText(_ finding: LateMealSleepEngine.Finding) -> Text {
        let lower = finding.difference < 0
        switch finding.metric {
        case .efficiency:
            let points = Int(abs(finding.difference).rounded())
            return lower
                ? Text("After eating within 3 h of bed, your sleep efficiency was \(points) points lower")
                : Text("After eating within 3 h of bed, your sleep efficiency was \(points) points higher")
        case .asleep:
            let amount = duration(abs(finding.difference))
            return lower
                ? Text("After eating within 3 h of bed, you slept \(amount) less")
                : Text("After eating within 3 h of bed, you slept \(amount) more")
        }
    }

    private static func learningText(lateNights: Int, otherNights: Int) -> LocalizedStringKey {
        let needed = LateMealSleepEngine.minimumNightsPerGroup
        if lateNights < needed {
            return "Comparing late meals with your sleep: \(lateNights) of \(needed) late nights logged"
        }
        return "Comparing late meals with your sleep: \(otherNights) of \(needed) other nights logged"
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds((seconds / 60).rounded() * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    // MARK: - Loading

    /// The last four weeks of nights against the meals logged before them.
    /// Nil without a meal to compare, and while no late night is logged yet,
    /// so a user who doesn't log meals never sees the row.
    static func load(meals: [MealEntry], now: Date = .now) async -> LateMealSleepEngine.Result? {
        let since = now.addingTimeInterval(-Double(LateMealSleepEngine.windowDays + 1) * 86_400)
        // A glass of water is logged as a zero-calorie entry, not a meal.
        let times = meals.filter { $0.date >= since && $0.calories > 0 }.map(\.date)
        guard !times.isEmpty else { return nil }
        let segments = await HealthKitService.shared.sleepSegments(nights: LateMealSleepEngine.windowDays)
        let nights = SleepScoreEngine.nights(from: segments, calendar: .current)
        let result = LateMealSleepEngine.result(nights: nights, meals: times, now: now)
        if case .learning(lateNights: 0, otherNights: _)? = result { return nil }
        return result
    }

    /// Shorter nights after late meals, for the screenshot demo.
    static let demoResult = LateMealSleepEngine.Result.found(.init(
        metric: .asleep,
        lateMedian: 5 * 3600 + 32 * 60,
        otherMedian: 6 * 3600 + 11 * 60,
        lateNights: 7,
        otherNights: 16
    ))
}
