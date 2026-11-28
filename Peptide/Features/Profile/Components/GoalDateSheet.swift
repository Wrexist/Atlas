import SwiftUI

/// Sets, moves or clears the goal date behind Today's countdown. Opened
/// from the Profile goals card and from the countdown itself, so "Set a
/// new goal date" always has somewhere to go.
struct GoalDateSheet: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(\.dismiss) private var dismiss
    @State private var date = OnboardingPlanEngine.defaultGoalDate()

    /// A goal needs some runway; today or the past would read as reached.
    private var earliest: Date {
        Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }

    var body: some View {
        NavigationStack {
            // Scrolls so the calendar and Clear stay reachable at large
            // Dynamic Type sizes.
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("Pick the day you're working toward. Today counts down to it.")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    DatePicker("Goal date", selection: $date, in: earliest..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .tint(AppColor.accentPrimary)

                    if dataStore.profile.goalDate != nil {
                        GlassButton(title: "Clear goal date", icon: "xmark.circle", style: .destructive, isFullWidth: true) {
                            Haptics.impact(.soft)
                            dataStore.setGoalDate(nil)
                            dismiss()
                        }
                    }
                }
                .padding(Spacing.screenPadding)
            }
            .navigationTitle("Goal date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(AppColor.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Haptics.success()
                        dataStore.setGoalDate(date)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            if let saved = dataStore.profile.goalDate, saved >= earliest { date = saved }
        }
    }
}
