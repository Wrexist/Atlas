import SwiftUI

/// The last tap on a countable habit ("Water 3/8"), or a "Not today",
/// kept so a toast can take it back. A yes/no habit's tick needs none: a
/// second tap un-ticks it.
struct HabitTapUndo: Equatable {
    let habitID: UUID
    let day: Date
    let name: String
    /// The count before the tap, which Undo puts back.
    let previous: Int
    let current: Int
    let target: Int
    /// The day was let go with "Not today"; Undo brings it back.
    var isSkip = false

    /// Records `tap` on `habit`, or nil when the tap changed nothing
    /// worth a toast.
    @MainActor
    static func record(_ habit: Habit, on day: Date, in store: DataStore, tap: () -> Void) -> HabitTapUndo? {
        guard habit.isCountable else {
            tap()
            return nil
        }
        let previous = store.habitCount(habitId: habit.id, on: day)
        // The day's own target, read before the tap: a reset deletes the
        // entry that carries it, and a day logged under an older goal
        // keeps that goal through Undo.
        let target = HabitsService.summary(for: habit, entries: store.profile.habitEntries, on: day).todayTarget
        tap()
        let current = store.habitCount(habitId: habit.id, on: day)
        guard current != previous else { return nil }
        // Callers pass a fresh Date() per tap; the day is what groups a run.
        return HabitTapUndo(habitID: habit.id, day: Calendar.current.startOfDay(for: day), name: habit.name,
                            previous: previous, current: current, target: target)
    }

    /// Lets `habit` go for `day` with "Not today", or nil when the
    /// engine refused it.
    @MainActor
    static func recordSkip(_ habit: Habit, on day: Date, in store: DataStore) -> HabitTapUndo? {
        let previous = store.habitCount(habitId: habit.id, on: day)
        let target = HabitsService.summary(for: habit, entries: store.profile.habitEntries, on: day).todayTarget
        guard store.skipHabit(habitId: habit.id, on: day) else { return nil }
        return HabitTapUndo(habitID: habit.id, day: Calendar.current.startOfDay(for: day), name: habit.name,
                            previous: previous, current: 0, target: target, isSkip: true)
    }
}

/// "Water 3/8 · Undo" after each countable habit tap that `lastTap`
/// reports. A view of its own so Today can stack it with its other toasts.
struct HabitTapUndoToast: View {
    @Binding var lastTap: HabitTapUndo?
    @Environment(DataStore.self) private var dataStore
    @State private var isShowing = false
    @State private var presentationID = 0
    @State private var shown: HabitTapUndo?

    var body: some View {
        SyncToast(
            isShowing: $isShowing,
            message: message,
            spokenMessage: spokenMessage,
            autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
            action: .init(label: "Undo", perform: undo),
            presentationID: presentationID
        )
        .onChange(of: lastTap) { _, tap in
                guard let tap else { return }
                // A run of taps on the same habit undoes back to before
                // the first, so three over-taps take one Undo.
                if isShowing, let shown, shown.habitID == tap.habitID, shown.day == tap.day {
                    self.shown = HabitTapUndo(habitID: tap.habitID, day: tap.day, name: tap.name,
                                              previous: shown.previous, current: tap.current, target: tap.target,
                                              isSkip: tap.isSkip)
                } else {
                    shown = tap
                }
                presentationID += 1
                isShowing = true
                lastTap = nil
            }
    }

    private var message: LocalizedStringResource {
        guard let shown else { return "" }
        if shown.isSkip {
            return LocalizedStringResource(
                "Not today: \(shown.name)",
                comment: "Toast after letting a habit go for today without breaking its streak, e.g. “Not today: Stretch”."
            )
        }
        return LocalizedStringResource(
            "\(shown.name) \(shown.current)/\(shown.target)",
            comment: "Toast after tapping a countable habit. Habit name, then today's count over its target, e.g. “Water 3/8”."
        )
    }

    /// "Water, 3 of 8": the chip's wording, which VoiceOver reads as a count.
    private var spokenMessage: LocalizedStringResource {
        guard let shown else { return "" }
        if shown.isSkip {
            return LocalizedStringResource(
                "Not today: \(shown.name)",
                comment: "Toast after letting a habit go for today without breaking its streak, e.g. “Not today: Stretch”."
            )
        }
        return LocalizedStringResource(
            "\(shown.name), \(shown.current) of \(shown.target)",
            comment: "VoiceOver for the toast after tapping a countable habit. Habit name, then today's count and its target, e.g. “Water, 3 of 8”."
        )
    }

    private func undo() {
        guard let shown else { return }
        // Undo puts back a state the user already had; a day that was done
        // before the slip must not replay its completion celebration.
        dataStore.setHabitEntry(
            habitId: shown.habitID, date: shown.day, value: shown.previous, target: shown.target, celebrates: false
        )
        Haptics.impact(.light)
    }
}

extension View {
    /// Shows "Water 3/8 · Undo" over this view after each countable
    /// habit tap that `lastTap` reports.
    func habitTapUndoToast(_ lastTap: Binding<HabitTapUndo?>) -> some View {
        overlay(alignment: .top) {
            HabitTapUndoToast(lastTap: lastTap)
                .padding(.top, Spacing.sm)
        }
    }
}
