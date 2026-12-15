import SwiftUI

/// One habit as a checklist row: icon, name, schedule and streak in a
/// line under it, and the check button. The half-year heatmap and the
/// best/total stats live in the habit's editor, so a list of five
/// habits reads as five things to tick, not five dashboards.
struct HabitRowCard: View {
    let habit: Habit
    let summary: HabitsService.Summary
    /// Set only for `.timesPerWeek` habits: this week's ticks and target.
    let weekly: (count: Int, target: Int)?
    let onToggleToday: () -> Void
    /// Takes one off a countable habit's count for today.
    let onRemoveOne: () -> Void
    let onTap: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var completionTrigger = 0

    private static let todayButtonSize: CGFloat = 28

    var body: some View {
        Button(action: onTap) {
            // The app's one card recipe, so a habit row reads as the same
            // paper as Today's habit card instead of a grey bordered tile.
            header
                .padding(Spacing.cardPadding)
                .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        // A sibling of the card's Button rather than nested in its label,
        // so its taps don't route through the card. Drawn over the
        // header's reserved slot.
        .overlayPreferenceValue(TodayButtonSlotKey.self) { slot in
            GeometryReader { proxy in
                if let slot {
                    let rect = proxy[slot]
                    todayButton.position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
        // The combined card swallows `todayButton`, so expose its toggle
        // as a custom action or VoiceOver can only open the editor.
        .accessibilityActions {
            if let toggleActionName {
                Button(action: onToggleToday) { toggleActionName }
            }
            if canRemoveOne {
                Button("Remove one", action: onRemoveOne)
            }
        }
        .onChange(of: summary.isCompletedToday) { _, completed in
            guard completed else { return }
            completionTrigger &+= 1
        }
    }

    private var header: some View {
        HStack(spacing: Spacing.sm) {
            MilestoneArtwork(
                symbol: habit.iconSymbol,
                tint: habit.tint,
                size: 32,
                style: .symbol,
                trigger: completionTrigger,
                playsOnArrival: false
            )
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(habit.name)
                    .font(AppFont.headline)
                    .foregroundStyle(summary.isSkippedToday ? AppColor.textSecondary : AppColor.textPrimary)
                    .lineLimit(2)
                Text(detailLine)
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .lineLimit(2)
                    .contentTransition(.numericText())
            }
            .layoutPriority(1)
            Spacer(minLength: Spacing.sm)
            Color.clear
                .frame(width: Self.todayButtonSize, height: Self.todayButtonSize)
                .anchorPreference(key: TodayButtonSlotKey.self, value: .bounds) { $0 }
        }
    }

    /// A finished count ignores further taps, so an over-tap needs its
    /// own way back down. The row's context menu offers the same action.
    private var canRemoveOne: Bool {
        habit.isCountable && summary.todayValue > 0
    }

    /// Nil for a finished count, whose ring tap does nothing.
    private var toggleActionName: Text? {
        if isCountAtTarget { return nil }
        if summary.isCompletedToday { return Text("Mark incomplete") }
        return habit.isCountable ? Text("Add one") : Text("Mark complete")
    }

    private var todayStatus: String {
        let done: String
        if summary.isSkippedToday {
            return String(localized: "Not today")
        } else if summary.isShortToday {
            done = String(localized: "Done today, 2-minute version")
        } else if summary.isCompletedToday {
            done = String(localized: "Done today")
        } else if habit.isCountable {
            done = String(localized: "\(summary.todayValue) of \(summary.todayTarget) today")
        } else {
            done = String(localized: "Not done today")
        }
        return [done, dueStatus].compactMap { $0 }.joined(separator: ", ")
    }

    /// Off-day and weekly-target state, so a row that needs nothing today
    /// doesn't read like one still waiting.
    private var dueStatus: String? {
        if summary.isSkippedToday { return String(localized: "Not today") }
        if let weekly {
            return weekly.count >= weekly.target
                ? String(localized: "Done for this week")
                : String(localized: "\(weekly.count) of \(weekly.target) this week")
        }
        return isRestDay ? String(localized: "Not due today") : nil
    }

    private var isRestDay: Bool {
        !summary.isDueToday && !summary.isCompletedToday
    }

    private var streakLabel: String {
        habit.schedule.countsStreakInWeeks
            ? String(localized: "\(summary.currentStreak) week streak")
            : String(localized: "\(summary.currentStreak) day streak")
    }

    /// The streak only once there is one, as the detail line shows it,
    /// and a reminder tied to the day, as the detail line names it.
    private var accessibilityText: String {
        var parts = [habit.name, todayStatus]
        if habit.reminderTime != nil, let anchor = habit.reminderAnchor { parts.append(anchor.title) }
        if summary.currentStreak > 0 { parts.append(streakLabel) }
        parts.append(totalDaysLabel)
        return parts.joined(separator: ". ") + "."
    }

    private var totalDaysLabel: String {
        String(localized: "\(summary.totalCompletedDays) days total")
    }

    /// "3/8 · Daily · Before bed · 5 day streak" — today's count for a
    /// countable habit, the schedule as plain text instead of a tinted
    /// badge, a reminder tied to the day rather than the clock, the week's
    /// progress or off-day, and the streak only once there is one.
    private var detailLine: String {
        var parts: [String] = []
        if habit.isCountable { parts.append("\(summary.todayValue)/\(summary.todayTarget)") }
        parts.append(habit.schedule.displayName)
        if habit.reminderTime != nil, let anchor = habit.reminderAnchor { parts.append(anchor.title) }
        if let dueStatus { parts.append(dueStatus) }
        if summary.isShortToday { parts.append(String(localized: "2-minute version")) }
        if summary.currentStreak > 0 {
            parts.append(streakLabel)
        } else if isBackOnTrackDay {
            parts.append(String(localized: "Back on track today"))
        }
        return parts.joined(separator: " · ")
    }

    /// Yesterday was missed and today is still open: a neutral nudge in
    /// the streak's place, never a count of what broke.
    private var isBackOnTrackDay: Bool {
        summary.missedYesterday && summary.isDueToday && !summary.isCompletedToday && summary.totalCompletedDays > 0
    }

    private var isCountAtTarget: Bool {
        habit.isCountable && summary.todayValue >= summary.todayTarget
    }

    private var todayButton: some View {
        Button {
            // A finished count only acknowledges the tap; Remove one lives
            // in the context menu.
            guard !isCountAtTarget else {
                Haptics.impact(.soft)
                return
            }
            // The completing tap gets DataStore's success haptic instead.
            if summary.isCompletedToday || summary.todayValue + 1 < summary.todayTarget {
                Haptics.impact(.soft)
            }
            withAnimation(AppAnimation.motionAware(AppAnimation.springSnappy, reduceMotion: reduceMotion)) { onToggleToday() }
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(checkRingColor, lineWidth: 1.5)
                    .frame(width: Self.todayButtonSize, height: Self.todayButtonSize)
                if summary.isCompletedToday {
                    Circle()
                        .fill(habit.tint)
                        .frame(width: 22, height: 22)
                        .transition(.scale.combined(with: .opacity))
                    // The circles are fixed, so the glyph stops growing at
                    // xxxLarge instead of spilling over the ring.
                    Image(systemName: "checkmark")
                        .font(AppFont.scaled(11, weight: .bold, in: min(dynamicTypeSize, .xxxLarge)))
                        .foregroundStyle(AppColor.background)
                        .symbolEffect(.bounce, value: summary.isCompletedToday)
                        .transition(.scale.combined(with: .opacity))
                } else if summary.isSkippedToday {
                    Image(systemName: "minus")
                        .font(AppFont.scaled(11, weight: .bold, in: min(dynamicTypeSize, .xxxLarge)))
                        .foregroundStyle(AppColor.textTertiary)
                        .transition(.scale.combined(with: .opacity))
                } else if summary.todayProgress > 0 {
                    Circle()
                        .trim(from: 0, to: summary.todayProgress)
                        .stroke(habit.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 22, height: 22)
                        .rotationEffect(.degrees(-90))
                }
            }
            // Grow the hit area to 44pt without growing the header row.
            .contentShape(Circle().inset(by: -(Spacing.minimumHitTarget - Self.todayButtonSize) / 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(todayButtonLabel)
        .accessibilityValue(todayButtonValue)
    }

    private var checkRingColor: Color {
        if summary.isCompletedToday { return habit.tint }
        return isRestDay ? AppColor.textTertiary : AppColor.glassBorderActive
    }

    /// A tap on a countable habit adds one toward the target rather than
    /// completing it, so say so.
    private var todayButtonLabel: Text {
        if summary.isCompletedToday { return Text("Completed today") }
        return habit.isCountable ? Text("Add one") : Text("Mark complete for today")
    }

    private var todayButtonValue: Text {
        guard habit.isCountable else { return Text("") }
        return Text("\(summary.todayValue) of \(summary.todayTarget)")
    }
}

/// Bounds of the header slot `todayButton` is drawn over.
private struct TodayButtonSlotKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}
