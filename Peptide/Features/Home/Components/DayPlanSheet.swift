import SwiftUI

/// "Why this?" for Today's plan: one paragraph on why the muscle or the
/// easy cardio, the studies it rests on, and the next step. Opened from
/// the Now card's plan row.
struct DayPlanSheet: View {
    let plan: DayPlanEngine.Plan
    /// Opens the session builder with the muscle picked. Nil hides the
    /// button (easy cardio has nothing to build).
    var onBuild: ((SessionBuilderEngine.Target) -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Today's plan")
                        .font(AppFont.eyebrow)
                        .tracking(0.8)
                        .textCase(.uppercase)
                        .foregroundStyle(AppColor.textTertiary)
                    Text(NowActionEngine.Kind.dayPlan(plan).title)
                        .font(AppFont.title3)
                        .foregroundStyle(AppColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                }
                Text(why)
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Label {
                    Text(sources)
                } icon: {
                    Image(systemName: "book.closed")
                        .foregroundStyle(AppColor.textTertiary)
                }
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textTertiary)
                Text("A routine you plan yourself always comes first. Turn this off in Settings → Training.")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.lg)
        }
        .pinnedFooter(fadeHeight: Spacing.md) {
            footerButton
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.md)
        }
        .liquidGlassPresentation(detents: [.medium, .large])
    }

    @ViewBuilder
    private var footerButton: some View {
        if case .lift(let target, _) = plan, let onBuild {
            PrimaryCTAButton(title: "Build the session", icon: "dumbbell.fill") {
                dismiss()
                onBuild(target)
            }
        } else {
            PrimaryCTAButton(title: "Got it", icon: "checkmark") {
                dismiss()
            }
        }
    }

    private var why: String {
        switch plan {
        case .lift(let target, let setsLeft) where setsLeft > 0:
            String(localized: "\(target.displayName) has recovered since you last trained it, and it's \(setsLeft) hard sets under this week's target. More weekly sets bring more growth, with smaller gains past about 10 to 20 a week. Failure isn't needed: stopping 1 to 3 reps short works about as well.", comment: "Today's plan sheet — why this muscle. First value is a muscle name, second is hard sets left this week.")
        case .lift(let target, _):
            String(localized: "\(target.displayName) is your most rested big muscle, and this week's sets are already in. A session for it now keeps the weekly volume even. Failure isn't needed: stopping 1 to 3 reps short works about as well.", comment: "Today's plan sheet — why this muscle once its weekly sets are met. The value is a muscle name.")
        case .easyCardio:
            String(localized: "Every big muscle still needs rest after your last sessions. Easy cardio, where you can still talk, builds fitness without slowing their recovery. Cycling or walking go easiest on the legs.", comment: "Today's plan sheet — why easy cardio today")
        }
    }

    private var sources: String {
        switch plan {
        case .lift:
            String(localized: "Pelland et al. 2024, weekly volume. Refalo et al. 2023, reps before failure.", comment: "Today's plan sheet — the studies behind a muscle pick. Author names and years stay as they are.")
        case .easyCardio:
            String(localized: "Milanović et al. 2015, cardio and fitness. Lundberg et al. 2022, cardio and muscle growth.", comment: "Today's plan sheet — the studies behind easy cardio. Author names and years stay as they are.")
        }
    }
}
