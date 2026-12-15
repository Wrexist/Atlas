import SwiftUI

struct ProtocolDetailView: View {
    let protocol_: PeptideProtocol
    @Environment(DataStore.self) private var dataStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showDeleteConfirmation = false
    @State private var showCompleteConfirmation = false
    @State private var showRestartConfirmation = false
    @State private var showEditSheet = false
    @State private var showShareCard = false
    @State private var showPaywall = false
    @State private var schedulingPeptide: Peptide?
    @State private var editingEntry: ProtocolEntry?
    @State private var pendingUnlog: ProtocolEntry?
    @State private var remindsAgain = false

    private var liveProtocol: PeptideProtocol {
        dataStore.protocols.first { $0.id == protocol_.id } ?? protocol_
    }

    private var recentEntries: [ProtocolEntry] {
        Array(dataStore.entriesFor(protocolId: protocol_.id).prefix(10))
    }

    /// Adherence over the last 14 days (rounded percent). `entriesFor`
    /// uses `startOfDay(of: today - days)` as the cutoff, so passing 13
    /// covers the same inclusive window (13 prior days + today).
    private var adherencePercent: Int? {
        let entries = dataStore.entriesFor(protocolId: protocol_.id, days: 13)
        guard let ratio = liveProtocol.adherence(entries: entries, days: 14) else { return nil }
        return Int((ratio * 100).rounded())
    }

    /// Phase status while an active protocol sits in its wash-out.
    private var activeWashout: CyclePhaseEngine.Status? {
        guard liveProtocol.status == .active, liveProtocol.washoutWeeks > 0 else { return nil }
        let status = CyclePhaseEngine.status(for: liveProtocol)
        guard case .washout = status.phase else { return nil }
        return status
    }

    /// Saved per protocol on this device; re-plans the dose reminders so
    /// the second ring is added or withdrawn right away.
    private var remindsAgainBinding: Binding<Bool> {
        Binding(
            get: { remindsAgain },
            set: { isOn in
                remindsAgain = isOn
                DoseFollowUpEngine.setEnabled(isOn, for: protocol_.id)
                dataStore.rescheduleNotificationsIfEnabled()
            }
        )
    }

    /// Week and days-left only mean something during an active on-cycle;
    /// a wash-out counts down to the next cycle, and a paused or completed
    /// protocol shows what was logged instead.
    private var statsRow: some View {
        HStack(spacing: Spacing.lg) {
            if let washout = activeWashout {
                MiniStat(value: CyclePhaseEngine.labels(for: washout).title, label: String(localized: "Current"))
                MiniStat(
                    value: "\(CyclePhaseEngine.daysUntilPhaseEnd(washout))",
                    label: String(localized: "To next cycle")
                )
            } else if let outside = CyclePhaseEngine.outsideCycleStatus(for: liveProtocol) {
                outsideCycleStats(outside)
            } else if liveProtocol.status == .active {
                // Once a user rolls into their second cycle the bare
                // "Week 2" loses the cycle context; prefix with "C2 ·"
                // so they read both (audit Library P2.14).
                let weekLabel: String = liveProtocol.cycleNumber > 1
                    ? String(localized: "C\(liveProtocol.cycleNumber) · W\(liveProtocol.weekNumber)", comment: "Protocol detail — abbreviation for 'Cycle N · Week M' when the user is on their second or later cycle")
                    : String(localized: "Week \(liveProtocol.weekNumber)", comment: "Protocol detail — first-cycle week label")
                MiniStat(value: weekLabel, label: String(localized: "Current"))
                MiniStat(value: "\(liveProtocol.daysRemaining)", label: String(localized: "Days left"))
            } else {
                MiniStat(value: "\(dosesLogged)", label: String(localized: "Doses logged"))
            }
            if let adherencePercent {
                MiniStat(value: "\(adherencePercent)%", label: String(localized: "Adherence"))
            } else {
                MiniStat(value: "\(liveProtocol.peptides.count)", label: String(localized: "Peptides"))
            }
        }
    }

    /// Before the start date the count that matters is days to go; past
    /// the end of the cycle, what was logged.
    @ViewBuilder
    private func outsideCycleStats(_ status: CyclePhaseEngine.Status) -> some View {
        switch status.phase {
        case .upcoming(let days):
            MiniStat(value: "\(days)", label: String(localized: "Days to start"))
        case .completed, .onCycle, .washout:
            MiniStat(value: CyclePhaseEngine.labels(for: status).title, label: String(localized: "Current"))
            MiniStat(value: "\(dosesLogged)", label: String(localized: "Doses logged"))
        }
    }

    private var dosesLogged: Int {
        dataStore.entries.filter { $0.protocolId == protocol_.id && $0.completed }.count
    }

    private var customScheduleCount: Int {
        liveProtocol.peptideSchedules.count
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.lg) {
                // Header
                GlassCard(tinted: true) {
                    VStack(spacing: Spacing.lg) {
                        HStack {
                            VStack(alignment: .leading, spacing: Spacing.xs) {
                                Text(liveProtocol.name)
                                    .font(AppFont.title)
                                    .foregroundStyle(AppColor.textPrimary)

                                Text("\(liveProtocol.cycleLengthWeeks)-week cycle")
                                    .font(AppFont.subheadline)
                                    .foregroundStyle(AppColor.textSecondary)
                            }
                            Spacer()

                            StatusBadge(status: liveProtocol.status)
                        }

                        if liveProtocol.status == .active {
                            // One progress bar: the phase card covers
                            // wash-out cycles, the plain bar the rest.
                            if liveProtocol.washoutWeeks > 0 {
                                CyclePhaseCard(status: CyclePhaseEngine.status(for: liveProtocol))
                            } else {
                                CycleProgressBar(protocol_: liveProtocol)
                            }
                        }

                        statsRow
                    }
                }
                .sectionAppear(index: 0)

                // Status actions. Side by side when they fit, stacked at
                // accessibility text sizes rather than truncating.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.md) { protocolActions }
                    VStack(spacing: Spacing.sm) { protocolActions }
                }
                .sectionAppear(index: 1)

                // Logging a pending dose is what this screen is opened for
                // most, so the logs sit right under the status actions
                // rather than below the configuration cards.
                recentLogsCard
                    .sectionAppear(index: 2)

                // Peptides in protocol — tap row to edit schedule, tap info icon to view details.
                GlassCard {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        // The hint drops under the title when the row can't
                        // hold both — Swedish ran it into an ellipsis.
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                                peptidesTitle
                                Spacer()
                                editScheduleHint
                            }
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                peptidesTitle
                                editScheduleHint
                            }
                        }

                        let peptides = liveProtocol.peptides
                        ForEach(Array(peptides.enumerated()), id: \.element.id) { index, peptide in
                            peptideRow(peptide, in: liveProtocol)
                            if index < peptides.count - 1 {
                                Rectangle().fill(AppColor.glassBorder).frame(height: 0.5)
                            }
                        }
                    }
                }
                .sectionAppear(index: 3)

                // Schedule
                GlassCard {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        Label("Schedule", systemImage: "calendar")
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)

                        scheduleDetailRow(
                            label: liveProtocol.schedule.isInterval ? String(localized: "Cadence") : String(localized: "Days"),
                            value: liveProtocol.schedule.daysDescription
                        )

                        Rectangle().fill(AppColor.glassBorder).frame(height: 0.5)

                        scheduleDetailRow(label: String(localized: "Times/day"), value: "\(liveProtocol.schedule.timesPerDay)x")

                        // Interval protocols imported from the library carry
                        // no preferred times; an empty row reads as broken.
                        if !liveProtocol.schedule.preferredTimes.isEmpty {
                            Rectangle().fill(AppColor.glassBorder).frame(height: 0.5)

                            scheduleDetailRow(
                                label: String(localized: "Preferred"),
                                value: liveProtocol.schedule.preferredTimes
                                    .map(ProtocolSchedule.displayTime)
                                    .joined(separator: ", ")
                            )
                        }

                        Rectangle().fill(AppColor.glassBorder).frame(height: 0.5)

                        if let washout = activeWashout {
                            scheduleDetailRow(
                                label: String(localized: "Next cycle"),
                                value: formattedDate(washout.phaseEndDate)
                            )
                        } else {
                            scheduleDetailRow(
                                label: String(localized: "Cycle"),
                                value: "\(formattedDate(liveProtocol.currentCycleStartDay)) – \(formattedDate(liveProtocol.currentCycleLastDay))"
                            )
                        }

                        if dataStore.profile.doseRemindersEnabled, liveProtocol.status == .active {
                            Rectangle().fill(AppColor.glassBorder).frame(height: 0.5)

                            SettingsToggleRow(
                                icon: "bell.badge",
                                title: "Remind again after 30 min",
                                subtitle: "Once more if the dose isn't logged by then",
                                isOn: remindsAgainBinding
                            )
                            .task { remindsAgain = DoseFollowUpEngine.isEnabled(for: protocol_.id) }
                        }
                    }
                }
                .sectionAppear(index: 4)

                // Static protocol-creation notes (entered at
                // builder time). Surfaces only when populated.
                if !liveProtocol.notes.isEmpty {
                    GlassCard {
                        VStack(alignment: .leading, spacing: Spacing.md) {
                            Label("About this protocol", systemImage: "note.text")
                                .font(AppFont.headline)
                                .foregroundStyle(AppColor.textPrimary)

                            Text(liveProtocol.notes)
                                .font(AppFont.body)
                                .foregroundStyle(AppColor.textSecondary)
                                .lineSpacing(4)
                        }
                    }
                    .sectionAppear(index: 5)
                }

                // Per-day journal entries — qualitative companion
                // to the dose / cycle data above.
                GlassCard {
                    ProtocolNotesTimeline(
                        protocolID: liveProtocol.id,
                        protocolName: liveProtocol.name,
                        notes: dataStore.protocolNotes(for: liveProtocol.id),
                        onSave: { dataStore.saveProtocolNote($0) },
                        onDelete: { dataStore.deleteProtocolNote(id: $0) }
                    )
                }
                .sectionAppear(index: 6)

                // Delete button
                GlassButton(title: "Delete protocol", icon: "trash", style: .destructive, isFullWidth: true) {
                    Haptics.warning()
                    showDeleteConfirmation = true
                }
                .sectionAppear(index: 7)
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.bottom, Spacing.xxxxl)
        }
        .background(AppColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { showEditSheet = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showShareCard = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share cycle card")
            }
        }
        .alert("Delete protocol", isPresented: $showDeleteConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                dataStore.deleteProtocol(id: protocol_.id)
                Haptics.success()
            }
        } message: {
            Text("This will permanently delete \"\(liveProtocol.name)\" and all its logged doses and notes.")
        }
        .confirmationDialog(
            "Complete \(liveProtocol.name)?",
            isPresented: $showCompleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Complete protocol") { setStatus(.completed) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It moves to Completed and stops scheduling doses. You can restart it later.")
        }
        .confirmationDialog(
            "Start a new cycle of \(liveProtocol.name)?",
            isPresented: $showRestartConfirmation,
            titleVisibility: .visible
        ) {
            // A finished cycle needs a fresh start date, not just a status
            // flip — otherwise it reads 100% done and auto-completes again
            // on the next launch.
            Button("Start new cycle") {
                applyStatusChange(.active) {
                    dataStore.restartProtocol(id: protocol_.id)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Doses and reminders start again today.")
        }
        .onChange(of: dataStore.protocols.contains(where: { $0.id == protocol_.id })) { _, exists in
            if !exists { dismiss() }
        }
        .sheet(isPresented: $showEditSheet) {
            ProtocolBuilderView(editingProtocol: liveProtocol)
                .liquidGlassPresentation()
        }
        .sheet(isPresented: $showShareCard) {
            ShareCardSheet(subject: .singleProtocol(liveProtocol))
                .liquidGlassPresentation()
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(source: .protocolLimit)
                .liquidGlassPresentation()
        }
        .sheet(item: $editingEntry) { entry in
            DoseLoggingSheet(
                entry: entry,
                lastInjectionSite: entry.lastInjectionSite(in: dataStore.entries)
            ) { actualDose, actualTime, site, notes in
                dataStore.logDose(
                    entryId: entry.id,
                    actualDose: actualDose,
                    actualTime: actualTime,
                    injectionSite: site,
                    notes: notes
                )
            }
            .liquidGlassPresentation()
        }
        .confirmationDialog(
            String(localized: "Remove the \(pendingUnlog?.peptide.abbreviation ?? "") log?"),
            isPresented: Binding(
                get: { pendingUnlog != nil },
                set: { if !$0 { pendingUnlog = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingUnlog
        ) { entry in
            Button("Remove log", role: .destructive) {
                AppAnimation.with(AppAnimation.springSnappy) {
                    dataStore.unlogDose(entryId: entry.id)
                }
                pendingUnlog = nil
            }
            Button("Cancel", role: .cancel) { pendingUnlog = nil }
        } message: { _ in
            Text("The dose returns to its scheduled state. You can re-log it later.")
        }
        .sheet(item: $schedulingPeptide) { peptide in
            PeptideScheduleSheet(
                peptide: peptide,
                defaultSchedule: liveProtocol.schedule,
                initialOverride: liveProtocol.peptideSchedules[peptide.id],
                initialDose: liveProtocol.dose(for: peptide.id),
                protocolStart: liveProtocol.startDate
            ) { updated, dose in
                dataStore.setPeptideSchedule(
                    protocolId: liveProtocol.id,
                    peptideId: peptide.id,
                    schedule: updated,
                    dose: dose
                )
            }
            .liquidGlassPresentation()
        }
    }

    private var recentLogsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(alignment: .firstTextBaseline) {
                    Label("Recent logs", systemImage: "list.bullet")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Spacer()
                    if !recentEntries.isEmpty {
                        Text("\(recentEntries.filter(\.completed).count)/\(recentEntries.count) done")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                    }
                }

                if recentEntries.isEmpty {
                    EmptyStateView(
                        icon: "tray",
                        title: "No entries yet",
                        message: "Logged doses for this protocol will appear here.",
                        style: .compact
                    )
                } else {
                    ForEach(Array(recentEntries.enumerated()), id: \.element.id) { index, entry in
                        recentLogRow(entry)

                        if index < recentEntries.count - 1 {
                            Rectangle().fill(AppColor.glassBorder).frame(height: 0.5)
                        }
                    }
                }
            }
        }
    }

    /// Today's pending dose logs in one tap. A logged one, or a pending
    /// one from an earlier day, opens the logging sheet so its time is
    /// confirmed rather than stamped with now. Removing a log — which
    /// clears its notes, site and amount — sits behind a confirmation, as
    /// on the calendar's day panel.
    private func recentLogRow(_ entry: ProtocolEntry) -> some View {
        let logsInOneTap = !entry.completed && Calendar.current.isDateInToday(entry.date)
        return Button {
            if logsInOneTap {
                AppAnimation.with(AppAnimation.springSnappy) {
                    dataStore.markEntryComplete(entry.id, at: entry.defaultLoggedTime())
                }
                Haptics.success()
            } else {
                editingEntry = entry
            }
        } label: {
            DoseLogRow(entry: entry)
        }
        .buttonStyle(.plain)
        .accessibilityHint(recentLogHint(entry, logsInOneTap: logsInOneTap))
        .contextMenu {
            if entry.completed {
                Button("Remove log", systemImage: "arrow.uturn.backward", role: .destructive) {
                    pendingUnlog = entry
                }
            }
        }
        .accessibilityActions {
            if entry.completed {
                Button("Remove log") { pendingUnlog = entry }
            }
        }
    }

    private func recentLogHint(_ entry: ProtocolEntry, logsInOneTap: Bool) -> Text {
        if entry.completed { return Text("Edits this log.") }
        if logsInOneTap { return Text("Logs this dose as taken.") }
        return Text("Opens this dose to log it with its time.", comment: "VoiceOver hint on a pending dose from an earlier day in Recent Logs.")
    }

    private var peptidesTitle: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Label("Peptides", systemImage: "flask.fill")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
            if customScheduleCount > 0 {
                Badge("\(customScheduleCount) custom")
            }
        }
    }

    private var editScheduleHint: some View {
        Text("Tap a peptide to set its dose and schedule")
            .font(AppFont.caption2)
            .foregroundStyle(AppColor.textTertiary)
    }

    @ViewBuilder
    private func peptideRow(_ peptide: Peptide, in proto: PeptideProtocol) -> some View {
        let schedule = proto.schedule(for: peptide.id)
        let isCustom = proto.hasCustomSchedule(for: peptide.id)
        let dose = proto.dose(for: peptide.id)

        // Sibling buttons (not nested) so SwiftUI routes taps cleanly:
        // most of the row edits the schedule; the trailing info icon navigates to peptide details.
        HStack(spacing: Spacing.md) {
            Button {
                schedulingPeptide = peptide
            } label: {
                HStack(spacing: Spacing.md) {
                    IconTile(peptide.imageSystemName, size: 32)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        HStack(spacing: Spacing.xs) {
                            Text(peptide.abbreviation)
                                .font(AppFont.headline)
                                .foregroundStyle(AppColor.textPrimary)
                            if isCustom {
                                Badge("Custom")
                            }
                        }
                        HStack(spacing: Spacing.xs) {
                            if !dose.isEmpty {
                                Text(dose)
                                    .font(AppFont.caption2)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(AppColor.accentPrimary)
                                if !peptide.dosageRange.isEmpty {
                                    Text("(\(peptide.dosageRange))")
                                        .font(AppFont.caption2)
                                        .foregroundStyle(AppColor.textTertiary)
                                        .lineLimit(1)
                                }
                            } else {
                                Text(peptide.dosageRange)
                                    .font(AppFont.caption2)
                                    .foregroundStyle(AppColor.textSecondary)
                            }
                        }
                        if dynamicTypeSize.isAccessibilitySize {
                            cadenceSummary(schedule, isCustom: isCustom, alignment: .leading)
                        }
                    }

                    Spacer(minLength: Spacing.sm)

                    // At accessibility sizes the cadence column squeezed the
                    // dose into a sliver; it moves under the name instead.
                    if !dynamicTypeSize.isAccessibilitySize {
                        cadenceSummary(schedule, isCustom: isCustom, alignment: .trailing)
                            .fixedSize()
                    }
                }
                .padding(.vertical, Spacing.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            NavigationLink(value: peptide) {
                Image(systemName: "info.circle")
                    .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                    .foregroundStyle(AppColor.textTertiary)
                    .frame(width: 32, height: 32)
                    .minimumHitArea()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(peptide.name) details")
        }
    }

    private func cadenceSummary(_ schedule: ProtocolSchedule, isCustom: Bool, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: Spacing.xxs) {
            Text(schedule.compactDaysDescription)
                .font(AppFont.caption2)
                .fontWeight(.semibold)
                .foregroundStyle(isCustom ? AppColor.accentPrimary : AppColor.textPrimary)
            Text(schedule.isInterval ? "\(schedule.timesPerDay)x per dose day" : "\(schedule.timesPerDay)x daily")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textTertiary)
        }
    }

    @ViewBuilder
    private func scheduleDetailRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
            Spacer(minLength: Spacing.md)
            Text(value)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textPrimary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func formattedDate(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    @ViewBuilder
    private var protocolActions: some View {
        switch liveProtocol.status {
        case .active:
            GlassButton(title: "Pause", icon: "pause.fill", style: .secondary) {
                setStatus(.paused)
            }
            GlassButton(title: "Complete", icon: "checkmark", style: .primary) {
                showCompleteConfirmation = true
            }
        case .paused:
            GlassButton(title: "Resume", icon: "play.fill", style: .primary) {
                setStatus(.active)
            }
            GlassButton(title: "Complete", icon: "checkmark", style: .secondary) {
                showCompleteConfirmation = true
            }
        case .completed:
            GlassButton(title: "Restart", icon: "arrow.counterclockwise", style: .primary) {
                showRestartConfirmation = true
            }
        }
    }

    private func setStatus(_ status: ProtocolStatus) {
        applyStatusChange(status) {
            dataStore.updateProtocolStatus(id: protocol_.id, to: status)
        }
    }

    /// Runs `change` and plays its haptic, or presents the paywall when
    /// the free-tier cap blocked an activation.
    private func applyStatusChange(_ status: ProtocolStatus, _ change: () -> Bool) {
        guard AppAnimation.with(AppAnimation.springSnappy, change) else {
            if status == .active { showPaywall = true }
            return
        }
        if status == .completed {
            Haptics.success()
        } else {
            Haptics.impact(.light)
        }
    }
}

private struct MiniStat: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: Spacing.xxs) {
            Text(value)
                .font(AppFont.headline)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(AppColor.accentPrimary)
            Text(label)
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

#Preview {
    NavigationStack {
        ProtocolDetailView(protocol_: MockProtocols.recoveryStack)
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
