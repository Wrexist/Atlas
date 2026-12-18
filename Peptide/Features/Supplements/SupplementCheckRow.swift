import SwiftUI

/// One supplement as a one-tap check: its symbol (a checkmark once
/// taken), name and dose. Today's checklist and the Meals tab both draw
/// it from `DataStore.profile.supplements`, so a check in one place shows
/// in the other. Without `onToggle` it's a read-only record.
struct SupplementCheckRow: View {
    let row: SupplementEngine.Row
    /// Says "that day" instead of "today" in the VoiceOver hint.
    var isPastDay = false
    var onToggle: ((UUID) -> Void)?

    var body: some View {
        if let onToggle {
            Button {
                // A success haptic marks it taken; un-checking gets a soft tap.
                if row.isTaken { Haptics.impact(.soft) } else { Haptics.success() }
                onToggle(row.id)
            } label: {
                content
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))
            .accessibilityElement(children: .combine)
            .accessibilityValue(row.isTaken ? Text("Taken") : Text("Not taken"))
            .accessibilityHint(hint)
        } else {
            content
                .accessibilityElement(children: .combine)
                .accessibilityValue(row.isTaken ? Text("Taken") : Text("Not taken"))
        }
    }

    private var hint: Text {
        if row.isTaken { return Text("Marks it as not taken") }
        return isPastDay ? Text("Marks it as taken that day") : Text("Marks it as taken today")
    }

    private var content: some View {
        HStack(spacing: Spacing.md) {
            ZStack {
                // The outline gives an unchecked row the same visible
                // circle as the filled check, so every leading icon has one
                // footprint instead of a bare glyph on the card.
                Circle()
                    .fill(row.isTaken ? AppColor.accentFill : AppColor.surfaceSecondary.opacity(0.6))
                    .overlay(Circle().strokeBorder(AppColor.textTertiary.opacity(0.5), lineWidth: 1).opacity(row.isTaken ? 0 : 1))
                Image(systemName: row.isTaken ? "checkmark" : row.supplement.symbol)
                    .font(AppFont.scaled(13, weight: .bold))
                    .foregroundStyle(row.isTaken ? AppColor.onAccent : AppColor.textSecondary)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: row.isTaken)
            }
            .frame(width: Spacing.minimumHitTarget, height: Spacing.minimumHitTarget)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(row.supplement.name)
                    .font(AppFont.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textPrimary)
                if !row.supplement.detailText.isEmpty {
                    Text(row.supplement.detailText)
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                }
                if let cutoff = row.caffeineCutoff {
                    Text("Caffeine after \(cutoff.formatted(date: .omitted, time: .shortened)) can make sleep lighter.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                }
            }

            Spacer(minLength: Spacing.sm)
        }
        .padding(.vertical, Spacing.sm)
        .contentShape(Rectangle())
    }
}
