import SwiftUI

/// Under the Train tab's week card: the training period's planned lighter
/// week, the week before it and while it's on, so it never arrives as a
/// surprise in the middle of a workout.
struct PlannedDeloadNote: View {
    enum Timing: Equatable {
        case nextWeek(week: Int)
        case thisWeek(week: Int)
    }

    let timing: Timing

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: "leaf.fill")
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.accentPrimary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(AppFont.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textPrimary)
                Text(detail)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.md)
        .glassControl(.rect(cornerRadius: Spacing.controlCornerRadius), interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planned-deload-note")
    }

    private var title: String {
        switch timing {
        case .nextWeek:
            return String(localized: "Lighter week next week", comment: "Train tab note the week before a planned deload")
        case .thisWeek:
            return String(localized: "Lighter week", comment: "Train tab note during a planned deload week")
        }
    }

    private var detail: String {
        switch timing {
        case .nextWeek(let week):
            return String(localized: "Week \(week) of your plan: same workouts with lighter loads and fewer reps, so the next block starts fresh.", comment: "Train tab note the week before a planned deload. The value is the week number.")
        case .thisWeek(let week):
            return String(localized: "Week \(week) of your plan: suggestions have lighter loads and fewer reps this week.", comment: "Train tab note during a planned deload week. The value is the week number.")
        }
    }
}

#Preview {
    VStack(spacing: Spacing.md) {
        PlannedDeloadNote(timing: .nextWeek(week: 6))
        PlannedDeloadNote(timing: .thisWeek(week: 12))
    }
    .padding(Spacing.screenPadding)
    .background(AppColor.background)
}
