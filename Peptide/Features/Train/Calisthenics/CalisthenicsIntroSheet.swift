import SwiftUI

/// Three short pages: the skills to aim for, where the user stands on
/// each ladder, and whether calisthenics trains the whole body or the
/// upper body next to the gym. A ladder with history needs no answer:
/// the workouts already place it.
struct CalisthenicsIntroSheet: View {
    let initial: CalisthenicsPreferences?
    let history: [SkillLadderEngine.Log]
    let onFinish: (CalisthenicsPreferences) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var page = 0
    @State private var goals: [CalisthenicsLadder.ID]
    @State private var startSteps: [String: Int]
    @State private var withGym: Bool

    private static let lastPage = 2
    private static let goalFigure: CGFloat = 96
    private static let stepFigure: CGFloat = 56

    init(initial: CalisthenicsPreferences?, history: [SkillLadderEngine.Log], onFinish: @escaping (CalisthenicsPreferences) -> Void) {
        self.initial = initial
        self.history = history
        self.onFinish = onFinish
        _goals = State(initialValue: initial?.goals ?? [.frontLever, .handstand])
        _startSteps = State(initialValue: initial?.startSteps ?? [:])
        _withGym = State(initialValue: initial?.withGym ?? false)
    }

    private var draft: CalisthenicsPreferences {
        CalisthenicsPreferences(enabled: true, goals: goals, startSteps: startSteps, withGym: withGym)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    header
                    switch page {
                    case 0: goalsPage
                    case 1: levelsPage
                    default: layoutPage
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.vertical, Spacing.lg)
                .readableContentWidth()
                .id(page)
                .transition(.opacity)
            }
            .safeAreaInset(edge: .bottom) { footer }
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle(Text("Calisthenics"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if page > 0 {
                        Button("Back") { turn(to: page - 1) }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }

    // MARK: Header and footer

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("\(page + 1) of \(Self.lastPage + 1)")
                .font(AppFont.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AppColor.accentPrimary)
            Text(title)
                .font(AppFont.title2)
                .foregroundStyle(AppColor.textPrimary)
            Text(subtitle)
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var title: String {
        switch page {
        case 0: String(localized: "What do you want to reach?")
        case 1: String(localized: "Where are you now?")
        default: String(localized: "How do you train?")
        }
    }

    private var subtitle: String {
        switch page {
        case 0: String(localized: "Pick the skills to work towards. Pull-ups, dips, rows, push-ups and core are always in.")
        case 1: String(localized: "Tap the hardest step you can do at its target. Not sure: the first session is your test, and Winday moves you after it.")
        default: String(localized: "Winday builds each session from your steps, recovery and the week's training.")
        }
    }

    private var footer: some View {
        let isLast = page == Self.lastPage
        return PrimaryCTAButton(title: isLast ? LocalizedStringKey("Start calisthenics") : LocalizedStringKey("Next"),
                                icon: isLast ? "checkmark" : nil) {
            Haptics.impact(.medium)
            if isLast {
                onFinish(draft)
                dismiss()
            } else {
                turn(to: page + 1)
            }
        }
        .accessibilityIdentifier("calisthenics-intro-next")
        .padding(.horizontal, Spacing.screenPadding)
        .padding(.bottom, Spacing.sm)
    }

    private func turn(to next: Int) {
        AppAnimation.with(AppAnimation.springSmooth) { page = next }
    }

    // MARK: Goals

    private var goalsPage: some View {
        VStack(spacing: Spacing.md) {
            ForEach(CalisthenicsLadder.skillGoals, id: \.self) { id in
                goalTile(id)
            }
        }
    }

    private func goalTile(_ id: CalisthenicsLadder.ID) -> some View {
        let ladder = CalisthenicsLadder.ladder(id)
        let isOn = goals.contains(id)
        return Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.springSnappy) {
                if isOn { goals.removeAll { $0 == id } } else { goals.append(id) }
            }
        } label: {
            rowLayout {
                if let last = ladder.steps.last, let motion = SkillPose.motion(for: last.exerciseID, loaded: last.addsLoad) {
                    SkillMotionFigure(motion: motion)
                        .frame(width: Self.goalFigure, height: Self.goalFigure)
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(ladder.title)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("\(ladder.steps.count) steps")
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(AppFont.title3)
                    .foregroundStyle(isOn ? AppColor.accentPrimary : AppColor.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(Spacing.cardPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .glassSurface(cornerRadius: Spacing.cardCornerRadius, tinted: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("calisthenics-goal-\(id.rawValue)")
    }

    /// Figure beside the text, or above it at accessibility sizes so the
    /// words keep the full width.
    private var rowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.md))
            : AnyLayout(HStackLayout(spacing: Spacing.lg))
    }

    private var headerLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
    }

    // MARK: Levels

    private var levelsPage: some View {
        VStack(spacing: Spacing.md) {
            ForEach(draft.ladders, id: \.self) { id in
                levelCard(CalisthenicsLadder.ladder(id))
            }
        }
    }

    private func levelCard(_ ladder: CalisthenicsLadder) -> some View {
        let fromHistory = history.contains { SkillLadderEngine.isAttempt($0) && ladder.stepIndex(of: $0.exerciseID) != nil }
        let chosen = startSteps[ladder.id.rawValue]
        let shown = chosen ?? CalisthenicsPreferences.defaultStartStep(ladder.id)
        let step = ladder.steps[min(shown, ladder.steps.count - 1)]
        return VStack(alignment: .leading, spacing: Spacing.md) {
            headerLayout {
                Text(ladder.title)
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer(minLength: Spacing.sm)
                }
                if !fromHistory {
                    notSureButton(ladder, isOn: chosen == nil)
                }
            }
            if fromHistory {
                Text("Placed from your workouts.")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.sm) {
                        ForEach(Array(ladder.steps.enumerated()), id: \.offset) { index, candidate in
                            stepTile(ladder, index: index, step: candidate, isOn: chosen == index)
                        }
                    }
                    .padding(.vertical, Spacing.xxs)
                }
                Text("\(ExerciseLibrary.shared.displayName(for: step.exerciseID)) · \(CalisthenicsCopy.target(step))")
                    .font(AppFont.footnote)
                    .foregroundStyle(chosen == nil ? AppColor.textSecondary : AppColor.textPrimary)
                    .contentTransition(.opacity)
            }
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    private func notSureButton(_ ladder: CalisthenicsLadder, isOn: Bool) -> some View {
        Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.springSnappy) { startSteps[ladder.id.rawValue] = nil }
        } label: {
            Text("Not sure")
                .font(AppFont.caption2.weight(.semibold))
                .foregroundStyle(isOn ? AppColor.accentPrimary : AppColor.textSecondary)
                .padding(.horizontal, Spacing.md)
                .frame(minHeight: Spacing.minimumHitTarget)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func stepTile(_ ladder: CalisthenicsLadder, index: Int, step: CalisthenicsLadder.Step, isOn: Bool) -> some View {
        Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.springSnappy) { startSteps[ladder.id.rawValue] = index }
        } label: {
            Group {
                if let pose = SkillPose.pose(for: step.exerciseID, loaded: step.addsLoad) {
                    SkillPoseFigure(pose: pose)
                }
            }
            .frame(width: Self.stepFigure, height: Self.stepFigure)
            .padding(Spacing.xs)
            .background {
                RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                    .fill(isOn ? AppColor.accentPrimary.opacity(0.14) : AppColor.surfaceSecondary)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                    .stroke(isOn ? AppColor.accentPrimary : AppColor.glassBorder, lineWidth: isOn ? 2 : 0.5)
            }
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.94))
        .accessibilityLabel(Text("\(ExerciseLibrary.shared.displayName(for: step.exerciseID)), step \(index + 1) of \(ladder.steps.count)"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Layout

    private var layoutPage: some View {
        VStack(spacing: Spacing.md) {
            layoutOption(
                isGym: false,
                title: String(localized: "Calisthenics only"),
                detail: String(localized: "Whole body, three to four sessions a week, legs included.")
            )
            layoutOption(
                isGym: true,
                title: String(localized: "Next to the gym"),
                detail: String(localized: "Upper body and skills here; legs stay in your gym workouts.")
            )
        }
    }

    private func layoutOption(isGym: Bool, title: String, detail: String) -> some View {
        let isOn = withGym == isGym
        return Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.springSnappy) { withGym = isGym }
        } label: {
            HStack(spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(detail)
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(AppFont.title3)
                    .foregroundStyle(isOn ? AppColor.accentPrimary : AppColor.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(Spacing.cardPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .glassSurface(cornerRadius: Spacing.cardCornerRadius, tinted: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
