import SwiftUI

/// "Why?" for a training row on the Now card: one paragraph on why the
/// muscle, the easy cardio, the calisthenics session, the lighter day or
/// the routine, the studies a plan rests on, and the next step. Opened
/// from the plan row, and from the "Why?" under a lighter-day, routine or
/// calisthenics row.
struct DayPlanSheet: View {
    let reason: TrainingWhyEngine.Reason
    /// The newest runs an easy run was sized from, newest first.
    var runs: [RunPlanEngine.Run] = []
    /// The return ramp now easing the loads; nil hides the welcome line.
    var welcomeBack: ReturnRampEngine.Ramp?
    /// Lets today's workout go as a rest day. Nil hides the button, as
    /// does a row that asks for no training.
    var onNotToday: (() -> Void)?
    /// Opens the session builder at the short version's length. Nil hides
    /// the button, as does a row with no session to shorten.
    var onShortVersion: (() -> Void)?
    /// Opens the session builder with the muscle picked. Nil hides the
    /// button (easy cardio has nothing to build).
    var onBuild: ((SessionBuilderEngine.Target) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var contentHeight: CGFloat = 0
    @State private var chromeHeight: CGFloat = 0
    @State private var expanded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Today's plan")
                        .font(AppFont.eyebrow)
                        .tracking(0.8)
                        .textCase(.uppercase)
                        .foregroundStyle(AppColor.textTertiary)
                    Text(title)
                        .font(AppFont.title3)
                        .foregroundStyle(AppColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                }
                Text(why)
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let welcomeBack {
                    Text(welcomeLine(welcomeBack))
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // At accessibility sizes the two choices scroll with the
                // reason, so the pinned footer is one button and the
                // reason keeps the sheet.
                if dynamicTypeSize.isAccessibilitySize {
                    dayChoices
                }
                if case .plan(let plan) = reason, let cited = sources(plan) {
                    planFooter(plan, sources: cited)
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.lg)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        // Inside the pinned footer's inset, so the bottom inset counts
        // the footer as well as the home indicator.
        .onGeometryChange(for: CGFloat.self) {
            $0.safeAreaInsets.top + $0.safeAreaInsets.bottom
        } action: { chromeHeight = $0 }
        .pinnedFooter(fadeHeight: Spacing.md) {
            VStack(spacing: Spacing.sm) {
                if !dynamicTypeSize.isAccessibilitySize {
                    dayChoices
                }
                footerButton
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.lg)
            .padding(.bottom, Spacing.md)
        }
        .liquidGlassPresentation()
        // Set(_:) rather than a literal: before the first measurement both
        // entries are .large, and a duplicate in a Set literal traps.
        .presentationDetents(
            Set<PresentationDetent>(dynamicTypeSize.isAccessibilitySize ? [.large] : [fittedDetent, .large]),
            selection: detentSelection
        )
    }

    /// A detent the height of the reason and its buttons, so a short one
    /// (a dive day) doesn't open on a half-empty sheet; one past the
    /// screen is capped at large by the system.
    private var fittedDetent: PresentationDetent {
        contentHeight > 0 ? .height(contentHeight + chromeHeight) : .large
    }

    /// Opens on the fitted detent once measured; accessibility sizes open
    /// large, where the reason has room above the buttons.
    private var detentSelection: Binding<PresentationDetent> {
        Binding(
            get: { expanded || dynamicTypeSize.isAccessibilitySize ? .large : fittedDetent },
            set: { expanded = $0 == .large && fittedDetent != .large }
        )
    }

    /// Two quiet ways out of the planned session: let it go today, or do
    /// a short one. Side by side while both titles fit at full size,
    /// stacked otherwise, so neither shrinks nor breaks mid-word.
    @ViewBuilder
    private var dayChoices: some View {
        let notToday = TrainingWhyEngine.offersNotToday(reason) ? onNotToday : nil
        let shortVersion = TrainingWhyEngine.offersShortVersion(reason) ? onShortVersion : nil
        if notToday != nil || shortVersion != nil {
            VStack(spacing: Spacing.xs) {
                ViewThatFits(in: .horizontal) {
                    EqualWidthRow(spacing: Spacing.sm) {
                        choiceButtons(notToday: notToday, shortVersion: shortVersion)
                    }
                    VStack(spacing: Spacing.sm) {
                        choiceButtons(notToday: notToday, shortVersion: shortVersion)
                    }
                }
                if notToday != nil {
                    choiceCaption(Text("Not today makes it a rest day and quiets today's workout reminder."))
                }
                if shortVersion != nil {
                    choiceCaption(Text("Short builds a \(SessionBuilderEngine.shortVersionMinutes)-minute session."))
                }
            }
        }
    }

    private func choiceCaption(_ text: Text) -> some View {
        text
            .font(AppFont.footnote)
            .foregroundStyle(AppColor.textSecondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func choiceButtons(notToday: (() -> Void)?, shortVersion: (() -> Void)?) -> some View {
        if let notToday {
            GlassButton(title: "Not today", icon: "moon.zzz", style: .secondary, fillsRow: true) {
                dismiss()
                notToday()
            }
        }
        if let shortVersion {
            GlassButton(
                title: "Short, \(SessionBuilderEngine.shortVersionMinutes) min",
                icon: "timer",
                style: .secondary,
                fillsRow: true
            ) {
                dismiss()
                shortVersion()
            }
        }
    }

    @ViewBuilder
    private var footerButton: some View {
        if case .plan(.lift(let target, _, _)) = reason, let onBuild {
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

    @ViewBuilder
    private func planFooter(_ plan: DayPlanEngine.Plan, sources cited: String) -> some View {
        if case .easyRun(_, _, let unit) = plan, !runs.isEmpty {
            recentRuns(unit: unit)
        }
        Label {
            Text(cited)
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

    private func welcomeLine(_ ramp: ReturnRampEngine.Ramp) -> String {
        if ramp.afterIllness {
            String(localized: "Welcome back. After being sick, your first two sessions start a little lighter. Raise the weight yourself if it feels easy.", comment: "Today's plan sheet — under the reason, while the first two sessions after a sick pause are lowered")
        } else {
            String(localized: "Welcome back after \(ramp.daysOff) days: loads start a little lighter and build back up. Your muscles remember.", comment: "Today's plan sheet — under the reason, while the return ramp lowers the loads. The value is days off.")
        }
    }

    /// The row's own title, so the sheet reads as its answer.
    private var title: String {
        switch reason {
        case .plan(let plan):
            NowActionEngine.Kind.dayPlan(plan).title
        case .lighter(let lighter):
            NowActionEngine.Kind.workout(nil, lighter: lighter).title
        case .routine(let name, _):
            String(localized: "Start \(name)", comment: "Today Now card — start the next routine. The value is the routine's name.")
        }
    }

    private var why: String {
        switch reason {
        case .plan(let plan):
            planWhy(plan)
        case .lighter(let lighter):
            lighterWhy(lighter)
        case .routine(let name, let fit):
            routineWhy(name, fit: fit)
        }
    }

    private func lighterWhy(_ lighter: LighterDayEngine.Reason) -> String {
        let minutes = LighterDayEngine.sessionMinutes
        return switch lighter {
        case .lateShift:
            String(localized: "Late shift yesterday: a short, easy session today. With less time to recover, \(minutes) minutes at easy loads keeps the week going without adding to the tiredness.", comment: "Now card Why sheet — why a lighter workout after a late shift. The value is minutes.")
        case .shortSleep:
            String(localized: "Short night: a short, easy session today. Hard sets feel harder after little sleep, so \(minutes) minutes at easy loads keeps the habit and leaves the heavy work for a rested day.", comment: "Now card Why sheet — why a lighter workout after a short night. The value is minutes.")
        case .lowRecovery:
            String(localized: "Low recovery: a short, easy session today. Your HRV, resting heart rate or overnight vitals are off your usual, so \(minutes) minutes at easy loads keeps you moving while your body catches up.", comment: "Now card Why sheet — why a lighter workout when Health says recovery is low. The value is minutes.")
        case .highStress:
            String(localized: "Stressful days: a shorter session today. You've felt stressed on several of the last days and your watch measured it too. Stress that lasts slows recovery from training, so \(minutes) minutes at your usual weights keeps the progress without adding to the load.", comment: "Now card Why sheet — why a shorter workout after days of felt and measured stress. The value is minutes.")
        case .lowEnergy:
            String(localized: "Low energy: a short, easy session today. Your check-in says energy is low, so \(minutes) minutes at easy loads keeps the habit without pushing through it.", comment: "Now card Why sheet — why a lighter workout after a low-energy check-in. The value is minutes.")
        case .illness(let signals):
            String(localized: "Your \(phrase(signals)) are higher than usual: take it easy today. \(minutes) easy minutes or a day off, whichever feels right.", comment: "Now card Why sheet — why a lighter workout when two or three overnight readings rose together. First value is a list, e.g. resting heart rate and wrist temperature; second is minutes.")
        case .illnessRest(let signals):
            String(localized: "Your \(phrase(signals)) have been higher than usual two nights in a row: rest or take an easy walk today. Training can wait until they settle.", comment: "Now card Why sheet — why a rest or walk day after two nights of higher overnight readings. The value is a list, e.g. resting heart rate and wrist temperature.")
        }
    }

    /// The readings that rose, as one list: "resting heart rate and wrist temperature".
    private func phrase(_ signals: [IllnessWatchEngine.Signal]) -> String {
        signals.map { signal -> String in
            switch signal {
            case .restingHeartRate:
                String(localized: "resting heart rate", comment: "Now card Why sheet — one reading in a list of those that rose overnight")
            case .wristTemperature:
                String(localized: "wrist temperature", comment: "Now card Why sheet — one reading in a list of those that rose overnight")
            case .respiratoryRate:
                String(localized: "breathing rate", comment: "Now card Why sheet — one reading in a list of those that rose overnight")
            }
        }
        .formatted(.list(type: .and))
    }

    private func routineWhy(_ name: String, fit: TrainingWhyEngine.RoutineFit) -> String {
        switch fit {
        case .behind(let target, let setsLeft):
            String(localized: "\(name) fits today: it trains the \(target.displayName.localizedLowercase) muscle group, which is rested and \(setsLeft) hard sets short of this week's target.", comment: "Now card Why sheet — why the next routine fits. First value is the routine's name, second a lowercased muscle group, e.g. shoulders, third the hard sets left this week.")
        case .planned:
            String(localized: "You picked \(name) in last night's close, so the morning starts without a choice to make.", comment: "Now card Why sheet — why the routine picked in the evening close. The value is the routine's name.")
        case .rotation:
            String(localized: "\(name) is next in your rotation: it follows the routine you trained last, so each one gets its turn.", comment: "Now card Why sheet — why the next routine in the rotation. The value is the routine's name.")
        }
    }

    private func planWhy(_ plan: DayPlanEngine.Plan) -> String {
        switch plan {
        case .lift(let target, _, true):
            String(localized: "The \(target.displayName.localizedLowercase) muscle group has recovered since you last trained it. You're in a cut: strength work protects muscle; no need to chase extra sets. Failure isn't needed: stopping 1 to 3 reps short works about as well.", comment: "Today's plan sheet — why this muscle while the diet phase is a steep calorie deficit. The value is a lowercased muscle group, e.g. shoulders.")
        case .lift(let target, let setsLeft, _) where setsLeft > 0:
            String(localized: "The \(target.displayName.localizedLowercase) muscle group has recovered since you last trained it, and it's \(setsLeft) hard sets under this week's target. More weekly sets bring more growth, with smaller gains past about 10 to 20 a week. Failure isn't needed: stopping 1 to 3 reps short works about as well.", comment: "Today's plan sheet — why this muscle. First value is a lowercased muscle group, e.g. shoulders, second is hard sets left this week.")
        case .lift(let target, _, _):
            String(localized: "The \(target.displayName.localizedLowercase) muscle group is your most rested, and this week's sets are already in. A session for it now keeps the weekly volume even. Failure isn't needed: stopping 1 to 3 reps short works about as well.", comment: "Today's plan sheet — why this muscle once its weekly sets are met. The value is a lowercased muscle group, e.g. shoulders.")
        case .easyCardio:
            String(localized: "Every big muscle still needs rest after your last sessions. Easy cardio, where you can still talk, builds fitness without slowing their recovery. Cycling or walking go easiest on the legs.", comment: "Today's plan sheet — why easy cardio today")
        case .easyRun:
            String(localized: "Your big muscles are still recovering. An easy run at a pace you can talk at builds your aerobic base without costing recovery.", comment: "Today's plan sheet — why an easy run today")
        case .afterDive:
            String(localized: "You dived today. Heavy lifts can wait until tomorrow. The dive counts as today's cardio.", comment: "Today's plan sheet — why rest or an easy walk after a dive in Health today. Never give a number of hours.")
        case .calisthenics(let skill):
            String(localized: "\(skill.stepName) is your next step, and the session puts skills first while you're fresh.", comment: "Today's plan sheet — why today's calisthenics session. The value is the step's exercise name, e.g. Tuck Front Lever.")
        }
    }

    /// The studies behind the plan; nil after a dive, which rests on dive
    /// guidance rather than a study to cite, and isn't the plan's pick.
    private func sources(_ plan: DayPlanEngine.Plan) -> String? {
        switch plan {
        case .lift:
            String(localized: "Pelland et al. 2024, weekly volume. Refalo et al. 2023, reps before failure.", comment: "Today's plan sheet — the studies behind a muscle pick. Author names and years stay as they are.")
        case .easyCardio:
            String(localized: "Milanović et al. 2015, cardio and fitness. Lundberg et al. 2022, cardio and muscle growth.", comment: "Today's plan sheet — the studies behind easy cardio. Author names and years stay as they are.")
        case .easyRun:
            String(localized: "Seiler 2010; Stöggl & Sperlich 2014", comment: "Today's plan sheet — the studies behind easy running. Author names and years stay as they are.")
        case .calisthenics:
            String(localized: "Recommended Routine, r/bodyweightfitness. Low 2016, Overcoming Gravity.", comment: "Today's plan sheet — the sources behind a calisthenics session. Names and years stay as they are.")
        case .afterDive:
            nil
        }
    }
}

/// Buttons side by side at equal width. Its ideal width is what the
/// widest title needs in every column, so a `ViewThatFits` falls back to
/// a stack before any title would have to shrink.
private struct EqualWidthRow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = proposal.width ?? idealWidth(subviews)
        let column = columnWidth(width, count: subviews.count)
        let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = columnWidth(bounds.width, count: subviews.count)
        for (index, subview) in subviews.enumerated() {
            subview.place(
                at: CGPoint(x: bounds.minX + CGFloat(index) * (column + spacing), y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: column, height: bounds.height)
            )
        }
    }

    private func idealWidth(_ subviews: Subviews) -> CGFloat {
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return widest * CGFloat(subviews.count) + spacing * CGFloat(subviews.count - 1)
    }

    private func columnWidth(_ width: CGFloat, count: Int) -> CGFloat {
        max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
    }
}
