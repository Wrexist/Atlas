import SwiftUI

/// Today's line when a meal, weigh-in or workout reminder keeps going
/// unanswered. One line; a tap opens the choice to move it to when the
/// user really does it, turn it off, or keep it. Nothing changes until
/// they pick.
struct IgnoredReminderRow: View {
    @Environment(DataStore.self) private var dataStore
    let suggestion: IgnoredReminderEngine.Suggestion
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Button(action: toggle) {
                rowLabel
            }
            .buttonStyle(ScalePressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ignored-reminder-row")
            if isOpen {
                choices
                    .transition(.opacity)
            }
        }
        .appAnimation(AppAnimation.quick, value: isOpen)
    }

    private func toggle() {
        Haptics.selection()
        isOpen.toggle()
    }

    private var rowLabel: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: suggestion.kind.systemImage)
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.accentPrimary)
                .accessibilityHidden(true)
            headline
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textPrimary)
                .lineLimit(isOpen ? nil : 1)
                .multilineTextAlignment(.leading)
            Spacer(minLength: Spacing.xs)
            Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .minimumHitArea()
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            question
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Spacing.chipSpacing) {
                if let moveTo = suggestion.moveTo {
                    GlassChip("Move", style: .prominent, isSelected: true) {
                        IgnoredReminderStore.shared.move(suggestion, to: moveTo, dataStore: dataStore)
                    }
                    .accessibilityIdentifier("ignored-reminder-move")
                }
                GlassChip("Turn off", isSelected: false) {
                    IgnoredReminderStore.shared.turnOff(suggestion, dataStore: dataStore)
                }
                .accessibilityIdentifier("ignored-reminder-off")
                GlassChip("Keep", isSelected: false) {
                    IgnoredReminderStore.shared.keep(suggestion)
                }
                .accessibilityIdentifier("ignored-reminder-keep")
            }
        }
    }

    private var planned: String { WorkScheduleEngine.clock(suggestion.planned) }

    private var headline: Text {
        switch suggestion.kind {
        case .weighIn:   Text("You usually skip the \(planned) weigh-in reminder.")
        case .breakfast: Text("You usually skip the \(planned) breakfast reminder.")
        case .lunch:     Text("You usually skip the \(planned) lunch reminder.")
        case .dinner:    Text("You usually skip the \(planned) dinner reminder.")
        case .workout:   Text("You usually skip the \(planned) training reminder.")
        }
    }

    private var question: Text {
        guard let moveTo = suggestion.moveTo else {
            return Text("Turn it off, or keep it as it is?")
        }
        return Text("You usually do it around \(WorkScheduleEngine.clock(moveTo)). Move it there?")
    }
}

#Preview {
    IgnoredReminderRow(suggestion: IgnoredReminderEngine.Suggestion(kind: .weighIn, planned: 7 * 60, moveTo: 8 * 60 + 30))
        .padding(Spacing.screenPadding)
        .background(AppColor.background)
        .environment(DataStore(seedSampleData: true))
}
