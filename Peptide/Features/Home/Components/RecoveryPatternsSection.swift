import SwiftUI

/// "Patterns in your nights" in the Recovery sheet: which habits line up
/// with a higher or lower overnight HRV than usual, from
/// `RecoveryDriversEngine`. Worded as the user's own associations, never
/// as cause or advice. The parent shows it only when `load(meals:)`
/// returns a result, so a user with no overnight HRV never sees it.
struct RecoveryPatternsSection: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let result: RecoveryDriversEngine.Result

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Patterns in your nights")
                .font(AppFont.scaled(11, weight: .semibold))
                .textCase(.uppercase)
                .tracking(1.0)
                .foregroundStyle(AppColor.textSecondary)
            content
        }
        .padding(.top, Spacing.sm)
    }

    @ViewBuilder
    private var content: some View {
        switch result {
        case .patterns(let effects, _):
            ForEach(effects, id: \.factor) { effect in
                row(effect)
            }
            Text("Patterns in your own data, not proof of cause. Updated as you log more.")
                .font(AppFont.scaled(11))
                .foregroundStyle(AppColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        case .noClearPattern:
            quietLine(Text("No clear patterns in your nights yet. Updated as you log more."))
        case .learning(let nights, let needed):
            quietLine(Text("Looking for patterns: \(nights) of \(needed) nights so far"))
        }
    }

    private func quietLine(_ text: Text) -> some View {
        text
            .font(AppFont.scaled(13))
            .foregroundStyle(AppColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ effect: RecoveryDriversEngine.Effect) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: Self.icon(effect.factor))
                .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: 40, height: 40)
                .background { Circle().fill(AppColor.textSecondary.opacity(0.15)) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(Self.label(effect.factor))
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                Text("\(effect.withNights) nights vs \(effect.withoutNights)")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
            Spacer(minLength: Spacing.sm)
            // Higher HRV takes the accent; lower stays ink, never an alarm.
            Text("HRV \(Self.signedPercent(effect.percent))")
                .font(AppFont.caption2)
                .fontWeight(.semibold)
                .foregroundStyle(effect.percent > 0 ? AppColor.accentPrimary : AppColor.textSecondary)
                .monospacedDigit()
        }
        .padding(Spacing.md)
        .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Copy

    private static func label(_ factor: RecoveryDriversEngine.Factor) -> LocalizedStringKey {
        switch factor {
        case .lateMeal: "After a late meal"
        case .hardTraining: "After a hard training day"
        case .shortSleep: "After a short night"
        case .lateWorkout: "After a late workout"
        case .lateHome: "After getting home late from work"
        }
    }

    private static func icon(_ factor: RecoveryDriversEngine.Factor) -> String {
        switch factor {
        case .lateMeal: "fork.knife"
        case .hardTraining: "figure.run"
        case .shortSleep: "moon.zzz.fill"
        case .lateWorkout: "figure.strengthtraining.traditional"
        case .lateHome: "house.fill"
        }
    }

    /// "+6%" or "−8%", with a true minus sign.
    private static func signedPercent(_ percent: Double) -> String {
        let value = Int(abs(percent).rounded())
        return (percent > 0 ? "+" : "−") + "\(value)%"
    }

    // MARK: - Loading

    /// The last 60 nights from Apple Health: HRV taken asleep, the nights
    /// themselves, and the workouts of the days before them, against the
    /// meals logged in Atlas and the work hours. Nil with no overnight HRV.
    static func load(meals: [MealEntry], workSchedule: WorkSchedule?, now: Date = .now) async -> RecoveryDriversEngine.Result? {
        let calendar = Calendar.current
        let health = HealthKitService.shared
        let days = RecoveryDriversEngine.windowNights
        let workoutsSince = calendar.date(byAdding: .day, value: -(days + 1), to: calendar.startOfDay(for: now)) ?? now
        async let segments = health.sleepSegments(nights: days)
        async let readings = health.hrvReadings(days: days + 1)
        async let workouts = health.trainingLoadWorkouts(since: workoutsSince)

        let nights = SleepScoreEngine.nights(from: await segments, calendar: calendar)
        let hrv = NightlyVitalsEngine.duringSleep(await readings, nights: nights, calendar: calendar)
        guard !hrv.isEmpty else { return nil }
        // A glass of water is logged as a zero-calorie entry, not a meal.
        let mealTimes = meals.filter { $0.calories > 0 }.map(\.date)
        let workoutList = await workouts
        var exposures: [RecoveryDriversEngine.Factor: [Date: Bool]] = [
            .lateMeal: RecoveryDriversEngine.lateMealNights(nights: nights, meals: mealTimes, calendar: calendar),
            .hardTraining: RecoveryDriversEngine.hardTrainingNights(
                workouts: workoutList, wakeDays: Array(hrv.keys), calendar: calendar
            ),
            .shortSleep: RecoveryDriversEngine.shortSleepNights(nights: nights, calendar: calendar),
        ]
        if RecoveryDriversEngine.lateEveningEnabled {
            exposures[.lateWorkout] = RecoveryDriversEngine.lateWorkoutNights(
                nights: nights, workouts: workoutList, calendar: calendar
            )
            exposures[.lateHome] = RecoveryDriversEngine.lateHomeNights(
                wakeDays: Array(hrv.keys), schedule: workSchedule, calendar: calendar
            )
        }
        return RecoveryDriversEngine.result(hrv: hrv, exposures: exposures, now: now, calendar: calendar)
    }

    /// Three patterns for the screenshot demo, whose simulator has no nights.
    static let demoResult = RecoveryDriversEngine.Result.patterns([
        .init(factor: .lateMeal, deltaMs: -5.2, percent: -11.3, withNights: 12, withoutNights: 31),
        .init(factor: .shortSleep, deltaMs: -3.6, percent: -7.8, withNights: 9, withoutNights: 44),
        .init(factor: .hardTraining, deltaMs: -2.9, percent: -6.3, withNights: 14, withoutNights: 19),
    ], baseline: 46)
}
