import SwiftUI

/// "Plan the week" inside the weekly check-in, WOOP in four taps: pick one
/// process goal, check it feels doable (or make it smaller), name the inner
/// obstacle, and take one of two if-then plans for it. Once the week has a
/// plan the step shows it; at the turn of the week it asks how last week's
/// went, then one tap keeps it.
struct WeeklyPlanStep: View {
    typealias Wish = WeeklyIntention.Wish
    typealias Obstacle = WeeklyIntention.Obstacle

    let inputs: WeeklyIntentionEngine.Inputs

    private enum Step: Equatable {
        case wish
        case feasibility(Wish)
        case obstacle(Wish)
        case plan(Wish, Obstacle)
    }

    @State private var store = WeeklyIntentionStore.shared
    /// Nil shows the week's plan, or last week's to keep, or the first step.
    @State private var step: Step?

    private let calendar = Calendar.current

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Plan the week")
                .font(AppFont.scaled(11, weight: .semibold))
                .tracking(0.8)
                .textCase(.uppercase)
                .foregroundStyle(AppColor.textSecondary)
                .accessibilityAddTraits(.isHeader)
            content
                .transition(.contentAppear)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appAnimation(AppAnimation.settle, value: step)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("weekly-plan-step")
    }

    @ViewBuilder
    private var content: some View {
        if let step {
            stepView(step)
        } else if let planned = plannedIntention {
            PlanSummary(intention: planned, calendar: calendar)
            secondaryButton("Plan again", identifier: "weekly-plan-again") { step = .wish }
        } else if let previous = WeeklyIntentionEngine.keepOffer(store.intentions, now: Date(), calendar: calendar) {
            lastWeek(previous)
        } else {
            stepView(.wish)
        }
    }

    @ViewBuilder
    private func stepView(_ step: Step) -> some View {
        switch step {
        case .wish:
            wishStep
        case .feasibility(let wish):
            feasibilityStep(wish)
        case .obstacle(let wish):
            obstacleStep(wish)
        case .plan(let wish, let obstacle):
            planStep(wish, obstacle: obstacle)
        }
    }

    // MARK: - Last week

    /// Last week's plan, then how it went, then whether to keep it: the
    /// answer comes before the next goal is asked for.
    @ViewBuilder
    private func lastWeek(_ previous: WeeklyIntention) -> some View {
        prompt("Last week")
        PlanSummary(intention: previous, calendar: calendar)
        outcomePicker(previous)
        if previous.outcome != nil {
            HStack(spacing: Spacing.sm) {
                if WeeklyIntentionEngine.suggestsKeeping(previous.outcome) {
                    primaryButton("Keep this plan", identifier: "weekly-plan-keep") { keep(previous) }
                    secondaryButton("Plan something new", identifier: "weekly-plan-new") { step = .wish }
                } else {
                    primaryButton("Plan something new", identifier: "weekly-plan-new") { step = .wish }
                    secondaryButton("Keep this plan", identifier: "weekly-plan-keep") { keep(previous) }
                }
            }
        }
    }

    private func outcomePicker(_ previous: WeeklyIntention) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            prompt("Did it go?")
            FlowLayout(spacing: Spacing.chipSpacing) {
                ForEach(WeeklyIntention.Outcome.allCases) { outcome in
                    GlassChip(verbatim: outcome.title, isSelected: previous.outcome == outcome) {
                        store.setOutcome(outcome, forWeekKey: previous.weekKey)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("weekly-plan-outcome")
        }
    }

    // MARK: - Steps

    private var wishStep: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            prompt("Pick one goal for the week")
            FlowLayout(spacing: Spacing.chipSpacing) {
                ForEach(WeeklyIntentionEngine.suggestions(inputs), id: \.self) { wish in
                    GlassChip(verbatim: WeeklyIntentionEngine.title(wish, calendar: calendar), isSelected: false) {
                        step = .feasibility(wish)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("weekly-plan-wishes")
        }
    }

    private func feasibilityStep(_ wish: Wish) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(verbatim: WeeklyIntentionEngine.title(wish, calendar: calendar))
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
                .contentTransition(.numericText())
            prompt("Feels doable?")
            HStack(spacing: Spacing.sm) {
                primaryButton("Yes", identifier: "weekly-plan-doable") { step = .obstacle(wish) }
                if let smaller = WeeklyIntentionEngine.smaller(wish) {
                    secondaryButton("Make it smaller", identifier: "weekly-plan-smaller") { step = .feasibility(smaller) }
                }
            }
        }
    }

    private func obstacleStep(_ wish: Wish) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            prompt("What could get in the way?")
            FlowLayout(spacing: Spacing.chipSpacing) {
                ForEach(Obstacle.allCases) { obstacle in
                    GlassChip(verbatim: obstacle.title, isSelected: false) {
                        step = .plan(wish, obstacle)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("weekly-plan-obstacles")
        }
    }

    private func planStep(_ wish: Wish, obstacle: Obstacle) -> some View {
        let plans = WeeklyIntentionEngine.ifThens(for: wish.kind, obstacle: obstacle)
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            prompt("Pick your if-then plan")
            ForEach(plans.indices, id: \.self) { index in
                IfThenOption(text: plans[index]) { save(wish, obstacle: obstacle, planIndex: index) }
                    .accessibilityIdentifier("weekly-plan-option-\(index)")
            }
        }
    }

    // MARK: - Pieces

    private func prompt(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(AppFont.subheadline)
            .foregroundStyle(AppColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func primaryButton(_ title: LocalizedStringKey, identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            Text(title)
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.accentInkOnWash)
                .padding(.horizontal, Spacing.lg)
                .frame(minHeight: Spacing.minimumHitTarget)
                .glassControl(.capsule, tint: AppColor.accentPrimary.opacity(0.15))
        }
        .buttonStyle(.scalePress)
        .accessibilityIdentifier(identifier)
    }

    private func secondaryButton(_ title: LocalizedStringKey, identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            Text(title)
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.textPrimary)
                .padding(.horizontal, Spacing.lg)
                .frame(minHeight: Spacing.minimumHitTarget)
                .glassControl(.capsule)
        }
        .buttonStyle(.scalePress)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Saving

    private var plannedIntention: WeeklyIntention? {
        WeeklyIntentionEngine.plannedWeekStart(now: Date(), calendar: calendar)
            .flatMap { store.intention(forWeekOf: $0, calendar: calendar) }
    }

    private func save(_ wish: Wish, obstacle: Obstacle, planIndex: Int) {
        guard let intention = WeeklyIntentionEngine.intention(
            wish: wish, obstacle: obstacle, planIndex: planIndex, now: Date(), calendar: calendar
        ) else { return }
        Haptics.success()
        store.set(intention)
        step = nil
    }

    private func keep(_ previous: WeeklyIntention) {
        guard let kept = WeeklyIntentionEngine.kept(previous, now: Date(), calendar: calendar) else { return }
        Haptics.success()
        store.set(kept)
    }
}

/// A plan as it stands: the wish, then its if-then sentence.
private struct PlanSummary: View {
    let intention: WeeklyIntention
    let calendar: Calendar

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(verbatim: WeeklyIntentionEngine.title(intention.wish, calendar: calendar))
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
            Text(verbatim: WeeklyIntentionEngine.ifThen(intention))
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("weekly-plan-summary")
    }
}

/// One pre-written if-then plan; a tap takes it.
private struct IfThenOption: View {
    let text: String
    let onPick: () -> Void

    var body: some View {
        Button(action: onPick) {
            Text(verbatim: text)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget, alignment: .leading)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.sm)
                .glassControl(.rect(cornerRadius: Spacing.smallCornerRadius))
        }
        .buttonStyle(.scalePress)
    }
}
