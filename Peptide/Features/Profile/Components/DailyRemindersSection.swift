import SwiftUI
import UserNotifications

/// Settings → Reminders. One row per daily nudge (weigh-in, the three
/// meals, training days), each with its own time. Turning the first one
/// on asks for notification permission; every change re-plans the
/// pending requests through `DailyReminderScheduler`.
struct DailyRemindersSection: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = DailyReminderSettings.defaults(training: nil)
    @State private var permissionDenied = false
    @AppStorage(NowWidgetDoneEngine.settingKey) private var widgetDoneButton = true
    @AppStorage(NotificationUrgency.quietSettingKey) private var quietCanWait = true
    @AppStorage(NowInputEngine.routinesSettingKey) private var routinesInNow = true
    @AppStorage(WelcomeBackEngine.enabledKey) private var welcomeBack = true
    @AppStorage(LabRetestReminderScheduler.enabledKey) private var nextBloodTest = true

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Each one stays quiet on days you've already logged it.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)

                if permissionDenied {
                    NotificationsDeniedRow()
                }

                ForEach(Array(DailyReminderKind.allCases.enumerated()), id: \.element) { index, kind in
                    if index > 0 {
                        Divider().overlay(AppColor.glassBorder)
                    }
                    DailyReminderRow(
                        kind: kind,
                        subtitle: subtitle(for: kind),
                        slot: binding(for: kind)
                    )
                    if kind == .workout && settings.slot(.workout).isEnabled {
                        trainingDayPicker
                    }
                }

                Divider().overlay(AppColor.glassBorder)

                PauseRemindersRow()
                SettingsToggleRow(
                    icon: "arrow.uturn.backward.circle",
                    title: "Offer to pause missed days",
                    subtitle: "After two or more days away, Today offers to count them as paused",
                    isOn: $welcomeBack
                )
                DailyCapRow(cap: dailyCap)

                SettingsToggleRow(
                    icon: "bell.slash",
                    title: "Quiet notifications for things that can wait",
                    subtitle: "Fridge dates and the weekly recap arrive silently. This switch never quiets medication.",
                    isOn: $quietCanWait
                )
                .onChange(of: quietCanWait) {
                    Task { await replanQuietReminders() }
                }

                // Only means something once a lab value is logged.
                if !dataStore.profile.labHistory.isEmpty {
                    SettingsToggleRow(
                        icon: "drop",
                        title: "Next blood test",
                        subtitle: "Show the due date in Labs and remind you a week before",
                        isOn: $nextBloodTest
                    )
                    .onChange(of: nextBloodTest) {
                        Task { await LabRetestReminderScheduler.reconcile(dataStore: dataStore) }
                    }
                }

                Divider().overlay(AppColor.glassBorder)

                // The widget's Done does what a reminder's action does,
                // from the Lock Screen, so it sits with them.
                SettingsToggleRow(
                    icon: "checkmark.circle",
                    title: "Done button in the widget",
                    subtitle: "Log a meal, water or a dose from the Now widget",
                    isOn: $widgetDoneButton
                )
                .onChange(of: widgetDoneButton) {
                    NowWidgetPublisher.shared.refresh(from: dataStore)
                }

                SettingsToggleRow(
                    icon: "checklist",
                    title: "Habits and supplements in Now",
                    subtitle: "Show one in Now when its time comes, after meals and doses",
                    isOn: $routinesInNow
                )
                // Today's Now card and the widget plan by it, as by the
                // reminder times.
                .onChange(of: routinesInNow) {
                    NotificationCenter.default.post(name: .dailyRemindersDidChange, object: nil)
                }

                // Every notification switch lives in this one card; protocol
                // reminders only mean something to someone running one.
                if !dataStore.activeProtocols.isEmpty {
                    Divider().overlay(AppColor.glassBorder)

                    ProtocolRemindersRow()
                }
            }
        }
        .task {
            settings = DailyReminderSettings.load(training: dataStore.profile.trainingPreferences)
        }
        // A restore from backup rewrites the stored reminders while this
        // card stays mounted under the sheet; without a reload the next
        // toggle would save the stale switches and times over them.
        .onReceive(NotificationCenter.default.publisher(for: .dailyRemindersDidChange)) { _ in
            settings = DailyReminderSettings.load(training: dataStore.profile.trainingPreferences)
        }
        .task(id: scenePhase) {
            // Re-checked on return from iOS Settings, so the banner clears
            // as soon as the user grants notifications there.
            guard scenePhase == .active else { return }
            permissionDenied = await NotificationService.shared.checkAuthorization() == .denied
        }
    }

    private func subtitle(for kind: DailyReminderKind) -> LocalizedStringKey {
        switch kind {
        case .weighIn:
            "Log your weight from the notification"
        case .breakfast, .lunch, .dinner:
            "Scan it, or repeat yesterday's in one tap"
        case .workout:
            trainingDaysSubtitle
        }
    }

    private var trainingDaysSubtitle: LocalizedStringKey {
        let days = dataStore.profile.trainingPreferences?.preferredDays ?? []
        guard !days.isEmpty else {
            return settings.slot(.workout).isEnabled ? "Every day — pick your training days below" : "Every day"
        }
        let names = Weekday.allCases.filter(days.contains).map(\.shortName).joined(separator: " · ")
        return "\(names)"
    }

    /// The training days the reminder fires on, and the ones Today counts
    /// as training days. Picking more days than the weekly count raises
    /// it, as in onboarding.
    private var trainingDayPicker: some View {
        let days = dataStore.profile.trainingPreferences?.preferredDays ?? []
        return FlowLayout(spacing: Spacing.chipSpacing) {
            ForEach(Weekday.allCases) { day in
                GlassChip("\(day.shortName)", style: .prominent, isSelected: days.contains(day)) {
                    toggleTrainingDay(day)
                }
                // "Tue" and "Thu" are close spoken; say the day.
                .accessibilityLabel(Calendar.current.weekdaySymbols[day.calendarWeekdayValue - 1])
            }
        }
        .padding(.leading, settingsIconColumnWidth + Spacing.md)
        .transition(.opacity)
    }

    private func toggleTrainingDay(_ day: Weekday) {
        var preferences = dataStore.profile.trainingPreferences ?? TrainingPreferences()
        let toggled = OnboardingPlanEngine.togglingPreferredDay(
            day,
            in: preferences.preferredDays,
            daysPerWeek: preferences.daysPerWeek
        )
        preferences.preferredDays = toggled.days
        preferences.daysPerWeek = toggled.daysPerWeek
        dataStore.updateTrainingPreferences(preferences)
        Task { await DailyReminderScheduler.reconcile(dataStore: dataStore) }
    }

    /// Re-plans the pending reminders that can wait, so the switch holds
    /// for ones already scheduled, the fasting nudge included. The pause
    /// notice is left alone: a re-plan would also clear one already
    /// delivered.
    private func replanQuietReminders() async {
        await FridgeStore.shared.reconcileReminders()
        await WeeklySummaryNotificationScheduler.reconcile(dataStore: dataStore, isPro: StoreService.shared.isProUser)
        FastingStore.shared.syncReminder()
        await LabRetestReminderScheduler.reconcile(dataStore: dataStore)
    }

    /// Re-plans supplements and habits, the reminders the cap moves.
    private var dailyCap: Binding<Int?> {
        Binding(
            get: { settings.dailyCap },
            set: { cap in
                settings.dailyCap = cap
                settings.save()
                Task { @MainActor in
                    await DailyReminderScheduler.reconcile(dataStore: dataStore)
                    await dataStore.rescheduleHabitReminders()
                }
            }
        )
    }

    private func binding(for kind: DailyReminderKind) -> Binding<DailyReminderSettings.Slot> {
        Binding(
            get: { settings.slot(kind) },
            set: { newSlot in
                let turnedOn = newSlot.isEnabled && !settings.slot(kind).isEnabled
                settings.slots[kind] = newSlot
                settings.save()
                Task { @MainActor in
                    if turnedOn {
                        permissionDenied = !(await NotificationService.shared.requestAuthorization())
                        // A denied permission means this reminder can't
                        // fire, so the toggle shouldn't claim it's on.
                        if permissionDenied {
                            settings.slots[kind]?.isEnabled = false
                            settings.save()
                        }
                    }
                    await DailyReminderScheduler.reconcile(dataStore: dataStore)
                    // Habits near a meal or weigh-in reminder ring with it.
                    await dataStore.rescheduleHabitReminders()
                }
            }
        )
    }
}

private struct DailyReminderRow: View {
    let kind: DailyReminderKind
    let subtitle: LocalizedStringKey
    @Binding var slot: DailyReminderSettings.Slot
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            // At accessibility sizes the compact time picker and the
            // switch leave the title a sliver, so the picker drops to its
            // own line under the title.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    HStack(spacing: Spacing.md) {
                        icon
                        titles
                        Spacer(minLength: Spacing.sm)
                        toggle
                    }
                    if slot.isEnabled {
                        timePicker
                            .padding(.leading, settingsIconColumnWidth + Spacing.md)
                    }
                }
            } else {
                HStack(spacing: Spacing.md) {
                    icon
                    titles
                    Spacer(minLength: Spacing.sm)
                    if slot.isEnabled { timePicker }
                    toggle
                }
            }
        }
        .appAnimation(AppAnimation.quick, value: slot.isEnabled)
    }

    private var icon: some View {
        Image(systemName: kind.systemImage)
            .font(AppFont.scaled(13))
            .foregroundStyle(AppColor.textSecondary)
            .frame(width: settingsIconColumnWidth)
            .accessibilityHidden(true)
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(kind.displayName)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textPrimary)
            Text(subtitle)
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var timePicker: some View {
        DatePicker(selection: time, displayedComponents: .hourAndMinute) {
            Text("\(kind.displayName) reminder time")
        }
        .labelsHidden()
        .transition(.opacity)
    }

    private var toggle: some View {
        Toggle(isOn: enabled) {
            Text("\(kind.displayName) reminder")
        }
        .labelsHidden()
        .tint(AppColor.accentPrimary)
    }

    private var enabled: Binding<Bool> {
        Binding(
            get: { slot.isEnabled },
            set: { slot.isEnabled = $0 }
        )
    }

    private var time: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: slot.hour, minute: slot.minute, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                slot.hour = parts.hour ?? slot.hour
                slot.minute = parts.minute ?? slot.minute
            }
        )
    }
}

/// Pause for sickness, travel or time off. While one runs, the calm
/// "Paused, back on …" line ends it in one tap.
private struct PauseRemindersRow: View {
    @Environment(DataStore.self) private var dataStore
    @State private var showsSheet = false

    var body: some View {
        Group {
            if let pause = dataStore.activePause {
                PauseStatusLine(pause: pause) { dataStore.endPause() }
            } else {
                Button { showsSheet = true } label: {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: "pause.circle")
                            .font(AppFont.scaled(13))
                            .foregroundStyle(AppColor.textSecondary)
                            .frame(width: settingsIconColumnWidth)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Pause")
                                .font(AppFont.subheadline)
                                .foregroundStyle(AppColor.textPrimary)
                            Text("Sick, injured, travelling or off: reminders rest, doses keep ringing")
                                .font(AppFont.caption2)
                                .foregroundStyle(AppColor.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: Spacing.sm)
                        Image(systemName: "chevron.right")
                            .font(AppFont.scaled(13, weight: .semibold))
                            .foregroundStyle(AppColor.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: Spacing.minimumHitTarget)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings-pause")
            }
        }
        .sheet(isPresented: $showsSheet) { RoutinePauseSheet() }
    }
}

/// The shared daily cap (see `ReminderBudgetEngine`): off, or how many
/// moments a day may ring. Medication is never counted.
private struct DailyCapRow: View {
    @Binding var cap: Int?

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "bell.badge")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: settingsIconColumnWidth)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Max reminders per day")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                Text("Medication and fasting alerts don't count. Evenings from 17:00 ring at most 3 times, or half the limit, though meals, workouts, weigh-ins, bedtime and your own reminders always ring. The day's close joins bedtime when that's near. Past the limit, the close, supplements and habits ring with another reminder, food alerts ring later when they can and the energy dip alert stays quiet.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: Spacing.sm)

            Picker("Max reminders per day", selection: $cap) {
                Text("Off").tag(Int?.none)
                ForEach(ReminderBudgetEngine.capChoices, id: \.self) { choice in
                    Text(verbatim: "\(choice)").tag(Int?.some(choice))
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .tint(AppColor.accentPrimary)
        }
    }
}

/// Shown wherever a reminder toggle needs notification permission the
/// user has denied: iOS won't ask twice, so Settings is the only route.
/// Shared with `ProtocolRemindersRow`.
struct NotificationsDeniedRow: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(AppFont.scaled(11))
                    .foregroundStyle(AppColor.warning)
                Text("Notifications are off for Winday. Turn them on in Settings.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
            }
            .frame(minHeight: Spacing.minimumHitTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens Settings")
    }
}

#Preview {
    ZStack {
        AppColor.background.ignoresSafeArea()
        DailyRemindersSection()
            .padding(Spacing.screenPadding)
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
