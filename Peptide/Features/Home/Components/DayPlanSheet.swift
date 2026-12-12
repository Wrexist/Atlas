import SwiftUI

/// "Why this?" for Today's plan: one paragraph on why the muscle or the
/// easy cardio, the studies it rests on, and the next step. Opened from
/// the Now card's plan row.
struct DayPlanSheet: View {
    let plan: DayPlanEngine.Plan
    /// The newest runs an easy run was sized from, newest first.
    var runs: [RunPlanEngine.Run] = []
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
                if case .easyRun(_, _, let unit) = plan, !runs.isEmpty {
                    recentRuns(unit: unit)
                }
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
        if case .lift(let target, _, _) = plan, let onBuild {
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

    private func recentRuns(unit: MeasurementUnit) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Your last runs")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ForEach(runs, id: \.date) { run in
                HStack {
                    Text(run.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                        .foregroundStyle(AppColor.textSecondary)
                    Spacer()
                    Text(CardioWorkoutEngine.distanceLabel(meters: run.meters, unit: unit) ?? "")
                        .foregroundStyle(AppColor.textPrimary)
                    Text(pace(run, unit: unit))
                        .foregroundStyle(AppColor.textSecondary)
                        .monospacedDigit()
                }
                .font(AppFont.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func pace(_ run: RunPlanEngine.Run, unit: MeasurementUnit) -> String {
        let label = RunPlanEngine.paceLabel(secondsPerKm: run.paceSecondsPerKm, unit: unit)
        return switch unit {
        case .metric:
            String(localized: "\(label) /km", comment: "Today's plan sheet — a past run's pace in minutes and seconds per kilometre, e.g. 5:30 /km.")
        case .imperial:
            String(localized: "\(label) /mi", comment: "Today's plan sheet — a past run's pace in minutes and seconds per mile, e.g. 8:50 /mi.")
        }
    }

    private var why: String {
        switch plan {
        case .lift(let target, _, true):
            String(localized: "\(target.displayName) has recovered since you last trained it. You're in a cut: strength work protects muscle; no need to chase extra sets. Failure isn't needed: stopping 1 to 3 reps short works about as well.", comment: "Today's plan sheet — why this muscle while the diet phase is a steep calorie deficit. The value is a muscle name.")
        case .lift(let target, let setsLeft, _) where setsLeft > 0:
            String(localized: "\(target.displayName) has recovered since you last trained it, and it's \(setsLeft) hard sets under this week's target. More weekly sets bring more growth, with smaller gains past about 10 to 20 a week. Failure isn't needed: stopping 1 to 3 reps short works about as well.", comment: "Today's plan sheet — why this muscle. First value is a muscle name, second is hard sets left this week.")
        case .lift(let target, _, _):
            String(localized: "\(target.displayName) is your most rested big muscle, and this week's sets are already in. A session for it now keeps the weekly volume even. Failure isn't needed: stopping 1 to 3 reps short works about as well.", comment: "Today's plan sheet — why this muscle once its weekly sets are met. The value is a muscle name.")
        case .easyCardio:
            String(localized: "Every big muscle still needs rest after your last sessions. Easy cardio, where you can still talk, builds fitness without slowing their recovery. Cycling or walking go easiest on the legs.", comment: "Today's plan sheet — why easy cardio today")
        case .easyRun:
            String(localized: "Your big muscles are still recovering. An easy run at a pace you can talk at builds your aerobic base without costing recovery.", comment: "Today's plan sheet — why an easy run today")
        }
    }

    private var sources: String {
        switch plan {
        case .lift:
            String(localized: "Pelland et al. 2024, weekly volume. Refalo et al. 2023, reps before failure.", comment: "Today's plan sheet — the studies behind a muscle pick. Author names and years stay as they are.")
        case .easyCardio:
            String(localized: "Milanović et al. 2015, cardio and fitness. Lundberg et al. 2022, cardio and muscle growth.", comment: "Today's plan sheet — the studies behind easy cardio. Author names and years stay as they are.")
        case .easyRun:
            String(localized: "Seiler 2010; Stöggl & Sperlich 2014", comment: "Today's plan sheet — the studies behind easy running. Author names and years stay as they are.")
        }
    }
}
