import SwiftUI

/// Says when today's suggestions are lowered for a lighter day (low
/// recovery, a short night, a late shift, low energy) or a deload week,
/// and lets the user go back to the normal ones (and return).
struct TrainingAdjustmentBanner: View {
    let adjustment: ProgressionEngine.Adjustment
    let readiness: ReadinessEngine.Reason
    let lighter: LighterDayEngine.Reason?
    let deload: DeloadEngine.Reason?
    let isApplied: Bool
    let onToggle: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility sizes the toggle drops below the text so it
        // can't squeeze the title into a narrow column.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.sm))
        layout {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Image(systemName: adjustment == .lowRecovery ? "battery.25percent" : "arrow.down.circle.fill")
                    .foregroundStyle(AppColor.warning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .font(AppFont.callout.weight(.semibold))
                        .foregroundStyle(AppColor.textPrimary)
                    if let detail {
                        Text(detail)
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: Spacing.xs)
            Button {
                Haptics.selection()
                onToggle()
            } label: {
                Text(toggleTitle)
                    .font(AppFont.callout.weight(.semibold))
                    .fixedSize()
                    .minimumHitArea()
            }
            .buttonStyle(.plain)
            .foregroundStyle(AppColor.accentPrimary)
            .accessibilityHint(Text("Switches between lowered and normal suggestions"))
        }
        .padding(Spacing.md)
        .glassSurface(cornerRadius: Spacing.smallCornerRadius)
    }

    /// Keys, not formatted strings: the literal "%" must not pass through
    /// a format call.
    private var title: LocalizedStringKey {
        switch (adjustment, isApplied) {
        case (.lowRecovery, true) where isLighterDay: return "Lighter day today: suggestions lowered 10%"
        case (.lowRecovery, false) where isLighterDay: return "Lighter day today: normal suggestions"
        case (.lowRecovery, true): return "Low recovery today: suggestions lowered 10%"
        case (.lowRecovery, false): return "Low recovery today: normal suggestions"
        case (.deload, true): return "Deload week: suggestions at about 60% volume"
        case (.deload, false): return "Deload week suggested: normal suggestions"
        case (.returnFirstWeek, true): return "Back after a break: suggestions lowered 15%"
        case (.returnSecondWeek, true): return "Back after a break: suggestions lowered 5%"
        case (.returnFirstWeek, false), (.returnSecondWeek, false): return "Back after a break: normal suggestions"
        }
    }

    /// A late shift or a low check-in, not the body's recovery.
    private var isLighterDay: Bool {
        lighter == .lateShift || lighter == .lowEnergy
    }

    private var toggleTitle: LocalizedStringKey {
        isApplied ? "Use normal" : "Use lighter"
    }

    private var detail: String? {
        if adjustment == .returnFirstWeek || adjustment == .returnSecondWeek { return nil }
        if adjustment == .deload, let deload {
            switch deload {
            case .planned(let week):
                return String(localized: "Week \(week) of your plan is a planned deload week, so the next block starts fresh.", comment: "Workout banner detail during a planned deload week. The value is the week number, e.g. 6.")
            case .risingVolume(let underFueled):
                return withFuel(String(localized: "Your training volume has risen \(DeloadEngine.risingWeeks - 1) weeks in a row."), underFueled)
            case .stalledLifts(let underFueled):
                return withFuel(String(localized: "Most of your lifts have stalled over their last few sessions."), underFueled)
            case .shortNights(let count):
                return String(localized: "You slept under \(Int(ReadinessEngine.shortSleepHours)) hours on \(count) nights last week, in a week with \(DeloadEngine.minimumTrainedDays)+ workouts.", comment: "Workout banner detail when a deload week follows a week of short nights. The values are hours, e.g. 6, a number of nights, e.g. 4, and the fewest workouts that week, e.g. 3.")
            }
        }
        switch lighter {
        case .lateShift: return String(localized: "Your shift ran late yesterday.")
        case .lowEnergy: return String(localized: "Your check-in says low energy today.")
        case .highStress: return String(localized: "You've felt stressed for days and your body shows it.")
        case .shortSleep: return String(localized: "You slept under \(Int(ReadinessEngine.shortSleepHours)) hours last night.")
        case .illness, .illnessRest: return String(localized: "Your overnight readings are higher than usual.")
        case .lowRecovery, nil: break
        }
        switch readiness {
        case .hrvBelowBaseline: return String(localized: "Your HRV is well below your baseline.")
        case .restingHeartRateAboveBaseline: return String(localized: "Your resting heart rate is above your baseline.")
        case .shortSleep: return String(localized: "You slept under \(Int(ReadinessEngine.shortSleepHours)) hours last night.")
        case .vitalsOutsideRange: return String(localized: "Several of last night's vitals were outside your normal range.")
        case .hrvAboveBaseline, .typical, .noData: return nil
        }
    }

    /// The deload's reason, with a line on eating after a week whose logs
    /// read as a steep deficit short on protein.
    private func withFuel(_ reason: String, _ underFueled: Bool) -> String {
        guard underFueled else { return reason }
        return reason + " " + String(localized: "Your logs suggest last week was a steep deficit with little protein: eat closer to your protein target.")
    }
}
