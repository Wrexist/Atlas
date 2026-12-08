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
                Text(message(suggestion))
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: Spacing.sm) {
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
        }
        .accessibilityIdentifier("supplementRhythm-\(suggestion.supplement.id.uuidString)")
    }

    private func message(_ suggestion: SupplementRhythmEngine.Suggestion) -> String {
        let name = suggestion.supplement.name
        let usual = clock(suggestion.usualMinute)
        if let moment = suggestion.moment {
            return String(localized: "You usually take \(name) around \(usual). Remind you \(moment.phrase) instead?")
        }
        return String(localized: "You usually take \(name) around \(usual). Move its reminder there?")
    }

    private func clock(_ minute: Int) -> String {
        let calendar = Calendar.current
        let date = calendar.date(
            bySettingHour: minute / 60, minute: minute % 60, second: 0, of: calendar.startOfDay(for: Date())
        ) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}
