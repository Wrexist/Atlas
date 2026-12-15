import SwiftUI

/// The template library: everyday habits and chores in five groups, two
/// tiles a row. A habit without a reminder is added in one tap, with an
/// Undo toast; anything with a reminder opens the editor filled in, so
/// the reminder is seen and saved by the user rather than switched on
/// behind their back. A tile already on the user's lists shows a check.
struct TemplateGallerySheet: View {
    let work: WorkSchedule?
    /// Tonight's "Before bed" for a reminder's editor.
    let beforeBed: Date?

    @Environment(DataStore.self) private var dataStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var opened: Draft?
    @State private var lastAdded: Habit?
    @State private var showingUndo = false
    @State private var undoID = 0

    /// A template opened in its editor.
    enum Draft: Identifiable {
        case habit(Habit)
        case reminder(LifeReminder)

        var id: UUID {
            switch self {
            case .habit(let habit): return habit.id
            case .reminder(let reminder): return reminder.id
            }
        }
    }

    var body: some View {
        let taken = HabitCatalogTemplate.takenNames(habits: dataStore.activeHabits, reminders: dataStore.openLifeReminders)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    nudge
                        .staggeredAppear(index: 0)
                    ForEach(Array(HabitCatalogTemplate.Group.allCases.enumerated()), id: \.element.id) { index, group in
                        section(group, taken: taken)
                            .staggeredAppear(index: index + 1)
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.xxxl)
                .readableContentWidth()
            }
            .background(AppColor.background.ignoresSafeArea())
            .overlay(alignment: .top) { undoToast }
            .navigationTitle("Templates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $opened) { draft in
                Group {
                    switch draft {
                    case .habit(let habit):
                        HabitEditSheet(editing: nil, draft: habit, work: work) { saved in
                            dataStore.addHabit(saved)
                            askForAlerts()
                        }
                    case .reminder(let reminder):
                        LifeReminderEditSheet(editing: nil, draft: reminder, beforeBed: beforeBed) { saved in
                            dataStore.addLifeReminder(saved)
                            askForAlerts()
                        }
                    }
                }
                .liquidGlassPresentation()
            }
        }
    }

    // MARK: - Header

    /// Picking many at once is the usual way a fresh start fizzles, so
    /// the library says how many to begin with.
    private var nudge: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Image(systemName: "leaf")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.accentInkOnWash)
                .accessibilityHidden(true)
            Text("Start with 3 to 5. You can add more later.")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Groups

    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: Spacing.sm, alignment: .top), count: count)
    }

    private func section(_ group: HabitCatalogTemplate.Group, taken: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label {
                Text(group.title)
            } icon: {
                Image(systemName: group.icon)
                    .accessibilityHidden(true)
            }
            .font(AppFont.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(AppColor.textSecondary)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("template-group-\(group.id)")

            LazyVGrid(columns: columns, spacing: Spacing.sm) {
                ForEach(HabitTemplateCatalog.templates(in: group)) { template in
                    tile(template, isAdded: template.isAdded(among: taken))
                }
            }
        }
    }

    private func tile(_ template: HabitCatalogTemplate, isAdded: Bool) -> some View {
        Button {
            pick(template)
        } label: {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(alignment: .top) {
                    MilestoneArtwork(
                        symbol: template.iconSymbol,
                        tint: HabitTintCatalog.color(for: template.tintHex),
                        size: 32,
                        style: .symbol,
                        playsOnArrival: false
                    )
                    Spacer(minLength: 0)
                    Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle.fill")
                        .font(AppFont.scaled(20, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                        .foregroundStyle(isAdded ? AppColor.success : AppColor.accentPrimary)
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(template.title)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    HStack(spacing: Spacing.xxs) {
                        if template.opensEditor {
                            Image(systemName: "bell")
                                .font(AppFont.scaled(11, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        Text(template.summary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    }
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                }
                .multilineTextAlignment(.leading)
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
            .opacity(isAdded ? 0.6 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.cardPress)
        .disabled(isAdded)
        .appAnimation(AppAnimation.springSnappy, value: isAdded)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isAdded ? Text("Already added") : Text(verbatim: ""))
        .accessibilityHint(isAdded ? Text(verbatim: "") : template.opensEditor ? Text("Opens it to check the reminder") : Text("Adds it to your habits"))
        .accessibilityIdentifier("template-\(template.id)")
    }

    // MARK: - Actions

    private func pick(_ template: HabitCatalogTemplate) {
        if let reminder = template.makeReminder(now: Date()) {
            Haptics.selection()
            opened = .reminder(reminder)
            return
        }
        guard let habit = template.makeHabit() else { return }
        if template.opensEditor {
            Haptics.selection()
            opened = .habit(habit)
            return
        }
        Haptics.success()
        AppAnimation.with(AppAnimation.springSnappy) {
            dataStore.addHabit(habit)
        }
        lastAdded = habit
        undoID += 1
        showingUndo = true
    }

    /// The system asks about notifications once a reminder is saved, and
    /// the plan is made again when it is allowed, or the new reminder
    /// would wait for the next launch.
    private func askForAlerts() {
        guard !ScreenshotMode.shared.isEnabled else { return }
        Task {
            if await NotificationService.shared.requestAuthorization() {
                await dataStore.rescheduleHabitReminders()
            }
        }
    }

    /// "Added: Make the bed · Undo", which takes the habit off again.
    private var undoToast: some View {
        SyncToast(
            isShowing: $showingUndo,
            message: LocalizedStringResource("Added: \(lastAdded?.name ?? "")"),
            autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
            action: .init(label: "Undo") {
                guard let added = lastAdded else { return }
                Haptics.impact(.light)
                AppAnimation.with(AppAnimation.springSnappy) {
                    dataStore.deleteHabit(id: added.id)
                }
                lastAdded = nil
            },
            presentationID: undoID
        )
        .padding(.top, Spacing.sm)
    }
}
