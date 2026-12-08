import SwiftUI

/// Full fasting tracker: preset picker and Start while idle; live ring,
/// adjustable start time, reminder and End while fasting; then the
/// general-information stage guide and the history with streaks.
struct FastingSheet: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(\.dismiss) private var dismiss
    @State private var store = FastingStore.shared
    @State private var plan: FastingProtocol = .sixteen
    @State private var customHours: Double = FastingProtocol.custom.defaultFastingHours
    @State private var remindsAtEnd = false
    @State private var confirmsEarlyEnd = false
    /// When the fast actually ended, if earlier than the tap on End.
    /// Nil follows the clock.
    @State private var endsAt: Date?
    @State private var endedFastID: UUID?
    @State private var showsUndo = false
    @State private var undoID = 0
    @State private var editingFast: FastSession?
    @State private var confirmsDiscard = false
    @State private var pendingDelete: FastSession?

    /// How long after Start a fast can be thrown away as a mis-tap;
    /// after that it ends, or is deleted from the history.
    private static let discardWindow: TimeInterval = 15 * 60

    private var targetHours: Double {
        plan == .custom ? customHours : plan.defaultFastingHours
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    // Only the hero's clock needs a per-second redraw, and
                    // only while a fast runs; the rest would recompute
                    // streaks and rebuild the history every tick.
                    TimelineView(.periodic(from: .now, by: store.active == nil ? 60 : 1)) { context in
                        hero(now: context.date)
                    }
                    if let active = store.active {
                        // Ticks so the picker's "now" bound keeps up while
                        // the sheet stays open.
                        TimelineView(.everyMinute) { context in
                            activeControls(active, now: context.date)
                        }
                    } else {
                        planPicker
                        reminderToggle
                        PrimaryCTAButton(title: "Start fast", icon: "play.fill", action: startFast)
                    }
                    TimelineView(.everyMinute) { context in
                        VStack(alignment: .leading, spacing: Spacing.xl) {
                            stageGuide(now: context.date)
                            history(now: context.date)
                        }
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.vertical, Spacing.lg)
                .readableContentWidth()
            }
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle("Fasting")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear(perform: seedFromHistory)
            // A picked End at belongs to the fast it was picked for, not
            // the next one started, discarded or resumed in this sheet.
            .onChange(of: store.active?.id) { endsAt = nil }
            .overlay(alignment: .top) {
                SyncToast(
                    isShowing: $showsUndo,
                    message: "Fast ended",
                    autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                    action: .init(label: "Undo", perform: undoEnd),
                    presentationID: undoID
                )
                .padding(.top, Spacing.sm)
            }
            .endFastEarlyConfirmation(isPresented: $confirmsEarlyEnd) { endFast() }
            .sheet(item: $editingFast) { fast in
                FastTimesEditor(fast: fast, store: store)
            }
            .confirmationDialog("Discard this fast?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button("Discard fast", role: .destructive, action: discardFast)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It won't appear in your history or count toward your streak.")
            }
            .confirmationDialog(
                "Delete this fast?",
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { fast in
                Button("Delete", role: .destructive) { store.delete(id: fast.id) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("It's removed from your history, average and streaks.")
            }
        }
    }

    // MARK: - Hero

    private func hero(now: Date) -> some View {
        let active = store.active
        let progress = active.map { FastingEngine.progress($0, at: now) } ?? 0
        return VStack(spacing: Spacing.md) {
            MetricRing(
                progress: progress,
                diameter: 200,
                strokeWidth: 16,
                gradient: [AppColor.accentDark, AppColor.accentPrimary, AppColor.accentLight],
                celebrateAtCompletion: true
            ) {
                VStack(spacing: Spacing.xxs) {
                    Text(active == nil ? "Ready" : "Elapsed")
                        .font(AppFont.eyebrow)
                        .textCase(.uppercase)
                        .foregroundStyle(AppColor.textSecondary)
                    let elapsed = active.map { FastingEngine.elapsed($0, at: now) } ?? 0
                    Text(FastingEngine.clock(elapsed))
                        .font(AppFont.statValueSmall)
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textPrimary)
                        // "16:05" would be read as a time of day.
                        .accessibilityLabel(FastingIntentEngine.spokenDuration(elapsed))
                    Text(heroCaption(active, now: now))
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                        .accessibilityLabel(heroCaption(active, now: now, duration: FastingIntentEngine.spokenDuration))
                }
            }
            .accessibilityElement(children: .combine)

            if let active {
                Label(FastingEngine.stage(of: active, at: now).title,
                      systemImage: FastingEngine.stage(of: active, at: now).icon)
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.accentLight)
                // The next milestone is closer than the goal, so it is
                // the one worth counting down to.
                if let next = FastingEngine.stage(of: active, at: now).next,
                   let wait = FastingEngine.timeUntilNextStage(of: active, at: now) {
                    Text("\(next.title) in \(FastingEngine.clock(wait))")
                        .font(AppFont.caption2)
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textSecondary)
                        .accessibilityLabel(Text("\(next.title) in \(FastingIntentEngine.spokenDuration(wait))"))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.sm)
    }

    /// `duration` is the clock on screen and the spoken form for VoiceOver.
    private func heroCaption(
        _ active: FastSession?,
        now: Date,
        duration: (TimeInterval) -> String = FastingEngine.clock
    ) -> String {
        guard let active else {
            return String(localized: "Goal \(Int(targetHours)) h")
        }
        let remaining = FastingEngine.remaining(active, at: now)
        guard remaining > 0 else { return String(localized: "Goal reached") }
        return String(localized: "\(duration(remaining)) to \(Int(active.targetHours)) h")
    }

    // MARK: - Controls

    private var planPicker: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            sectionTitle("Plan")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    ForEach(FastingProtocol.allCases) { option in
                        GlassChip(LocalizedStringKey(option.title), isSelected: plan == option) {
                            plan = option
                        }
                    }
                }
                .padding(.vertical, Spacing.sm)
            }
            if plan == .custom {
                Stepper(value: $customHours, in: FastingEngine.customHoursRange, step: 1) {
                    Text("\(Int(customHours)) h fast")
                        .font(AppFont.body)
                        .foregroundStyle(AppColor.textPrimary)
                }
            } else {
                Text("Fast \(Int(plan.defaultFastingHours)) h, eat within \(24 - Int(plan.defaultFastingHours)) h.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
    }

    private var reminderToggle: some View {
        Toggle(isOn: Binding(
            get: { store.active?.remindsAtEnd ?? remindsAtEnd },
            set: setReminder
        )) {
            Text("Notify me when the fast ends")
                .font(AppFont.body)
                .foregroundStyle(AppColor.textPrimary)
        }
        .tint(AppColor.accentPrimary)
    }

    private func activeControls(_ active: FastSession, now: Date) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            DatePicker(
                "Started",
                selection: Binding(
                    get: { active.startedAt },
                    set: { store.updateStart($0) }
                ),
                // Same bounds `updateStart` clamps to; `min` keeps the
                // range valid if the clock moved back past the last fast.
                in: min(store.earliestStart(now: now), now)...now,
                displayedComponents: [.date, .hourAndMinute]
            )
            .font(AppFont.body)
            .foregroundStyle(AppColor.textPrimary)
            // Remembered to tap End hours after eating: end it then
            // instead, so the fast isn't saved hours too long.
            DatePicker(
                "End at",
                selection: Binding(
                    get: { endsAt ?? now },
                    set: { endsAt = $0 }
                ),
                in: FastingEngine.endRange(of: active, in: store.sessions, now: now),
                displayedComponents: [.date, .hourAndMinute]
            )
            .font(AppFont.body)
            .foregroundStyle(AppColor.textPrimary)
            reminderToggle
            PrimaryCTAButton(title: "End fast", icon: "stop.fill") {
                if FastingEngine.remaining(active, at: endsAt ?? Date()) > 0 {
                    confirmsEarlyEnd = true
                } else {
                    endFast()
                }
            }
            if now.timeIntervalSince(active.startedAt) < Self.discardWindow {
                Button("Discard fast", role: .destructive) { confirmsDiscard = true }
                    .font(AppFont.subheadline)
                    .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
            }
        }
    }

    // MARK: - Stage guide

    private func stageGuide(now: Date) -> some View {
        let current = store.active.map { FastingEngine.stage(of: $0, at: now) }
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            sectionTitle("Stages")
            ForEach(FastingEngine.Stage.allCases) { stage in
                FastingStageRow(stage: stage, isCurrent: stage == current)
            }
            Text("General information, not medical advice. Timing varies from person to person. Talk to a clinician before fasting if you're pregnant, diabetic, have a history of disordered eating, or take medication.")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - History

    private func history(now: Date) -> some View {
        let ended = store.ended
        let frozen = dataStore.profile.streakFreezeDays
        let paused = dataStore.pausedDayKeys
        let current = FastingEngine.currentStreak(
            store.sessions, asOf: now, frozenDayKeys: frozen, pausedDayKeys: paused, calendar: .current
        )
        // A run kept alive by a freeze on yesterday counts that day, so
        // Best never reads lower than the run in progress.
        let best = max(current, FastingEngine.bestStreak(
            store.sessions, frozenDayKeys: frozen, pausedDayKeys: paused, calendar: .current
        ))
        let average = FastingEngine.averageDuration(store.sessions)
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            sectionTitle("History")
            HStack(spacing: Spacing.sm) {
                StatTile(
                    label: "Streak",
                    value: "\(current)"
                )
                StatTile(
                    label: "Best",
                    value: "\(best)"
                )
                StatTile(
                    label: "7-fast avg",
                    value: average.map(FastingEngine.clock) ?? "–",
                    // "16:05" would be read as a time of day.
                    accessibilityLabel: average.map {
                        String(localized: "7-fast average \(FastingIntentEngine.spokenDuration($0))")
                    }
                )
            }
            if ended.isEmpty {
                Text("Finished fasts show up here. A day counts toward your streak when a fast reaches its goal.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            } else {
                ForEach(ended.prefix(20)) { fast in
                    FastHistoryRow(fast: fast, onEdit: { editingFast = fast }) { pendingDelete = fast }
                        .contextMenu {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                pendingDelete = fast
                            }
                        }
                }
            }
        }
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(AppFont.title3)
            .foregroundStyle(AppColor.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Actions

    private func seedFromHistory() {
        let last = store.lastPlan
        plan = last.plan
        customHours = last.hours
        remindsAtEnd = store.sessions.first?.remindsAtEnd ?? false
    }

    private func startFast() {
        store.start(plan: plan, targetHours: targetHours, remindsAtEnd: remindsAtEnd)
        Haptics.impact(.medium)
    }

    private func endFast() {
        guard let id = store.active?.id else { return }
        store.end(at: endsAt ?? Date())
        Haptics.success()
        endedFastID = id
        undoID += 1
        showsUndo = true
    }

    /// Reopens the fast End just closed, as the card's Undo does.
    private func undoEnd() {
        guard let id = endedFastID, store.resume(id: id) else { return }
        Haptics.impact(.light)
    }

    /// A mis-tapped Start leaves no "Ended early" row behind.
    private func discardFast() {
        guard let active = store.active else { return }
        store.delete(id: active.id)
        Haptics.impact(.light)
    }

    private func setReminder(_ enabled: Bool) {
        if store.active != nil {
            store.setReminder(enabled)
        } else {
            remindsAtEnd = enabled
        }
        guard enabled else { return }
        Task { _ = await NotificationService.shared.requestAuthorization() }
    }
}

private struct FastingStageRow: View {
    let stage: FastingEngine.Stage
    let isCurrent: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: stage.icon)
                .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(isCurrent ? AppColor.accentLight : AppColor.textSecondary)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack {
                    Text(stage.title)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Spacer(minLength: 0)
                    Text("\(Int(stage.startHour)) h+")
                        .font(AppFont.caption2)
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textSecondary)
                }
                Text(stage.detail)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Spacing.md)
        .insetRowBackground(
            cornerRadius: Spacing.smallCornerRadius,
            border: isCurrent ? AppColor.accentPrimary : AppColor.glassBorder
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// Start and end of a finished fast, for one ended hours after the user
/// ate. The pickers hold the bounds `FastingStore.updateEnded` clamps to,
/// so history never overlaps or runs into the future.
private struct FastTimesEditor: View {
    @Environment(\.dismiss) private var dismiss
    let fast: FastSession
    let store: FastingStore
    @State private var startedAt: Date
    @State private var endedAt: Date

    init(fast: FastSession, store: FastingStore) {
        self.fast = fast
        self.store = store
        _startedAt = State(initialValue: fast.startedAt)
        _endedAt = State(initialValue: fast.endedAt ?? fast.startedAt)
    }

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
                pickers(now: context.date)
            }
            .padding(Spacing.screenPadding)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle("Edit fast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func pickers(now: Date) -> some View {
        let earliest = FastingEngine.startRange(of: fast, in: store.sessions, now: now).lowerBound
        let latest = FastingEngine.endRange(of: fast, in: store.sessions, now: now).upperBound
        return VStack(alignment: .leading, spacing: Spacing.md) {
            DatePicker(
                "Started",
                selection: $startedAt,
                in: min(earliest, endedAt)...endedAt,
                displayedComponents: [.date, .hourAndMinute]
            )
            DatePicker(
                "Ended",
                selection: $endedAt,
                in: startedAt...max(startedAt, latest),
                displayedComponents: [.date, .hourAndMinute]
            )
            Text("Fasted \(fastedLength)")
                .font(AppFont.caption2)
                .monospacedDigit()
                .foregroundStyle(AppColor.textSecondary)
        }
        .font(AppFont.body)
        .foregroundStyle(AppColor.textPrimary)
    }

    /// "16 hr, 5 min", not "16:05": under two time pickers a clock reads
    /// as a time of day.
    private var fastedLength: String {
        Duration.seconds(Int(max(0, endedAt.timeIntervalSince(startedAt))) / 60 * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    private func save() {
        store.updateEnded(id: fast.id, startedAt: startedAt, endedAt: endedAt)
        Haptics.success()
        dismiss()
    }
}

private struct FastHistoryRow: View {
    let fast: FastSession
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Button(action: onEdit) { summary }
                .buttonStyle(ScalePressStyle(pressedScale: 0.98))
                .accessibilityHint("Edits when the fast started and ended")
            Menu {
                Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis")
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
                    .minimumHitArea()
            }
            .accessibilityLabel("More options")
        }
        .padding(Spacing.md)
        .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
    }

    private var summary: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: FastingEngine.metGoal(fast) ? "checkmark.circle.fill" : "circle.dashed")
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(FastingEngine.metGoal(fast) ? AppColor.success : AppColor.textTertiary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(fast.startedAt, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                Text("\(fast.plan.title) · goal \(Int(fast.targetHours)) h")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
            Spacer(minLength: 0)
            let fasted = FastingEngine.elapsed(fast, at: fast.endedAt ?? fast.startedAt)
            Text(FastingEngine.clock(fasted))
                .font(AppFont.headline)
                .monospacedDigit()
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityLabel(FastingIntentEngine.spokenDuration(fasted))
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(FastingEngine.metGoal(fast) ? "Goal reached" : "Ended early")
    }
}
