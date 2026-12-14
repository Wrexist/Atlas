import SwiftUI

/// Reminders that don't match when the user really takes a supplement,
/// each with a one-tap move to the time or meal their check-offs point to.
struct SupplementRhythmCard: View {
    let suggestions: [SupplementRhythmEngine.Suggestion]
    let onMove: (SupplementRhythmEngine.Suggestion) -> Void
    let onKeep: (SupplementRhythmEngine.Suggestion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Your rhythm")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                Text("From when you've checked them off lately.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
            ForEach(suggestions) { suggestion in
                row(suggestion)
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
    }

    private func row(_ suggestion: SupplementRhythmEngine.Suggestion) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.accentLight)
                    .frame(width: Spacing.xxl)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("You usually take \(suggestion.supplement.name) around \(clock(usualTime(suggestion))).")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    move(suggestion)
                }
            }
            .accessibilityElement(children: .combine)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.sm) { buttons(suggestion) }
                VStack(spacing: Spacing.xs) { buttons(suggestion) }
            }
        }
        .accessibilityIdentifier("supplementRhythm-\(suggestion.supplement.id.uuidString)")
    }

    /// Where the reminder is now and where it would go: "Breakfast → Lunch".
    private func move(_ suggestion: SupplementRhythmEngine.Suggestion) -> some View {
        let (from, to) = endpoints(suggestion)
        return HStack(spacing: Spacing.xs) {
            Text(verbatim: from)
                .foregroundStyle(AppColor.textSecondary)
            Image(systemName: "arrow.right")
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.textTertiary)
            Text(verbatim: to)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textPrimary)
        }
        .font(AppFont.subheadline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Reminder: \(from) to \(to)"))
    }

    private func endpoints(_ suggestion: SupplementRhythmEngine.Suggestion) -> (String, String) {
        if let target = suggestion.moment, let current = suggestion.supplement.moment {
            return (current.title, target.title)
        }
        let current = suggestion.supplement.minuteOfDay.map(clock) ?? ""
        return (current, clock(suggestion.minute ?? suggestion.usualMinute))
    }

    @ViewBuilder
    private func buttons(_ suggestion: SupplementRhythmEngine.Suggestion) -> some View {
        GlassButton(title: "Move reminder", icon: "bell", style: .primary, fillsRow: true) {
            Haptics.success()
            onMove(suggestion)
        }
        Button {
            Haptics.selection()
            onKeep(suggestion)
        } label: {
            Text("Keep my time")
                .font(AppFont.subheadline)
                .fontWeight(.medium)
                .foregroundStyle(AppColor.textSecondary)
                .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.97))
    }

    /// The time Move reminder sets when it sets one, so the card never
    /// promises one time and saves another; otherwise the usual time to
    /// the nearest quarter hour, as "around 12:37" claims a precision the
    /// check-offs don't have.
    private func usualTime(_ suggestion: SupplementRhythmEngine.Suggestion) -> Int {
        suggestion.minute ?? (suggestion.usualMinute + 7) / 15 * 15 % (24 * 60)
    }

    private func clock(_ minute: Int) -> String {
        let calendar = Calendar.current
        let date = calendar.date(
            bySettingHour: minute / 60, minute: minute % 60, second: 0, of: calendar.startOfDay(for: Date())
        ) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}
