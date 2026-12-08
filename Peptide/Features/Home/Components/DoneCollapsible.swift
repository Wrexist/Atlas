import SwiftUI

/// A Today section that shrinks to one quiet row once its job for the
/// day is done. Tapping the row brings the full section back for the
/// rest of the day. With "Shrink finished sections" off in Edit Today,
/// or while `done` is nil, the section renders as it always did.
struct DoneCollapsible<Content: View>: View {
    let done: TodayDoneEngine.Done?
    @Binding var isExpanded: Bool
    let content: Content

    @AppStorage(TodayDoneEngine.enabledKey) private var isEnabled = true

    init(done: TodayDoneEngine.Done?, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.done = done
        self._isExpanded = isExpanded
        self.content = content()
    }

    private var collapsed: TodayDoneEngine.Done? {
        guard isEnabled, !isExpanded else { return nil }
        return done
    }

    var body: some View {
        Group {
            if let collapsed {
                DoneSectionRow(done: collapsed, onExpand: expand)
                    .transition(.contentAppear)
            } else {
                content
                    .transition(.contentAppear)
            }
        }
        .appAnimation(AppAnimation.settle, value: collapsed == nil)
    }

    private func expand() {
        Haptics.selection()
        AppAnimation.with(AppAnimation.settle) { isExpanded = true }
    }
}

/// The one line a finished section shrinks to: a check, what is done,
/// and the result.
private struct DoneSectionRow: View {
    let done: TodayDoneEngine.Done
    let onExpand: () -> Void

    var body: some View {
        Button(action: onExpand) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "checkmark.circle.fill")
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                Text(done.title)
                    .font(AppFont.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(1)
                if let detail = done.detail {
                    Text(detail)
                        .font(AppFont.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
            }
            .padding(.horizontal, Spacing.md)
            .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget, alignment: .leading)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
            .contentShape(Rectangle())
        }
        .buttonStyle(.cardPress)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(done.title). Show."))
        .accessibilityValue(Text(done.detail ?? ""))
        .accessibilityHint(Text("Shows the whole section again for today."))
        .accessibilityAddTraits(.isButton)
    }
}

extension TodayDoneEngine.Done {
    var title: String {
        switch self {
        case .checkIn: String(localized: "Check-in done")
        case .training: String(localized: "Training done")
        case .steps: String(localized: "Step goal reached")
        case .checklist: String(localized: "Checklist done")
        case .habits: String(localized: "Habits done")
        }
    }

    var detail: String? {
        switch self {
        case .checkIn(let energy, let mood):
            return String(localized: "Energy \(energy), mood \(mood)")
        case .training(_, let minutes):
            return minutes > 0 ? String(localized: "\(minutes) min") : nil
        case .steps(let steps, let goal):
            return String(localized: "\(steps.formatted()) / \(goal.formatted()) steps")
        case .checklist(let done, let total), .habits(let done, let total):
            return String(localized: "\(done) of \(total) done")
        }
    }
}
