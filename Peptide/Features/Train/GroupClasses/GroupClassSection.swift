import SwiftUI

/// Weekly group classes on the Train tab: one card with the next class,
/// what to eat around it, and the way to add, edit or skip one. Hidden
/// while a workout runs, like the start buttons above it.
struct GroupClassSection: View {
    /// Called after a class is saved or removed, so "Fresh today" re-reads recovery.
    let onChange: () -> Void

    @Environment(DataStore.self) private var dataStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var sessionService = WorkoutSessionService.shared
    @State private var editing: GroupClass?
    @State private var showsNew = false

    private var classes: [GroupClass] {
        dataStore.profile.trainingPreferences?.groupClasses ?? []
    }

    var body: some View {
        if sessionService.activeSession == nil {
            TimelineView(.everyMinute) { context in
                card(now: context.date)
            }
            .sheet(isPresented: $showsNew) {
                GroupClassEditorSheet(existing: nil) { save($0) }
            }
            .sheet(item: $editing) { groupClass in
                GroupClassEditorSheet(existing: groupClass, onSave: { save($0) }, onDelete: { remove(groupClass) })
            }
        }
    }

    private func card(now: Date) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                if classes.isEmpty {
                    invite
                } else {
                    classList(now: now)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("group-classes")
    }

    private var invite: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Group class")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Add a class you go to every week, like BodyPump. Winday spares the muscles it tires and plans around it.")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            addButton
        }
    }

    private var addButton: some View {
        GlassButton(title: "Add class", icon: "plus", style: .secondary, isFullWidth: true) {
            Haptics.selection()
            showsNew = true
        }
        .accessibilityIdentifier("group-class-add")
    }

    @ViewBuilder
    private func classList(now: Date) -> some View {
        let calendar = Calendar.current
        let next = GroupClassEngine.next(classes, now: now, calendar: calendar)
        Text("Group class")
            .font(AppFont.headline)
            .foregroundStyle(AppColor.textPrimary)
            .accessibilityAddTraits(.isHeader)
        if let next {
            nextRow(next, now: now)
        }
        VStack(spacing: 0) {
            ForEach(classes) { groupClass in
                classRow(groupClass, now: now)
            }
        }
        addButton
    }

    private func nextRow(_ next: GroupClassEngine.Occurrence, now: Date) -> some View {
        let calendar = Calendar.current
        let source = classes.first { $0.id == next.classID }
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Label {
                Text(verbatim: next.name + " · " + next.start.formatted(.dateTime.weekday(.wide).hour().minute()))
            } icon: {
                Image(systemName: next.kind.symbol)
                    .foregroundStyle(AppColor.accentPrimary)
            }
            .font(AppFont.subheadline.weight(.semibold))
            .foregroundStyle(AppColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            Text(note(for: next, now: now))
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let boost = dataStore.groupClassBoost(on: next.start), !next.isSkipped {
                Text("Class day: +\(boost.kcal) kcal and +\(boost.carbsG) g carbs on your targets")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let learned = dataStore.groupClassLearning[next.classID], let minutes = learned.minutes {
                Text("Health says it usually takes about \(minutes) min.")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let source {
                GlassButton(title: next.isSkipped ? "Undo skip" : "Skip this one", icon: next.isSkipped ? "arrow.uturn.backward" : "forward.end", style: .ghost) {
                    Haptics.selection()
                    save(GroupClassEngine.togglingSkip(source, on: next.start, calendar: calendar))
                }
                .accessibilityIdentifier("group-class-skip")
            }
        }
    }

    private func note(for next: GroupClassEngine.Occurrence, now: Date) -> LocalizedStringKey {
        if next.isSkipped { return "Skipped. Winday won't plan around it." }
        return switch GroupClassEngine.fuel(for: next, now: now) {
        case .eatBefore: "Eat a meal with carbs before class."
        case .proteinAfter: "Protein and carbs help you recover after class."
        case nil: "Winday keeps the muscles it tires out of your plan."
        }
    }

    private func classRow(_ groupClass: GroupClass, now: Date) -> some View {
        let attendance = GroupClassEngine.attendance(of: groupClass, now: now, calendar: .current)
        return Button {
            Haptics.selection()
            editing = groupClass
        } label: {
            rowLayout {
                Image(systemName: groupClass.kind.symbol)
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(width: Spacing.minimumHitTarget / 2)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: groupClass.name)
                        .font(AppFont.body)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(verbatim: schedule(groupClass))
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if attendance.scheduled > 0 {
                    Text("Went to \(attendance.went) of \(attendance.scheduled)")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                        .multilineTextAlignment(.trailing)
                }
            }
            .frame(minHeight: Spacing.minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityIdentifier("group-class-row")
    }

    /// Beside each other, stacked at accessibility sizes so the name keeps the width.
    private var rowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
            : AnyLayout(HStackLayout(spacing: Spacing.md))
    }

    private func schedule(_ groupClass: GroupClass) -> String {
        let day = Calendar.current.weekdaySymbols[groupClass.weekday.calendarWeekdayValue - 1]
        let start = Calendar.current.date(
            bySettingHour: groupClass.startMinute / 60, minute: groupClass.startMinute % 60, second: 0, of: Date()
        ) ?? Date()
        return day + " · " + start.formatted(date: .omitted, time: .shortened)
    }

    private func save(_ groupClass: GroupClass) {
        var prefs = dataStore.profile.trainingPreferences ?? TrainingPreferences()
        var list = prefs.groupClasses ?? []
        if let index = list.firstIndex(where: { $0.id == groupClass.id }) {
            list[index] = groupClass
        } else {
            list.append(groupClass)
        }
        prefs.groupClasses = list
        dataStore.updateTrainingPreferences(prefs)
        dataStore.groupClassesDidChange()
        onChange()
    }

    private func remove(_ groupClass: GroupClass) {
        var prefs = dataStore.profile.trainingPreferences ?? TrainingPreferences()
        let list = (prefs.groupClasses ?? []).filter { $0.id != groupClass.id }
        prefs.groupClasses = list.isEmpty ? nil : list
        dataStore.updateTrainingPreferences(prefs)
        dataStore.groupClassesDidChange()
        onChange()
    }
}
