import SwiftUI

/// One tappable habit pill — completion ring/checkmark + name + optional
/// count or weekly progress + streak flame. Presentational: the parent
/// supplies the current state and the handlers, which route through
/// `DataStore.toggleHabitEntry` where the completion celebration fires.
struct HabitCompletionChip: View {
    let habit: Habit
    let isCompleted: Bool
    let currentStreak: Int
    let todayValue: Int
    /// Set only for countable habits — the count the day is judged against.
    let target: Int?
    /// Set only for `.timesPerWeek` habits — shows "X/N" for the week.
    let weeklyCount: Int?
    let weeklyTarget: Int?
    let onTap: () -> Void
    /// Takes one off a countable habit's count.
    let onRemoveOne: () -> Void
    /// Clears a countable habit's count for the day.
    let onReset: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Off on a past day that can no longer be logged; the explicit
    /// colours below wouldn't dim on their own.
    @Environment(\.isEnabled) private var isEnabled
    @State private var completionTrigger = 0

    var body: some View {
        Button {
            // A tap past the target would reset the count to zero, so a
            // finished count only acknowledges the tap; Remove one and
            // Reset count live in the context menu.
            guard !isCountAtTarget else {
                Haptics.impact(.soft)
                return
            }
            // Every step and un-tick is felt; the completing tap gets
            // DataStore's success haptic instead.
            if isCompleted || target.map({ todayValue + 1 < $0 }) == true {
                Haptics.impact(.soft)
            }
            withAnimation(AppAnimation.motionAware(AppAnimation.springSnappy, reduceMotion: reduceMotion)) { onTap() }
        } label: {
            HStack(spacing: Spacing.xs) {
                marker
                    .completionPulse(trigger: completionTrigger, isActive: isCompleted)
                Text(habit.name)
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(isCompleted ? AppColor.textSecondary : AppColor.textPrimary)
                    .lineLimit(1)
                if let target {
                    Text("\(todayValue)/\(target)")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(habit.tint)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                if let weeklyCount, let weeklyTarget {
                    Text("\(weeklyCount)/\(weeklyTarget)")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(habit.tint)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                if currentStreak >= 3 {
                    HStack(spacing: Spacing.xxs) {
                        Image(systemName: "flame.fill")
                            .font(AppFont.scaled(8))
                        Text("\(currentStreak)")
                            .font(AppFont.scaled(11, weight: .semibold))
                    }
                    .foregroundStyle(AppColor.streak)
                }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .background(
                Capsule().fill(isCompleted ? habit.tint.opacity(0.12) : AppColor.surfaceSecondary.opacity(0.7))
            )
            .overlay(
                Capsule().strokeBorder(isCompleted ? habit.tint.opacity(0.4) : AppColor.glassBorder, lineWidth: 0.5)
            )
            .opacity(isEnabled ? 1 : 0.45)
            .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.95))
        .accessibilityLabel(habit.name)
        .accessibilityValue(accessibilityValue)
        .contextMenu {
            if canRemoveOne {
                Button(action: onRemoveOne) {
                    Label("Remove one", systemImage: "minus.circle")
                }
                Button(role: .destructive, action: onReset) {
                    Label("Reset count", systemImage: "arrow.counterclockwise")
                }
            }
        }
        .accessibilityActions {
            if canRemoveOne {
                Button("Remove one", action: onRemoveOne)
            }
        }
        .onChange(of: isCompleted) { _, completed in
            if completed { completionTrigger &+= 1 }
        }
    }

    private var isCountAtTarget: Bool {
        target.map { todayValue >= $0 } ?? false
    }

    private var canRemoveOne: Bool {
        target != nil && todayValue > 0
    }

    /// How far a countable habit is toward its target, for the marker arc.
    private var countProgress: Double {
        guard let target, target > 0 else { return 0 }
        return min(1, Double(todayValue) / Double(target))
    }

    /// The marker's circles are fixed, so its glyphs stop growing at
    /// xxxLarge instead of spilling past the ring.
    private var markerTypeSize: DynamicTypeSize { min(dynamicTypeSize, .xxxLarge) }

    private var marker: some View {
        ZStack {
            Circle()
                .strokeBorder(isCompleted ? habit.tint : habit.tint.opacity(0.45), lineWidth: 1.5)
                .frame(width: 18, height: 18)
            if isCompleted {
                Circle()
                    .fill(habit.tint)
                    .frame(width: 14, height: 14)
                Image(systemName: "checkmark")
                    .font(AppFont.scaled(8, weight: .bold, in: markerTypeSize))
                    .foregroundStyle(AppColor.background)
                    .symbolEffect(.bounce, value: completionTrigger)
            } else {
                if countProgress > 0 {
                    Circle()
                        .trim(from: 0, to: countProgress)
                        .stroke(habit.tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .frame(width: 16.5, height: 16.5)
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: habit.iconSymbol)
                    .font(AppFont.scaled(8, weight: .semibold, in: markerTypeSize))
                    .foregroundStyle(habit.tint)
            }
        }
    }

    private var accessibilityValue: String {
        // The chip also shows a browsed past day, so it names no day.
        var parts = [isCompleted ? String(localized: "completed") : String(localized: "not yet completed")]
        if let target {
            parts.append(String(localized: "\(todayValue) of \(target)"))
        }
        if let weeklyCount, let weeklyTarget {
            parts.append(String(localized: "\(weeklyCount) of \(weeklyTarget) this week"))
        }
        if currentStreak >= 3 {
            parts.append(habit.schedule.countsStreakInWeeks
                ? String(localized: "\(currentStreak) week streak")
                : String(localized: "\(currentStreak) day streak"))
        }
        return parts.joined(separator: ", ")
    }
}
