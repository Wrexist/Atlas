import SwiftUI

/// Starting points for a first goal, one tap each. Each fills in the
/// editor; nothing is saved until the user adds it.
enum GoalTemplate: CaseIterable, Identifiable {
    case read, language, project, home, write

    var id: Self { self }

    var title: String {
        switch self {
        case .read:     return String(localized: "Read")
        case .language: return String(localized: "Learn a language")
        case .project:  return String(localized: "Side project")
        case .home:     return String(localized: "Tidy up at home")
        case .write:    return String(localized: "Write")
        }
    }

    var icon: String {
        switch self {
        case .read:     return "book.fill"
        case .language: return "graduationcap.fill"
        case .project:  return "lightbulb.fill"
        case .home:     return "house.fill"
        case .write:    return "pencil.and.outline"
        }
    }

    func makeGoal() -> PersonalGoal {
        switch self {
        case .read:
            return PersonalGoal(title: title, iconSymbol: icon, target: 120, step: 20, sessionMinutes: 20, timeOfDay: .evening)
        case .language:
            return PersonalGoal(title: title, iconSymbol: icon, target: 105, step: 15, sessionMinutes: 15)
        case .project:
            return PersonalGoal(title: title, iconSymbol: icon, target: 180, step: 45, sessionMinutes: 45)
        case .home:
            return PersonalGoal(title: title, iconSymbol: icon, measure: .sessions, target: 3, step: 1, sessionMinutes: 30)
        case .write:
            return PersonalGoal(title: title, iconSymbol: icon, target: 60, step: 20, sessionMinutes: 20)
        }
    }
}

/// The Goals page of Habits: the goal that fits the free time you have
/// right now, then every goal with its progress.
struct GoalsSection: View {
    let goals: [PersonalGoal]
    let logs: [PersonalGoalLog]
    let work: WorkSchedule?
    /// The day's load and the workout still ahead, as Today reads them.
    var conditions = GoalEngine.Conditions()
    let onNew: () -> Void
    let onTemplate: (GoalTemplate) -> Void
    let onEdit: (PersonalGoal) -> Void
    let onLog: (PersonalGoal) -> Void
    let onTogglePause: (PersonalGoal) -> Void
    let onDelete: (PersonalGoal) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if goals.isEmpty {
            emptyState
        } else {
            // Re-read each minute so the free-time card follows the day.
            TimelineView(.everyMinute) { context in
                VStack(spacing: Spacing.md) {
                    freeTimeCard(now: context.date)
                    ForEach(goals) { goal in
                        card(for: goal, now: context.date)
                    }
                }
            }
        }
    }

    // MARK: - Cards

    private func card(for goal: PersonalGoal, now: Date) -> some View {
        GoalCard(
            goal: goal,
            progress: GoalEngine.progress(of: goal, entries: logs, now: now, calendar: .current),
            onLog: { onLog(goal) },
            onTap: { onEdit(goal) }
        )
        .contextMenu {
            Button {
                onEdit(goal)
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            Button {
                onTogglePause(goal)
            } label: {
                if goal.isPaused {
                    Label("Resume", systemImage: "play")
                } else {
                    Label("Pause", systemImage: "pause")
                }
            }
            Button(role: .destructive) {
                onDelete(goal)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .transition(.asymmetric(
            insertion: .opacity.combined(with: .move(edge: .top)),
            removal: .opacity.combined(with: .scale(scale: 0.96))
        ))
    }

    @ViewBuilder
    private func freeTimeCard(now: Date) -> some View {
        if let pick = GoalEngine.suggestion(goals: goals, entries: logs, work: work, now: now, calendar: .current, conditions: conditions) {
            let goal = pick.candidate.goal
            HStack(spacing: Spacing.sm) {
                MilestoneArtwork(
                    symbol: goal.iconSymbol,
                    tint: AppColor.accentPrimary,
                    size: 32,
                    style: .symbol,
                    playsOnArrival: false
                )
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Free time now")
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                    Text(verbatim: goal.title)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(verbatim: freeLine(goal: goal, free: pick.freeMinutes))
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
            }
            .padding(Spacing.cardPadding)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius, tinted: true)
            .accessibilityElement(children: .combine)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private func freeLine(goal: PersonalGoal, free: Int) -> String {
        String(localized: "About \(GoalFormat.minutes(free)) free. A sitting takes \(GoalFormat.minutes(goal.sessionMinutes)).")
    }

    // MARK: - Empty

    private var emptyState: some View {
        VStack(spacing: Spacing.xl) {
            EmptyStateView(
                icon: "target",
                title: "No goals yet",
                message: "Pick something to work on when the day has room. Winday nudges you now and then.",
                action: .init(title: "Create your first goal", icon: "plus", perform: onNew),
                capsTextSize: false
            )
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Or start from one of these")
                    .font(AppFont.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(GoalTemplate.allCases) { template in
                    templateRow(template)
                }
            }
        }
        .padding(.top, Spacing.lg)
    }

    private func templateRow(_ template: GoalTemplate) -> some View {
        Button {
            Haptics.selection()
            onTemplate(template)
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: template.icon)
                    .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                    .foregroundStyle(AppColor.accentInkOnWash)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                Text(verbatim: template.title)
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.cardPadding)
            .frame(minHeight: Spacing.minimumHitTarget + Spacing.sm)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
    }
}
