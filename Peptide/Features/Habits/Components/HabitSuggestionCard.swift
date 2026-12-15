import SwiftUI

/// The one reminder suggestion on the Habits tab: the habit's own
/// artwork, a sentence that reads back how the user does it, and chips to
/// take it or leave it, the way Work & sleep offers a learned time. On
/// the same card as the habit rows, so it reads as part of the list.
struct HabitSuggestionCard: View {
    let suggestion: HabitSuggestion
    let onAccept: () -> Void
    let onNotNow: () -> Void
    let onNever: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .top, spacing: Spacing.sm) {
                MilestoneArtwork(
                    symbol: suggestion.habit.iconSymbol,
                    tint: suggestion.habit.tint,
                    size: 32,
                    style: .symbol,
                    playsOnArrival: false
                )
                message
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            answers
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("habit-suggestion")
    }

    /// The chips beside "Don't ask again"; stacked once that no longer fits.
    private var answers: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.chipSpacing))
        return layout {
            GlassChip("Yes", style: .prominent, isSelected: true, action: onAccept)
                .accessibilityIdentifier("habit-suggestion-yes")
            GlassChip("Not now", isSelected: false, action: onNotNow)
                .accessibilityIdentifier("habit-suggestion-not-now")
            Spacer(minLength: 0)
            Button(action: onNever) {
                Text("Don't ask again")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .minimumHitArea()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("habit-suggestion-never")
        }
    }

    private var message: Text {
        let name = suggestion.habit.name
        switch suggestion.kind {
        case .remindAt(let minute, let usual):
            return Text("You usually do \(name) around \(WorkScheduleEngine.clock(usual)). Remind you at \(WorkScheduleEngine.clock(minute))?")
        case .remindBeforeBed(let anchor, _):
            return Text("You usually do \(name) before bed. Remind you \(anchor.phrase)?")
        case .move(let from, let target, let usual):
            return Text("You usually do \(name) around \(WorkScheduleEngine.clock(usual)). Move the reminder from \(WorkScheduleEngine.clock(from)) to \(WorkScheduleEngine.clock(target))?")
        case .pickTime:
            return Text("Want a nudge for \(name)? Pick a time that suits you.")
        }
    }
}
